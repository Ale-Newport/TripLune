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


def airport_transfer_estimate(iata: str, city_lat: float, city_lon: float) -> dict[str, Any] | None:
    """Estimated time/cost from an airport to the city centre, for total-cost comparison. Clearly an estimate:
    public transport ≈ €0.15/km (min €4), 1.3× detour at ~45 km/h average incl. waiting."""
    airport = airports.get(iata)
    if airport is None:
        return None
    km = haversine_m(airport.lat, airport.lon, city_lat, city_lon) / 1000
    road_km = km * 1.3
    return {
        "airport": iata,
        "km": round(road_km, 1),
        "minutes": round(road_km / 45 * 60 + 10),
        "cost_per_person": round(max(4.0, road_km * 0.15), 2),
        "currency": "EUR",
        "verification": "estimate",
        "basis": "Distance-based estimate (public transport ≈ €0.15/km, minimum €4)",
    }


def flight_total_cost(offer: OfferData, city_lat: float | None, city_lon: float | None, party: int) -> dict[str, Any]:
    """Ticket price + estimated ground transfers at both ends of the outbound and return slices."""
    if offer.price_total is None or city_lat is None or city_lon is None:
        return {}
    slices = offer.data.get("slices", [])
    transfers = []
    if slices:
        arrival = airport_transfer_estimate(slices[0]["destination"], city_lat, city_lon)
        if arrival:
            transfers.append(arrival)
        if len(slices) > 1:
            departure = airport_transfer_estimate(slices[1]["origin"], city_lat, city_lon)
            if departure:
                transfers.append(departure)
    extra = sum(Decimal(str(t["cost_per_person"])) for t in transfers) * party
    return {
        "ticket": float(offer.price_total),
        "transfers_estimate": float(extra),
        "total_estimate": float(offer.price_total + extra),
        "transfer_minutes": sum(t["minutes"] for t in transfers),
        "transfers": transfers,
        "currency_note": "Transfer estimate in EUR" if offer.currency != "EUR" else None,
    }
