"""Accommodation adapters.

* LiteAPI (self-serve sandbox key) — live room rates for real hotels.
* Booking.com Demand API — requires an approved Booking.com affiliate partnership; implemented to the published
  contract and disabled until credentials exist.
* OpenStreetMap — real stays (name, location, stars when mapped) without prices; used to show *where* to stay and to
  build provider search links when no priced source is configured.
"""

from __future__ import annotations

from datetime import date
from decimal import Decimal
from typing import Any

from app.config import get_settings
from app.providers import pois
from app.providers.base import ImageRef, OfferData, ProviderError, ProviderErrorKind
from app.providers.geo import haversine_m
from app.providers.http import http

# --- LiteAPI ----------------------------------------------------------------------------------------------------------


def liteapi_configured() -> bool:
    return get_settings().liteapi_key is not None


def liteapi_is_sandbox() -> bool:
    key = get_settings().liteapi_key
    return bool(key and key.get_secret_value().startswith("sand_"))


def _lite_headers() -> dict[str, str]:
    key = get_settings().liteapi_key
    if key is None:
        raise ProviderError("liteapi", ProviderErrorKind.not_configured, "Set TRIPLUNE_LITEAPI_KEY for hotel rates")
    return {"X-API-Key": key.get_secret_value(), "Accept": "application/json", "Content-Type": "application/json"}


async def liteapi_hotels(country_code: str, city: str, limit: int = 60) -> list[dict[str, Any]]:
    data = await http.get_json(
        "liteapi",
        f"{get_settings().liteapi_base_url}/data/hotels",
        params={"countryCode": country_code, "cityName": city, "limit": limit},
        headers=_lite_headers(),
        ttl=86400,
    )
    return data.get("data") or []


async def liteapi_search(
    *,
    city: str,
    country_code: str,
    checkin: date,
    checkout: date,
    adults: int,
    currency: str = "EUR",
    nationality: str = "GB",
    center: tuple[float, float] | None = None,
    limit: int = 25,
) -> list[OfferData]:
    hotels = await liteapi_hotels(country_code, city)
    by_id = {h["id"]: h for h in hotels}
    if not by_id:
        return []
    body = {
        "hotelIds": list(by_id)[:100],
        "checkin": checkin.isoformat(),
        "checkout": checkout.isoformat(),
        "currency": currency,
        "guestNationality": nationality,
        "occupancies": [{"adults": adults}],
        "timeout": 12,
    }
    resp = await http.request(
        "liteapi", "POST", f"{get_settings().liteapi_base_url}/hotels/rates", json_body=body, headers=_lite_headers(),
        timeout=40,
    )
    nights = (checkout - checkin).days
    payload = resp.json()
    sandbox = bool(payload.get("sandbox")) or liteapi_is_sandbox()
    offers: list[OfferData] = []
    for entry in payload.get("data") or []:
        hotel = by_id.get(entry.get("hotelId"), {})
        best: tuple[Decimal, dict[str, Any], dict[str, Any]] | None = None
        for room in entry.get("roomTypes", []):
            for rate in room.get("rates", []):
                totals = (rate.get("retailRate") or {}).get("total") or []
                if not totals:
                    continue
                amount = Decimal(str(totals[0]["amount"]))
                if best is None or amount < best[0]:
                    best = (amount, rate, room)
        if best is None:
            continue
        amount, rate, room = best
        lat, lon = hotel.get("latitude"), hotel.get("longitude")
        cancel = rate.get("cancellationPolicies") or {}
        offers.append(
            OfferData(
                category="stay",
                provider="liteapi",
                external_id=room.get("offerId") or entry.get("hotelId"),
                title=hotel.get("name") or "Hotel",
                url=None,
                price_total=amount,
                currency=totals[0].get("currency", currency),
                price_breakdown={"nights": nights, "per_night": str(round(amount / max(1, nights), 2))},
                taxes_included=True,
                party_size=adults,
                verification="live",
                availability="available",
                cancellation={
                    "refundable": cancel.get("refundableTag") == "RFN",
                    "policies": cancel.get("cancelPolicyInfos"),
                },
                inclusions={"board": rate.get("boardName")},
                data={
                    "sandbox": sandbox,
                    "hotel_id": entry.get("hotelId"),
                    "room": rate.get("name"),
                    "stars": hotel.get("stars"),
                    "rating": hotel.get("rating"),
                    "review_count": hotel.get("reviewCount"),
                    "address": hotel.get("address"),
                    "lat": lat,
                    "lon": lon,
                    "check_in": checkin.isoformat(),
                    "check_out": checkout.isoformat(),
                    "distance_to_center_km": round(haversine_m(center[0], center[1], lat, lon) / 1000, 2)
                    if center and lat and lon
                    else None,
                },
                images=[ImageRef(url=hotel["main_photo"], thumb_url=hotel.get("thumbnail"), subject=hotel.get("name"),
                                 attribution="Hotel photo via LiteAPI")]
                if hotel.get("main_photo")
                else [],
            )
        )
    offers.sort(key=lambda o: o.price_total or Decimal(0))
    return offers[:limit]


async def liteapi_prebook(offer_id: str) -> dict[str, Any]:
    """Re-check one rate and hold its price (LiteAPI "prebook"). Books nothing; returns the held price."""
    resp = await http.request(
        "liteapi", "POST", f"{get_settings().liteapi_book_url}/rates/prebook",
        json_body={"offerId": offer_id, "usePaymentSdk": False}, headers=_lite_headers(), timeout=60, retries=1,
    )
    data = resp.json().get("data") or {}
    if not data.get("prebookId") or data.get("price") is None:
        raise ProviderError("liteapi", ProviderErrorKind.unavailable, "This room is no longer available at this price")
    return {
        "prebook_id": data["prebookId"],
        "price_total": Decimal(str(data["price"])),
        "currency": data.get("currency"),
        "price_change_percent": data.get("priceDifferencePercent"),
        "cancellation_changed": bool(data.get("cancellationChanged")),
        "board_changed": bool(data.get("boardChanged")),
        "sandbox": bool(resp.json().get("sandbox")) or liteapi_is_sandbox(),
    }


async def liteapi_book(prebook_id: str, holder: dict[str, str], guests: list[dict[str, Any]],
                       client_reference: str | None = None) -> dict[str, Any]:
    """Book a held rate. Only sandbox keys are allowed: the sandbox simulates the booking and charges nothing
    ("ACC_CREDIT_CARD" in sandbox "can be used to simulate a booking without getting charged" — LiteAPI docs)."""
    if not liteapi_is_sandbox():
        raise ProviderError(
            "liteapi", ProviderErrorKind.unsupported,
            "Live LiteAPI bookings need a payment setup and a commercial agreement; only sandbox bookings are enabled.",
        )
    body: dict[str, Any] = {"prebookId": prebook_id, "holder": holder, "guests": guests,
                            "payment": {"method": "ACC_CREDIT_CARD"}}
    if client_reference:  # lets a booking be found again (GET /bookings?clientReference=…) if storing it fails
        body["clientReference"] = client_reference
    resp = await http.request(
        "liteapi", "POST", f"{get_settings().liteapi_book_url}/rates/book", json_body=body, headers=_lite_headers(),
        timeout=90, retries=0,  # never retried: a timeout may still have booked (see booking_engine)
    )
    data = resp.json().get("data") or {}
    return {
        "booking_id": data["bookingId"],
        "status": data.get("status"),
        "hotel_confirmation_code": data.get("hotelConfirmationCode"),
        "price": data.get("price"),
        "currency": data.get("currency"),
        "checkin": data.get("checkin"),
        "checkout": data.get("checkout"),
        "sandbox": True,
    }


async def liteapi_cancel(booking_id: str) -> dict[str, Any]:
    """Cancel a booking. Refunds follow the rate's policy (in the sandbox the refund is simulated)."""
    resp = await http.request(
        "liteapi", "PUT", f"{get_settings().liteapi_book_url}/bookings/{booking_id}", headers=_lite_headers(), timeout=60,
        retries=0,
    )
    data = resp.json().get("data") or {}
    return {"booking_id": data.get("bookingId"), "status": data.get("status"), "cancellation_fee": data.get("cancellation_fee"),
            "refund_amount": data.get("refund_amount"), "currency": data.get("currency")}


# --- Booking.com Demand API (partner-only) -------------------------------------------------------------------------------


def booking_configured() -> bool:
    s = get_settings()
    return s.booking_demand_token is not None and s.booking_demand_affiliate_id is not None


async def booking_search(**_: Any) -> list[OfferData]:
    if not booking_configured():
        raise ProviderError(
            "booking_demand",
            ProviderErrorKind.not_configured,
            "Booking.com Demand API needs an approved affiliate account (token + affiliate id).",
        )
    # Contract: POST https://demandapi.booking.com/3.1/accommodations/search, headers Authorization: Bearer <token>,
    # X-Affiliate-Id. Not enabled until credentials exist and the integration is verified against the sandbox.
    raise ProviderError("booking_demand", ProviderErrorKind.unsupported, "Booking.com integration not yet verified")


# --- OpenStreetMap stays (unpriced) ---------------------------------------------------------------------------------------


async def osm_stays(lat: float, lon: float, *, radius_m: int = 2500, limit: int = 25) -> list[dict[str, Any]]:
    places = await pois.nearby(lat, lon, categories=["stays"], radius_m=radius_m, limit=limit)
    return [p.model_dump() for p in places]
