"""Normalisation of offers across providers: currency, freshness, duplicates and total-cost adjustments."""

from __future__ import annotations

from datetime import UTC, datetime, timedelta
from decimal import Decimal
from typing import Any

from app.providers import airports, fx
from app.providers.base import OfferData, ProviderError
from app.providers.geo import haversine_m

# How long a price stays "fresh" per verification level when the provider does not give an expiry.
FRESHNESS = {"live": timedelta(minutes=30), "observed": timedelta(minutes=60), "cached": timedelta(hours=24),
             "estimate": timedelta(days=7)}


def freshness(offer: OfferData, now: datetime | None = None) -> str:
    """fresh | stale | expired | n/a — shown on every price, and re-checked before any booking."""
    now = now or datetime.now(UTC)
    if offer.verification == "unverified" or offer.price_total is None:
        return "n/a"
    if offer.valid_until and offer.valid_until < now:
        return "expired"
    ttl = FRESHNESS.get(offer.verification)
    if ttl and offer.checked_at + ttl < now:
        return "stale"
    return "fresh"


async def convert_offers(offers: list[OfferData], target: str) -> list[dict[str, Any]]:
    """Attach a converted display price; the original currency is kept as the authoritative amount."""
    out = []
    table_cache: dict[str, dict[str, Any]] = {}
    for offer in offers:
        item = offer.model_dump(mode="json")
        item["freshness"] = freshness(offer)
        item["dedupe_key"] = offer.dedupe_key()
        if offer.price_total is not None and offer.currency and offer.currency.upper() != target.upper():
            try:
                table = table_cache.get(offer.currency) or await fx.rates(offer.currency)
                table_cache[offer.currency] = table
                rate = table["rates"].get(target.upper())
                if rate:
                    item["display_price"] = {
                        "amount": float((offer.price_total * rate).quantize(Decimal("0.01"))),
                        "currency": target.upper(),
                        "converted": True,
                        "rate": float(rate),
                        "rate_date": table["date"],
                        "rate_source": table["source"],
                    }
            except ProviderError:
                item["display_price"] = None
        elif offer.price_total is not None:
            item["display_price"] = {"amount": float(offer.price_total), "currency": offer.currency, "converted": False}
        out.append(item)
    return out


def dedupe(offers: list[OfferData]) -> list[OfferData]:
    """Keep the best-verified, cheapest copy of the same flight/hotel found through several providers."""
    rank = {"live": 0, "observed": 1, "cached": 2, "estimate": 3, "unverified": 4}
    best: dict[str, OfferData] = {}
    order: list[str] = []
    for offer in offers:
        key = offer.dedupe_key()
        current = best.get(key)
        if current is None:
            best[key] = offer
            order.append(key)
            continue
        better = (rank[offer.verification], offer.price_total or Decimal("1e12")) < (
            rank[current.verification], current.price_total or Decimal("1e12"))
        if better:
            best[key] = offer
    return [best[k] for k in order]


def airport_access(iata: str, city_lat: float, city_lon: float) -> dict[str, Any] | None:
    """Distance and approximate travel time from an airport to the destination centre.

    A planning estimate of *time only* (1.3× detour at ~45 km/h incl. waiting), used to compare airports such as
    Ciampino vs Fiumicino. It carries no price: transfer fares are only shown when a provider returns them.
    """
    airport = airports.get(iata)
    if airport is None:
        return None
    road_km = haversine_m(airport.lat, airport.lon, city_lat, city_lon) / 1000 * 1.3
    return {"airport": iata, "km": round(road_km, 1), "minutes": round(road_km / 45 * 60 + 10),
            "verification": "estimate", "basis": "Distance-based time estimate; no fare"}


def flight_access(offer: OfferData, city_lat: float | None, city_lon: float | None) -> dict[str, Any]:
    """Airport ↔ destination access for the outbound arrival and the return departure (time estimates only)."""
    if city_lat is None or city_lon is None:
        return {}
    slices = offer.data.get("slices", [])
    if not slices:
        return {}
    ends = [airport_access(slices[0]["destination"], city_lat, city_lon)]
    if len(slices) > 1:
        ends.append(airport_access(slices[1]["origin"], city_lat, city_lon))
    ends = [e for e in ends if e]
    return {"transfers": ends, "minutes": sum(e["minutes"] for e in ends)} if ends else {}


def planning_transfer_estimate(access: dict[str, Any], party: int) -> dict[str, Any] | None:
    """Orientative transfer cost, only when the user asks for planning estimates. Never part of a price or total."""
    if not access.get("transfers"):
        return None
    per_person = sum(max(4.0, t["km"] * 0.15) for t in access["transfers"])
    return {"amount": round(per_person * party, 2), "currency": "EUR", "verification": "estimate",
            "basis": "Orientative public-transport estimate (≈ €0.15/km, minimum €4 per trip); not a fare"}
