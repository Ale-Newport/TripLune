"""Live flight fares from Ignav (self-serve API key with a free tier; commercial use of the returned data is allowed).

Endpoints used: one-way / round-trip fare search, cheapest dates (flexible-date calendar) and booking links (where to
buy a given itinerary, with each seller's price). Ignav does not sell tickets, so TripLune never books through it: the
user completes the purchase on the airline's or agency's own site after seeing the price we read.

Prices are for the whole trip and the whole requested party (the API's own contract for ``max_price`` and the date
calendar); each fare carries Ignav's own status (``verified`` → our ``live``; ``unverified`` → ``cached``) and the time
Ignav observed it.
"""

from __future__ import annotations

from datetime import date, datetime
from decimal import Decimal
from typing import Any

from app.config import get_settings
from app.providers import control
from app.providers.base import OfferData, ProviderError, ProviderErrorKind, now_utc
from app.providers.http import cache, cache_key, http

PROVIDER = "ignav"
CURRENCY_MARKET = {"GBP": "GB", "USD": "US", "EUR": "ES", "JPY": "JP", "CAD": "CA", "AUD": "AU", "CHF": "CH",
                   "MXN": "MX", "BRL": "BR", "SEK": "SE", "NOK": "NO", "DKK": "DK", "PLN": "PL"}
CABINS = {"economy", "premium_economy", "business", "first"}
TTL = 15 * 60  # each search spends quota: identical searches within 15 minutes reuse the result


def configured() -> bool:
    return get_settings().ignav_api_key is not None


def market_for(currency: str | None, country_code: str | None = None) -> str:
    if country_code and len(country_code) == 2:
        return country_code.upper()
    return CURRENCY_MARKET.get((currency or "EUR").upper(), "US")


async def _post(path: str, body: dict[str, Any]) -> dict[str, Any]:
    key = get_settings().ignav_api_key
    if key is None:
        raise ProviderError(PROVIDER, ProviderErrorKind.not_configured, "Set TRIPLUNE_IGNAV_API_KEY for live flight fares")
    ck = cache_key(PROVIDER, path, body)
    hit = None if control.current_purpose() == "recheck" else await cache.get(ck)  # re-checks are never cached answers
    if hit is not None:
        return hit
    try:
        resp = await http.request(
            PROVIDER, "POST", f"{get_settings().ignav_base_url}{path}", json_body=body,
            headers={"X-Api-Key": key.get_secret_value(), "Accept": "application/json"}, timeout=60, retries=1,
        )
    except ProviderError as exc:
        if "HTTP 402" in str(exc):
            raise ProviderError(PROVIDER, ProviderErrorKind.rate_limited, "Ignav request quota exhausted") from exc
        raise
    payload = resp.json()
    if isinstance(payload, dict) and payload.get("error"):
        err = payload["error"]
        raise ProviderError(PROVIDER, ProviderErrorKind.invalid_response, f"{err.get('code')}: {err.get('message')}")
    await cache.set(ck, payload, TTL)
    return payload


def _parse_time(value: str | None) -> datetime | None:
    if not value:
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None


def _with_zone(local: str | None, tz: str | None) -> str | None:
    if not local:
        return None
    parsed = datetime.fromisoformat(local)
    if parsed.tzinfo is not None or not tz:
        return parsed.isoformat() if parsed.tzinfo else None
    from zoneinfo import ZoneInfo

    return parsed.replace(tzinfo=ZoneInfo(tz)).isoformat()


def _slice(leg: dict[str, Any]) -> dict[str, Any]:
    segments = [
        {
            "carrier": seg.get("marketing_carrier_code"),
            "carrier_name": seg.get("operating_carrier_name"),
            "operating_carrier": seg.get("operating_carrier_name"),
            "flight_number": seg.get("flight_number"),
            "origin": seg.get("departure_airport"),
            "destination": seg.get("arrival_airport"),
            "departing_at": seg.get("departure_time_local"),
            "arriving_at": seg.get("arrival_time_local"),
            "departing_tz": seg.get("departure_timezone"),
            "arriving_tz": seg.get("arrival_timezone"),
            "departing_at_utc_offset": _with_zone(seg.get("departure_time_local"), seg.get("departure_timezone")),
            "arriving_at_utc_offset": _with_zone(seg.get("arrival_time_local"), seg.get("arrival_timezone")),
            "duration_minutes": seg.get("duration_minutes"),
            "aircraft": seg.get("aircraft"),
        }
        for seg in leg.get("segments") or []
    ]
    return {
        "origin": segments[0]["origin"] if segments else None,
        "destination": segments[-1]["destination"] if segments else None,
        "departing_at": segments[0]["departing_at"] if segments else None,
        "arriving_at": segments[-1]["arriving_at"] if segments else None,
        "departing_at_offset": segments[0]["departing_at_utc_offset"] if segments else None,
        "arriving_at_offset": segments[-1]["arriving_at_utc_offset"] if segments else None,
        "duration_minutes": leg.get("duration_minutes"),
        "stops": max(0, len(segments) - 1),
        "carrier": leg.get("carrier"),
        "segments": segments,
    }


def normalize(raw: dict[str, Any], *, party_size: int, observed_at: datetime | None, booking_url: str | None) -> OfferData:
    legs = [raw["outbound"]] + ([raw["inbound"]] if raw.get("inbound") else []) if raw.get("outbound") else raw.get("legs") or []
    slices = [_slice(leg) for leg in legs]
    price = raw.get("price") or {}
    amount = Decimal(str(price["amount"])) if price.get("amount") is not None else None
    carriers = sorted({s["carrier"] for s in slices if s.get("carrier")}) or sorted(
        {seg["carrier_name"] for s in slices for seg in s["segments"] if seg.get("carrier_name")})
    airline = ", ".join(carriers) or "Flight"
    route = f"{slices[0]['origin']} → {slices[0]['destination']}" if slices else "Flight"
    bags = raw.get("bags") or {}
    return OfferData(
        category="flight",
        provider=PROVIDER,
        external_id=raw.get("ignav_id"),
        title=f"{airline} · {route}" + (" (round trip)" if len(slices) == 2 else ""),
        url=booking_url,
        price_total=amount,
        currency=price.get("currency"),
        price_breakdown={
            "basis": "whole trip for the requested party",
            "per_person": str(round(amount / max(1, party_size), 2)) if amount is not None else None,
            "baggage_pricing": raw.get("baggage_pricing"),
        },
        taxes_included=True if amount is not None else None,
        party_size=party_size,
        checked_at=observed_at or now_utc(),
        availability="available" if amount is not None else "unknown",
        verification="live" if price.get("status") == "verified" else "cached",
        cancellation=None,  # Ignav does not report fare conditions; the seller shows them before purchase
        inclusions={"baggage": {"carry_on": bags.get("carry_on"), "checked": bags.get("checked")}} if bags else None,
        data={
            "slices": slices,
            "airline": airline,
            "cabin": raw.get("cabin_class"),
            "has_mixed_carriers": raw.get("has_mixed_carriers"),
            "ignav_id": raw.get("ignav_id"),
            "price_status": price.get("status"),
            "source_note": "Live fare via Ignav; bought on the airline's or agency's site",
        },
    )


async def search(
    *,
    origin: str,
    destination: str,
    depart: date,
    return_date: date | None = None,
    adults: int = 1,
    children_ages: list[int] | None = None,
    cabin: str = "economy",
    max_connections: int | None = None,
    currency: str = "EUR",
    market: str | None = None,
    checked_bags: int | None = None,
    limit: int = 25,
) -> list[OfferData]:
    children = [a for a in children_ages or [] if a >= 2]
    lap_infants = min(adults, len([a for a in children_ages or [] if a < 2]))
    body: dict[str, Any] = {
        "origin": origin.upper(), "destination": destination.upper(), "departure_date": depart.isoformat(),
        "adults": adults, "children": len(children), "infants_on_lap": lap_infants,
        "cabin_class": cabin if cabin in CABINS else "economy",
        "allow_third_party": True, "allow_mixed_carriers": True,
        "market": market or market_for(currency),
    }
    if max_connections is not None:
        body["max_stops"] = max(0, min(2, max_connections))
    if checked_bags:
        body["checked_bags"] = checked_bags
    path = "/fares/one-way"
    if return_date:
        body["return_date"] = return_date.isoformat()
        path = "/fares/round-trip"
    payload = await _post(path, body)
    observed = _parse_time(payload.get("observed_at"))
    party = adults + len(children) + lap_infants
    itineraries = [i for i in payload.get("itineraries") or [] if (i.get("price") or {}).get("amount") is not None]
    itineraries.sort(key=lambda i: i["price"]["amount"])
    return [normalize(i, party_size=party, observed_at=observed, booking_url=None) for i in itineraries[:limit]]


async def booking_links(ignav_id: str) -> list[dict[str, Any]]:
    """Where to buy one itinerary: each seller (airline or agency) with its own current price and URL."""
    payload = await _post("/fares/booking-links", {"ignav_id": ignav_id, "allow_third_party": True})
    rows = []
    for option in payload.get("booking_options") or []:
        for link in option.get("links") or []:
            price = link.get("price") or {}
            rows.append({
                "provider": link.get("provider_name"), "provider_type": link.get("provider_type"),
                "fare_name": link.get("fare_name"), "amount": price.get("amount"), "currency": price.get("currency"),
                "price_status": price.get("status"), "url": link.get("url"), "legs": option.get("legs"),
            })
    rows.sort(key=lambda r: (r["amount"] is None, r["amount"] or 0))
    return rows


async def cheapest_dates(
    *, origin: str, destination: str, start: date, end: date, stay_days: int | None, adults: int = 1,
    cabin: str = "economy", currency: str = "EUR", market: str | None = None,
) -> list[dict[str, Any]]:
    """Whole-trip price per departure date across a window of up to 31 days (flexible dates)."""
    body: dict[str, Any] = {
        "origin": origin.upper(), "destination": destination.upper(),
        "departure_date_range": {"start": start.isoformat(), "end": end.isoformat()},
        "adults": adults, "cabin_class": cabin if cabin in CABINS else "economy",
        "market": market or market_for(currency),
    }
    if stay_days:
        body["stay_days"] = stay_days
    payload = await _post("/fares/cheapest-dates", body)
    return [
        {"departure_date": d.get("departure_date"), "return_date": d.get("return_date"),
         "amount": (d.get("price") or {}).get("amount"), "currency": (d.get("price") or {}).get("currency"),
         "status": d.get("status"), "observed_at": payload.get("observed_at")}
        for d in payload.get("dates") or []
    ]
