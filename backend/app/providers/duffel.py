"""Duffel flights: live offers (search), single-offer refresh (re-price) and order creation.

Test mode (``duffel_test_…`` tokens) returns realistic offers from "Duffel Airways" and allows orders paid from the
test balance — never real money. Order creation is only reachable through the booking flow after the user has seen
the refreshed price and explicitly confirmed.
"""

from __future__ import annotations

import re
from datetime import date, datetime
from decimal import Decimal
from typing import Any

from app.config import get_settings
from app.providers.base import ImageRef, OfferData, ProviderError, ProviderErrorKind
from app.providers.http import http

PROVIDER = "duffel"
DURATION_RE = re.compile(r"P(?:(\d+)D)?T?(?:(\d+)H)?(?:(\d+)M)?")


def configured() -> bool:
    return get_settings().duffel_access_token is not None


def is_test_mode() -> bool:
    token = get_settings().duffel_access_token
    return bool(token and token.get_secret_value().startswith("duffel_test_"))


def _headers() -> dict[str, str]:
    token = get_settings().duffel_access_token
    if token is None:
        raise ProviderError(PROVIDER, ProviderErrorKind.not_configured, "Set TRIPLUNE_DUFFEL_ACCESS_TOKEN to search flights")
    return {
        "Authorization": f"Bearer {token.get_secret_value()}",
        "Duffel-Version": "v2",
        "Accept": "application/json",
        "Content-Type": "application/json",
        "Accept-Encoding": "gzip",
    }


def iso_minutes(value: str | None) -> int | None:
    if not value:
        return None
    m = DURATION_RE.fullmatch(value)
    if not m:
        return None
    days, hours, minutes = (int(x) if x else 0 for x in m.groups())
    return days * 1440 + hours * 60 + minutes


def aware(local: str | None, tz: str | None) -> str | None:
    """Duffel times are airport-local without offset; attach the airport's time zone (from the place object)."""
    if not local:
        return None
    parsed = datetime.fromisoformat(local)
    if parsed.tzinfo is not None:
        return parsed.isoformat()
    if not tz:
        return None
    from zoneinfo import ZoneInfo

    return parsed.replace(tzinfo=ZoneInfo(tz)).isoformat()


def _baggage(segment: dict[str, Any]) -> dict[str, int]:
    bags: dict[str, int] = {}
    for pax in segment.get("passengers", [])[:1]:
        for bag in pax.get("baggages", []):
            bags[bag["type"]] = bags.get(bag["type"], 0) + int(bag.get("quantity", 0))
    return bags


def normalize_offer(raw: dict[str, Any], party_size: int) -> OfferData:
    slices = []
    for sl in raw.get("slices", []):
        segments = [
            {
                "carrier": (seg.get("marketing_carrier") or {}).get("iata_code"),
                "carrier_name": (seg.get("marketing_carrier") or {}).get("name"),
                "operating_carrier": (seg.get("operating_carrier") or {}).get("name"),
                "flight_number": seg.get("marketing_carrier_flight_number"),
                "origin": (seg.get("origin") or {}).get("iata_code"),
                "destination": (seg.get("destination") or {}).get("iata_code"),
                "departing_at": seg.get("departing_at"),
                "arriving_at": seg.get("arriving_at"),
                "departing_tz": (seg.get("origin") or {}).get("time_zone"),
                "arriving_tz": (seg.get("destination") or {}).get("time_zone"),
                "departing_at_utc_offset": aware(seg.get("departing_at"), (seg.get("origin") or {}).get("time_zone")),
                "arriving_at_utc_offset": aware(seg.get("arriving_at"), (seg.get("destination") or {}).get("time_zone")),
                "duration_minutes": iso_minutes(seg.get("duration")),
                "aircraft": (seg.get("aircraft") or {}).get("name"),
                "cabin": ((seg.get("passengers") or [{}])[0]).get("cabin_class_marketing_name")
                or ((seg.get("passengers") or [{}])[0]).get("cabin_class"),
                "baggage": _baggage(seg),
            }
            for seg in sl.get("segments", [])
        ]
        slices.append(
            {
                "origin": (sl.get("origin") or {}).get("iata_code"),
                "origin_name": (sl.get("origin") or {}).get("name"),
                "destination": (sl.get("destination") or {}).get("iata_code"),
                "destination_name": (sl.get("destination") or {}).get("name"),
                "departing_at": segments[0]["departing_at"] if segments else None,
                "arriving_at": segments[-1]["arriving_at"] if segments else None,
                "departing_at_offset": segments[0]["departing_at_utc_offset"] if segments else None,
                "arriving_at_offset": segments[-1]["arriving_at_utc_offset"] if segments else None,
                "duration_minutes": iso_minutes(sl.get("duration")),
                "stops": max(0, len(segments) - 1),
                "fare_brand": sl.get("fare_brand_name"),
                "segments": segments,
            }
        )
    conditions = raw.get("conditions") or {}
    refund = conditions.get("refund_before_departure") or {}
    change = conditions.get("change_before_departure") or {}
    owner = raw.get("owner") or {}
    route = " → ".join([slices[0]["origin"], slices[0]["destination"]]) if slices else "Flight"
    first_bags = slices[0]["segments"][0]["baggage"] if slices and slices[0]["segments"] else {}
    return OfferData(
        category="flight",
        provider=PROVIDER,
        external_id=raw["id"],
        title=f"{owner.get('name', 'Flight')} · {route}" + (" (round trip)" if len(slices) == 2 else ""),
        url=None,  # booked in-app through Duffel; no public page per offer
        price_total=Decimal(raw["total_amount"]),
        currency=raw["total_currency"],
        price_breakdown={
            "base": raw.get("base_amount"),
            "tax": raw.get("tax_amount"),
            "currency": raw.get("base_currency") or raw.get("total_currency"),
            "per_person": str(round(Decimal(raw["total_amount"]) / max(1, party_size), 2)),
        },
        taxes_included=True,
        party_size=party_size,
        valid_until=datetime.fromisoformat(raw["expires_at"].replace("Z", "+00:00")) if raw.get("expires_at") else None,
        availability="available",
        verification="live",
        cancellation={
            "refundable": refund.get("allowed"),
            "refund_penalty": refund.get("penalty_amount"),
            "changeable": change.get("allowed"),
            "change_penalty": change.get("penalty_amount"),
            "penalty_currency": refund.get("penalty_currency") or change.get("penalty_currency"),
        },
        inclusions={"baggage": first_bags},
        data={
            "slices": slices,
            "airline": owner.get("name"),
            "airline_iata": owner.get("iata_code"),
            "emissions_kg": raw.get("total_emissions_kg"),
            "test_mode": raw.get("live_mode") is False,
            # An order must reference these ids, one per traveller, in the same order.
            "passengers": [{"id": p.get("id"), "type": p.get("type"), "age": p.get("age")}
                           for p in raw.get("passengers") or []],
            "requires_instant_payment": (raw.get("payment_requirements") or {}).get("requires_instant_payment"),
        },
        images=[ImageRef(url=owner["logo_symbol_url"], kind="illustration", subject=f"{owner.get('name')} logo")]
        if owner.get("logo_symbol_url")
        else [],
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
    limit: int = 30,
) -> list[OfferData]:
    passengers: list[dict[str, Any]] = [{"type": "adult"} for _ in range(adults)]
    passengers += [{"age": age} for age in children_ages or []]
    slices = [{"origin": origin, "destination": destination, "departure_date": depart.isoformat()}]
    if return_date:
        slices.append({"origin": destination, "destination": origin, "departure_date": return_date.isoformat()})
    body: dict[str, Any] = {"data": {"slices": slices, "passengers": passengers, "cabin_class": cabin}}
    if max_connections is not None:
        body["data"]["max_connections"] = max_connections
    resp = await http.request(
        PROVIDER,
        "POST",
        f"{get_settings().duffel_base_url}/air/offer_requests",
        params={"return_offers": "true", "supplier_timeout": 20000},
        json_body=body,
        headers=_headers(),
        timeout=45,
        retries=1,
    )
    offers = (resp.json().get("data") or {}).get("offers") or []
    offers.sort(key=lambda o: Decimal(o["total_amount"]))
    party = len(passengers)
    return [normalize_offer(o, party) for o in offers[:limit]]


async def refresh_offer(offer_id: str, party_size: int) -> OfferData:
    """Fetch the latest price/availability for an offer before booking (Duffel re-prices on GET)."""
    resp = await http.request(
        PROVIDER, "GET", f"{get_settings().duffel_base_url}/air/offers/{offer_id}", headers=_headers(), timeout=30
    )
    return normalize_offer(resp.json()["data"], party_size)


async def create_order(
    offer_id: str, passengers: list[dict[str, Any]], amount: Decimal, currency: str
) -> dict[str, Any]:
    """Create an order paid from the Duffel balance. Only test-mode tokens are allowed unless explicitly enabled."""
    if not is_test_mode():
        raise ProviderError(
            PROVIDER,
            ProviderErrorKind.unsupported,
            "Live Duffel orders need Duffel Payments and a commercial agreement; only test-mode orders are enabled.",
        )
    body = {
        "data": {
            "type": "instant",
            "selected_offers": [offer_id],
            "passengers": passengers,
            "payments": [{"type": "balance", "currency": currency, "amount": str(amount)}],
        }
    }
    resp = await http.request(
        PROVIDER, "POST", f"{get_settings().duffel_base_url}/air/orders", json_body=body, headers=_headers(), timeout=60,
        retries=0,
    )
    data = resp.json()["data"]
    return {
        "order_id": data["id"],
        "booking_reference": data.get("booking_reference"),
        "total_amount": data.get("total_amount"),
        "total_currency": data.get("total_currency"),
        "live_mode": data.get("live_mode"),
    }
