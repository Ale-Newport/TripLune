"""Real hotel prices and availability without a commercial contract: Xotelo (Tripadvisor meta-search data).

Flow: city → its Wikidata item → Tripadvisor location ID (Wikidata P3134) → Xotelo hotel list (name, rating,
coordinates, photo) → live per-site rates for the dates and party (Agoda, Booking.com, Trip.com, Expedia, hotel
websites…) → optional price calendar ("heatmap") for flexible dates.

Facts verified against the live API (Dec 2026): ``rate`` is per room per night (identical for 1 and 5 nights),
occupancy is honoured (``adults``/``rooms``), an empty list means no availability for that party, and ``tax`` is
usually null, so totals are labelled "taxes and fees may be extra". The free endpoints have no SLA; a paid tier is
offered through RapidAPI for production.
"""

from __future__ import annotations

import asyncio
import math
from datetime import date, datetime
from decimal import Decimal
from typing import Any

from app.config import get_settings
from app.providers import control, links, wiki
from app.providers.base import ImageRef, OfferData, ProviderError, ProviderErrorKind
from app.providers.geo import haversine_m
from app.providers.http import http

PROVIDER = "xotelo"
_slots: asyncio.Semaphore | None = None

# Booking-site codes returned by Xotelo for which we can open that site's own search for the same hotel and dates.
# Other sites (Vio.com, hotel websites…) open the Tripadvisor page, which lists every site's offer.
SITE_LINKS = {
    "BookingCom": links.booking_com,
    "Agoda": links.agoda,
    "Expedia": links.expedia_hotels,
    "CtripTA": links.trip_com_hotels,
}


def configured() -> bool:
    return get_settings().xotelo_enabled


def _sem() -> asyncio.Semaphore:
    global _slots
    if _slots is None:
        _slots = asyncio.Semaphore(4)  # be polite: a handful of concurrent calls at most
    return _slots


async def _get_timed(path: str, params: dict[str, Any], ttl: int) -> tuple[dict[str, Any], datetime]:
    """Result plus when it was fetched. A re-check before booking (purpose "recheck") never reads the cache."""
    async with _sem():
        data, fetched_at = await http.get_json_timed(PROVIDER, f"{get_settings().xotelo_base_url}/{path}", params=params,
                                                     ttl=ttl, timeout=30, fresh=control.current_purpose() == "recheck")
    if data.get("error"):
        message = (data["error"] or {}).get("message") if isinstance(data["error"], dict) else str(data["error"])
        raise ProviderError(PROVIDER, ProviderErrorKind.invalid_response, message or "Xotelo error")
    return data.get("result") or {}, fetched_at


async def _get(path: str, params: dict[str, Any], ttl: int) -> dict[str, Any]:
    return (await _get_timed(path, params, ttl))[0]


async def location_key(city: str, lang: str = "en") -> str | None:
    """Tripadvisor geo ID for a city, via the Wikipedia article's Wikidata item (property P3134)."""
    summary = await wiki.summary(city, lang=lang, with_attribution=False)
    if (summary is None or not summary.wikidata) and lang != "en":
        summary = await wiki.summary(city, lang="en", with_attribution=False)
    if summary is None or not summary.wikidata:
        return None
    ids = await wiki.wikidata_claim(summary.wikidata, "P3134")
    numeric = next((i for i in ids if i.isdigit()), None)
    return f"g{numeric}" if numeric else None


async def list_hotels(loc_key: str, *, limit: int = 30, sort: str = "best_value") -> list[dict[str, Any]]:
    result = await _get("list", {"location_key": loc_key, "offset": 0, "limit": limit, "sort": sort}, ttl=24 * 3600)
    return result.get("list") or []


async def rates_timed(hotel_key: str, checkin: date, checkout: date, *, adults: int, rooms: int,
                      currency: str) -> tuple[list[dict[str, Any]], datetime]:
    result, fetched_at = await _get_timed("rates", {
        "hotel_key": hotel_key, "chk_in": checkin.isoformat(), "chk_out": checkout.isoformat(),
        "adults": adults, "rooms": rooms, "currency": currency,
    }, ttl=30 * 60)
    return [r for r in result.get("rates") or [] if isinstance(r.get("rate"), int | float) and r["rate"] > 0], fetched_at


async def rates(hotel_key: str, checkin: date, checkout: date, *, adults: int, rooms: int, currency: str) -> list[dict[str, Any]]:
    return (await rates_timed(hotel_key, checkin, checkout, adults=adults, rooms=rooms, currency=currency))[0]


async def price_calendar(hotel_key: str, checkout: date) -> dict[str, list[str]]:
    """Which check-in days are cheap / average / expensive (Tripadvisor heatmap) — for flexible dates."""
    result = await _get("heatmap", {"hotel_key": hotel_key, "chk_out": checkout.isoformat()}, ttl=12 * 3600)
    heat = result.get("heatmap") or {}
    return {k: heat.get(k) or [] for k in ("cheap_price_days", "average_price_days", "high_price_days")}


def _site_url(code: str, hotel: dict[str, Any], city: str, checkin: date, checkout: date, adults: int,
              rooms: int) -> str | None:
    build = SITE_LINKS.get(code)
    return build(f"{hotel['name']}, {city}", checkin, checkout, adults, rooms) if build else hotel.get("url")


def _inclusions(hotel: dict[str, Any]) -> dict[str, Any] | None:
    labels = [label for label in hotel.get("merchandising_labels") or [] if isinstance(label, str)]
    if not labels:
        return None
    board = next((label for label in labels if "breakfast" in label.lower()), None)
    return {"board": board, "labels": labels} if board else {"labels": labels}


def to_offer(hotel: dict[str, Any], hotel_rates: list[dict[str, Any]], *, city: str, checkin: date, checkout: date,
             adults: int, rooms: int, currency: str, center: tuple[float, float] | None,
             fetched_at: datetime | None = None) -> OfferData:
    nights = max(1, (checkout - checkin).days)
    geo = hotel.get("geo") or {}
    lat, lon = geo.get("latitude"), geo.get("longitude")
    reviews = hotel.get("review_summary") or {}
    sites = sorted(hotel_rates, key=lambda r: r["rate"])
    best = sites[0] if sites else None
    per_night = Decimal(str(best["rate"])) if best else None
    total = (per_night * nights * rooms).quantize(Decimal("1.00")) if per_night is not None else None
    site_rows = [
        {"provider": r.get("name") or r.get("code"), "code": r.get("code"), "per_night": r["rate"],
         "total": float(Decimal(str(r["rate"])) * nights * rooms), "tax": r.get("tax"),
         "url": _site_url(r.get("code", ""), hotel, city, checkin, checkout, adults, rooms)}
        for r in sites
    ]
    image = hotel.get("image")
    return OfferData(
        category="stay",
        provider=PROVIDER,
        external_id=hotel.get("key"),
        title=hotel["name"],
        url=_site_url(best.get("code", ""), hotel, city, checkin, checkout, adults, rooms) if best else hotel.get("url"),
        price_total=total,
        currency=currency if best else None,
        price_breakdown={
            "per_night": float(per_night) if per_night is not None else None, "nights": nights, "rooms": rooms,
            "basis": "per room per night as listed on Tripadvisor; taxes and fees may be extra",
            "sites": site_rows,
            # Xotelo gives the tax per room-night separately when it knows it; the rate then excludes it.
            **({"tax_amount": float(Decimal(str(best["tax"])) * nights * rooms)} if best and best.get("tax") is not None else {}),
        },
        # None = the source does not say (taxes may be extra); False = it lists taxes on top of the rate.
        taxes_included=False if best and best.get("tax") is not None else None,
        party_size=adults,
        verification="live" if best else "unverified",
        availability="available" if best else "sold_out",
        **({"checked_at": fetched_at} if fetched_at else {}),
        cancellation=None,
        inclusions=_inclusions(hotel),
        data={
            "hotel_key": hotel.get("key"),
            "kind": hotel.get("accommodation_type"),
            "rating": round(reviews["rating"] * 2, 1) if reviews.get("rating") else None,  # 5-point → 10-point
            "rating_scale": 10,
            "review_count": reviews.get("count"),
            "lat": lat, "lon": lon,
            "distance_to_center_km": round(haversine_m(center[0], center[1], lat, lon) / 1000, 2)
            if center and lat is not None and lon is not None else None,
            "check_in": checkin.isoformat(), "check_out": checkout.isoformat(),
            "city": city, "rooms": rooms, "adults": adults,
            "cheapest_site": best.get("name") if best else None,
            "sites_compared": len(site_rows),
            "tripadvisor_url": hotel.get("url"),
            "source_note": "Live rates from booking sites via Tripadvisor (Xotelo)",
        },
        images=[ImageRef(url=image, subject=hotel["name"], attribution="Tripadvisor", source_url=hotel.get("url"))]
        if image else [],
    )


async def search(*, city: str, lat: float | None, lon: float | None, checkin: date, checkout: date, adults: int,
                 currency: str = "EUR", lang: str = "en", max_hotels: int = 12, radius_km: float = 8.0) -> list[OfferData]:
    loc = await location_key(city, lang)
    if loc is None:
        raise ProviderError(PROVIDER, ProviderErrorKind.unsupported, f"No Tripadvisor location found for {city}")
    hotels = await list_hotels(loc, limit=40)
    center = (lat, lon) if lat is not None and lon is not None else None
    if center:
        near = [h for h in hotels if (h.get("geo") or {}).get("latitude") is not None
                and haversine_m(lat, lon, h["geo"]["latitude"], h["geo"]["longitude"]) <= radius_km * 1000]
        hotels = near or hotels
    hotels = hotels[:max_hotels]
    rooms = max(1, math.ceil(adults / 2))
    results = await asyncio.gather(*(rates_timed(h["key"], checkin, checkout, adults=adults, rooms=rooms, currency=currency)
                                     for h in hotels), return_exceptions=True)
    offers = []
    for hotel, outcome in zip(hotels, results, strict=True):
        if isinstance(outcome, BaseException):
            continue
        rate_list, fetched_at = outcome
        offers.append(to_offer(hotel, rate_list, city=city, checkin=checkin, checkout=checkout, adults=adults,
                               rooms=rooms, currency=currency, center=center, fetched_at=fetched_at))
    priced = sorted((o for o in offers if o.price_total is not None), key=lambda o: o.price_total or 0)
    unavailable = [o for o in offers if o.price_total is None]
    return priced + unavailable


async def refresh(offer_title: str, data: dict[str, Any], currency: str) -> OfferData:
    """Re-read the live rates for a hotel offer we produced earlier (same dates, party and rooms)."""
    checkin, checkout = date.fromisoformat(data["check_in"]), date.fromisoformat(data["check_out"])
    adults, rooms = int(data.get("adults") or 2), int(data.get("rooms") or 1)
    hotel = {
        "name": offer_title, "key": data["hotel_key"], "url": data.get("tripadvisor_url"),
        "accommodation_type": data.get("kind"),
        "geo": {"latitude": data.get("lat"), "longitude": data.get("lon")},
        "review_summary": {"rating": (data["rating"] / 2) if data.get("rating") else None, "count": data.get("review_count")},
    }
    with control.purpose("recheck"):  # never answered from the cache
        fresh_rates, fetched_at = await rates_timed(data["hotel_key"], checkin, checkout, adults=adults, rooms=rooms,
                                                    currency=currency)
    offer = to_offer(hotel, fresh_rates, city=data.get("city") or "", checkin=checkin, checkout=checkout, adults=adults,
                     rooms=rooms, currency=currency, center=None, fetched_at=fetched_at)
    offer.data["distance_to_center_km"] = data.get("distance_to_center_km")
    return offer
