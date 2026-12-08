"""Viator Partner API v2: experiences search, product details and real-time availability/price checks."""

from __future__ import annotations

from datetime import date
from decimal import Decimal
from typing import Any

from app.config import get_settings
from app.providers.base import ImageRef, OfferData, ProviderError, ProviderErrorKind
from app.providers.geo import haversine_m
from app.providers.http import cache, cache_key, http

PROVIDER = "viator"


def configured() -> bool:
    return get_settings().viator_api_key is not None


def _headers(lang: str = "en-US") -> dict[str, str]:
    key = get_settings().viator_api_key
    if key is None:
        raise ProviderError(PROVIDER, ProviderErrorKind.not_configured, "Set TRIPLUNE_VIATOR_API_KEY to search experiences")
    return {
        "exp-api-key": key.get_secret_value(),
        "Accept": "application/json;version=2.0",
        "Accept-Language": lang,
        "Content-Type": "application/json",
    }


async def destinations() -> list[dict[str, Any]]:
    key = cache_key(PROVIDER, "destinations")
    hit = await cache.get(key)
    if hit is not None:
        return hit
    resp = await http.request(PROVIDER, "GET", f"{get_settings().viator_base_url}/destinations", headers=_headers(), timeout=40)
    items = resp.json().get("destinations", [])
    slim = [
        {
            "id": d.get("destinationId"),
            "name": d.get("name"),
            "type": d.get("type"),
            "lat": (d.get("center") or {}).get("latitude"),
            "lon": (d.get("center") or {}).get("longitude"),
        }
        for d in items
    ]
    await cache.set(key, slim, 7 * 86400)
    return slim


async def destination_id(name: str, lat: float | None = None, lon: float | None = None) -> str | None:
    cands = [d for d in await destinations() if d["type"] in ("CITY", "TOWN", "REGION") and d["name"]]
    exact = [d for d in cands if d["name"].lower() == name.lower()]
    pool = exact or [d for d in cands if name.lower() in d["name"].lower()]
    if not pool:
        return None
    if lat is not None and lon is not None:
        pool.sort(key=lambda d: haversine_m(lat, lon, d["lat"] or 0, d["lon"] or 0) if d["lat"] else 1e12)
    return str(pool[0]["id"])


def _best_image(images: list[dict[str, Any]]) -> list[ImageRef]:
    out = []
    for img in images[:5]:
        variants = sorted(img.get("variants", []), key=lambda v: v.get("width", 0))
        if not variants:
            continue
        big = next((v for v in variants if v.get("width", 0) >= 720), variants[-1])
        out.append(
            ImageRef(
                url=big["url"], thumb_url=variants[0]["url"], width=big.get("width"), height=big.get("height"),
                kind="photo", subject=img.get("caption"), attribution="Viator" if img.get("imageSource") != "CUSTOMER" else "Viator traveller photo",
            )
        )
    return out


def normalize_product(p: dict[str, Any], currency: str) -> OfferData:
    pricing = (p.get("pricing") or {}).get("summary") or {}
    from_price = pricing.get("fromPrice")
    duration = p.get("duration") or {}
    minutes = duration.get("fixedDurationInMinutes") or duration.get("variableDurationFromMinutes")
    flags = set(p.get("flags") or [])
    reviews = p.get("reviews") or {}
    return OfferData(
        category="experience",
        provider=PROVIDER,
        external_id=p["productCode"],
        title=p["title"],
        url=p.get("productUrl"),
        price_total=Decimal(str(from_price)) if from_price is not None else None,
        currency=(p.get("pricing") or {}).get("currency") or currency,
        price_breakdown={"basis": "from_price_per_person"},
        taxes_included=None,
        verification="cached",  # "from" prices from search; a live availability check is done before booking
        availability="unknown",
        cancellation={"free_cancellation": "FREE_CANCELLATION" in flags},
        data={
            "description": (p.get("description") or "")[:600],
            "duration_minutes": minutes,
            "rating": reviews.get("combinedAverageRating"),
            "review_count": reviews.get("totalReviews"),
            "confirmation": p.get("confirmationType"),
            "flags": sorted(flags),
            "price_basis": "from, per person",
        },
        images=_best_image(p.get("images") or []),
    )


async def search(
    *,
    destination: str,
    lat: float | None = None,
    lon: float | None = None,
    start: date | None = None,
    end: date | None = None,
    currency: str = "EUR",
    limit: int = 20,
    lang: str = "en-US",
) -> list[OfferData]:
    dest_id = await destination_id(destination, lat, lon)
    if dest_id is None:
        return []
    filtering: dict[str, Any] = {"destination": dest_id}
    if start:
        filtering["startDate"] = start.isoformat()
    if end:
        filtering["endDate"] = end.isoformat()
    body = {
        "filtering": filtering,
        "sorting": {"sort": "TRAVELER_RATING", "order": "DESCENDING"},
        "pagination": {"start": 1, "count": min(limit, 50)},
        "currency": currency,
    }
    resp = await http.request(
        PROVIDER, "POST", f"{get_settings().viator_base_url}/products/search", json_body=body, headers=_headers(lang),
        timeout=30,
    )
    return [normalize_product(p, currency) for p in resp.json().get("products", [])]


async def check_availability(product_code: str, travel_date: date, adults: int, currency: str = "EUR") -> dict[str, Any]:
    body = {
        "productCode": product_code,
        "travelDate": travel_date.isoformat(),
        "currency": currency,
        "paxMix": [{"ageBand": "ADULT", "numberOfTravelers": adults}],
    }
    try:
        resp = await http.request(
            PROVIDER, "POST", f"{get_settings().viator_base_url}/availability/check", json_body=body, headers=_headers(),
            timeout=30,
        )
    except ProviderError as exc:
        if exc.kind != ProviderErrorKind.unauthorized:
            raise
        # Basic-access affiliates can't call /availability/check; schedules give dates/times and "from" pricing only.
        sched = await http.request(
            PROVIDER, "GET", f"{get_settings().viator_base_url}/availability/schedules/{product_code}", headers=_headers(),
            timeout=30,
        )
        data = sched.json()
        return {
            "product_code": product_code, "date": travel_date.isoformat(), "items": [], "schedule_only": True,
            "from_price": ((data.get("summary") or {}).get("fromPrice")), "currency": data.get("currency", currency),
            "note": "Live availability/price check requires Viator Full access; showing schedule data only.",
        }
    data = resp.json()
    items = []
    for item in data.get("bookableItems", []):
        price = ((item.get("totalPrice") or {}).get("price") or {}).get("recommendedRetailPrice")
        items.append(
            {
                "option": item.get("productOptionCode"),
                "start_time": item.get("startTime"),
                "available": item.get("available"),
                "total_price": price,
                "currency": data.get("currency", currency),
                "unavailable_reason": item.get("unavailableReason"),
            }
        )
    return {"product_code": product_code, "date": travel_date.isoformat(), "items": items}
