"""Catalogue of providers and category-level searches that fan out to every configured source in parallel.

A category search never fails as a whole because one provider failed: errors are collected and returned next to the
results so the UI can say "Duffel didn't answer; showing other sources".
"""

from __future__ import annotations

import asyncio
from collections.abc import Awaitable
from dataclasses import dataclass, field
from datetime import UTC, date, datetime, time, timedelta
from typing import Any

from app.config import get_settings
from app.i18n import t
from app.providers import airports, duffel, ignav, links, pois, stays, transit, viator, xotelo
from app.providers.base import OfferData, ProviderError, ProviderErrorKind, ProviderInfo
from app.providers.geo import haversine_m
from app.providers.routing import intercity_mode


def provider_infos() -> list[ProviderInfo]:
    s = get_settings()
    return [
        ProviderInfo(name="duffel", category="flight", label="Duffel", access="key", configured=duffel.configured(),
                     capabilities=["search", "reprice", "book_test"], docs_url="https://duffel.com/docs",
                     note="Self-serve test token; live booking needs a Duffel commercial agreement."),
        ProviderInfo(name="ignav", category="flight", label="Ignav live fares", access="key", configured=ignav.configured(),
                     capabilities=["search", "cheapest_dates", "booking_links", "reprice"], docs_url="https://ignav.com/docs",
                     note="Self-serve key with a free tier (1,000 requests). Fares from airlines and agencies; the "
                          "purchase happens on the seller's site."),
        ProviderInfo(name="xotelo", category="stay", label="Hotel rates via Tripadvisor (Xotelo)", access="open",
                     configured=xotelo.configured(), capabilities=["search", "rates", "availability", "price_calendar"],
                     docs_url="https://xotelo.com",
                     note="Keyless live rates per booking site (Booking.com, Agoda, Trip.com, Expedia, hotel sites…). "
                          "Covers places with a Tripadvisor ID in Wikidata; free endpoints have no SLA."),
        ProviderInfo(name="liteapi", category="stay", label="LiteAPI", access="key", configured=stays.liteapi_configured(),
                     capabilities=["search", "rates", "prebook", "book (sandbox only)"], docs_url="https://docs.liteapi.travel"),
        ProviderInfo(name="booking_demand", category="stay", label="Booking.com Demand API", access="partner",
                     configured=stays.booking_configured(), capabilities=[],
                     docs_url="https://developers.booking.com/demand",
                     note="Requires an approved Booking.com affiliate partnership."),
        ProviderInfo(name="viator", category="experience", label="Viator Partner API", access="key",
                     configured=viator.configured(), capabilities=["search", "availability"],
                     docs_url="https://docs.viator.com/partner-api/"),
        ProviderInfo(name="getyourguide", category="experience", label="GetYourGuide Partner API", access="partner",
                     configured=s.getyourguide_api_key is not None, capabilities=[],
                     docs_url="https://code.getyourguide.com/partner-api-spec/",
                     note="Requires GetYourGuide partner approval; link-out search is used meanwhile."),
        ProviderInfo(name="transitous", category="transport", label="Transitous (open timetables)", access="open",
                     configured=True, capabilities=["rail", "bus", "ferry", "urban_transit"],
                     docs_url="https://transitous.org"),
        ProviderInfo(name="overpass", category="places", label="OpenStreetMap (Overpass)", access="open", configured=True,
                     capabilities=["sights", "food", "stays", "indoor"], docs_url="https://wiki.openstreetmap.org/wiki/Overpass_API"),
        ProviderInfo(name="open_meteo", category="weather", label="Open-Meteo", access="open", configured=True,
                     capabilities=["forecast_16d", "climate"], docs_url="https://open-meteo.com"),
        ProviderInfo(name="frankfurter", category="fx", label="ECB rates via Frankfurter", access="open", configured=True,
                     capabilities=["latest"], docs_url="https://frankfurter.dev"),
        ProviderInfo(name="govuk_fcdo", category="advice", label="GOV.UK Foreign travel advice", access="open",
                     configured=True, capabilities=["entry_requirements", "safety"], docs_url="https://www.gov.uk/foreign-travel-advice"),
        ProviderInfo(name="wikipedia", category="content", label="Wikipedia & Wikimedia Commons", access="open",
                     configured=True, capabilities=["summaries", "photos"], docs_url="https://api.wikimedia.org"),
        ProviderInfo(name="links", category="links", label="Provider search links", access="open", configured=True,
                     capabilities=["google_flights", "skyscanner", "booking_com", "airbnb", "getyourguide", "viator"],
                     note="Opens the provider's own search. In the app, “Check live prices” reads the prices the user "
                          "sees on that page (user-initiated, on the device; see POST /v1/captures)."),
    ]


@dataclass
class CategoryResult:
    category: str
    offers: list[OfferData] = field(default_factory=list)
    places: list[dict[str, Any]] = field(default_factory=list)
    itineraries: list[dict[str, Any]] = field(default_factory=list)
    errors: list[dict[str, Any]] = field(default_factory=list)
    sources: list[str] = field(default_factory=list)
    notes: list[str] = field(default_factory=list)

    def as_dict(self) -> dict[str, Any]:
        return {
            "category": self.category,
            "offers": [o.model_dump(mode="json") for o in self.offers],
            "places": self.places,
            "itineraries": self.itineraries,
            "errors": self.errors,
            "sources": self.sources,
            "notes": self.notes,
        }


async def _gather(result: CategoryResult, tasks: dict[str, Awaitable[Any]]) -> dict[str, Any]:
    names = list(tasks)
    outcomes = await asyncio.gather(*tasks.values(), return_exceptions=True)
    ok: dict[str, Any] = {}
    for name, outcome in zip(names, outcomes, strict=True):
        if isinstance(outcome, ProviderError):
            if outcome.kind != ProviderErrorKind.not_configured:
                result.errors.append(outcome.as_dict())
        elif isinstance(outcome, BaseException):
            result.errors.append({"provider": name, "kind": "internal", "message": type(outcome).__name__})
        else:
            ok[name] = outcome
            result.sources.append(name)
    return ok


def _sandbox(offer: OfferData) -> bool:
    """A provider test-environment result (see evidence.is_sandbox): shown to try bookings, never a real price."""
    return bool((offer.data or {}).get("test_mode") or (offer.data or {}).get("sandbox"))


async def search_flights(
    *,
    origin: str,
    destination: str,
    depart: date,
    return_date: date | None,
    adults: int,
    children_ages: list[int] | None = None,
    cabin: str = "economy",
    max_connections: int | None = None,
    currency: str = "EUR",
    lang: str = "en",
) -> CategoryResult:
    result = CategoryResult("flight")
    tasks: dict[str, Awaitable[Any]] = {}
    if ignav.configured():
        tasks["ignav"] = ignav.search(
            origin=origin, destination=destination, depart=depart, return_date=return_date, adults=adults,
            children_ages=children_ages, cabin=cabin, max_connections=max_connections, currency=currency,
        )
    if duffel.configured():
        tasks["duffel"] = duffel.search(
            origin=origin, destination=destination, depart=depart, return_date=return_date, adults=adults,
            children_ages=children_ages, cabin=cabin, max_connections=max_connections,
        )
    ok = await _gather(result, tasks)
    for offers in ok.values():
        result.offers.extend(offers)
    live = sorted({o.provider for o in result.offers if not _sandbox(o)})
    if live:
        result.notes.append(t(lang, "flight_prices_live", source=", ".join(n.capitalize() for n in live),
                              time=datetime.now(UTC).strftime("%H:%M")))
    if any(_sandbox(o) for o in result.offers):
        result.notes.append(t(lang, "sandbox_offers", source="Duffel"))
    if not result.offers:
        configured = duffel.configured() or ignav.configured()
        result.notes.append(t(lang, "no_flight_prices", why="" if configured else t(lang, "no_flight_api")))
    result.offers.extend(links.flight_link_offers(origin, destination, depart, return_date, adults))
    return result


async def search_stays(
    *,
    city: str,
    country_code: str | None,
    lat: float | None,
    lon: float | None,
    checkin: date,
    checkout: date,
    adults: int,
    currency: str = "EUR",
    lang: str = "en",
) -> CategoryResult:
    result = CategoryResult("stay")
    tasks: dict[str, Awaitable[Any]] = {}
    if xotelo.configured():
        tasks["xotelo"] = xotelo.search(city=city, lat=lat, lon=lon, checkin=checkin, checkout=checkout, adults=adults,
                                        currency=currency, lang=lang)
    if stays.liteapi_configured() and country_code:
        tasks["liteapi"] = stays.liteapi_search(
            city=city, country_code=country_code, checkin=checkin, checkout=checkout, adults=adults, currency=currency,
            center=(lat, lon) if lat is not None and lon is not None else None,
        )
    if lat is not None and lon is not None:
        tasks["overpass"] = stays.osm_stays(lat, lon)
    ok = await _gather(result, tasks)
    for name in ("xotelo", "liteapi"):
        result.offers.extend(ok.get(name) or [])
    if "overpass" in ok:
        result.places = ok["overpass"]
    if any(o.provider == "xotelo" and o.price_total is not None for o in result.offers):
        result.notes.append(t(lang, "stay_prices_live", time=datetime.now(UTC).strftime("%H:%M")))
    if any(_sandbox(o) for o in result.offers):
        result.notes.append(t(lang, "sandbox_offers", source="LiteAPI"))
    if not any(o.price_total is not None and not _sandbox(o) for o in result.offers):
        configured = xotelo.configured() or stays.liteapi_configured()
        result.notes.append(t(lang, "no_stay_prices_here" if configured else "no_stay_prices"))
    result.offers.extend(links.stay_link_offers(city, checkin, checkout, adults))
    return result


async def search_experiences(
    *, city: str, lat: float | None, lon: float | None, start: date | None, end: date | None, currency: str = "EUR",
    indoor_only: bool = False,
) -> CategoryResult:
    result = CategoryResult("experience")
    tasks: dict[str, Awaitable[Any]] = {}
    if viator.configured():
        tasks["viator"] = viator.search(destination=city, lat=lat, lon=lon, start=start, end=end, currency=currency)
    if lat is not None and lon is not None:
        tasks["overpass"] = pois.nearby(lat, lon, categories=["indoor"] if indoor_only else ["sights"], radius_m=4000)
    ok = await _gather(result, tasks)
    if "viator" in ok:
        result.offers.extend(ok["viator"])
    if "overpass" in ok:
        result.places = [p.model_dump() for p in ok["overpass"]]
    result.offers.extend(links.experience_link_offers(city, start))
    return result


async def search_transport(
    *,
    from_name: str,
    from_lat: float,
    from_lon: float,
    to_name: str,
    to_lat: float,
    to_lon: float,
    when: datetime | date,
    lang: str = "en",
) -> CategoryResult:
    result = CategoryResult("transport")
    if isinstance(when, date) and not isinstance(when, datetime):
        when = datetime.combine(when, time(8, 0), tzinfo=UTC)
    tasks: dict[str, Awaitable[Any]] = {"transitous": transit.plan(from_lat, from_lon, to_lat, to_lon, when)}
    ok = await _gather(result, tasks)
    for it in ok.get("transitous", []):
        result.itineraries.append(it.model_dump(mode="json"))
    km = haversine_m(from_lat, from_lon, to_lat, to_lon) / 1000
    drive = intercity_mode(from_lat, from_lon, to_lat, to_lon)
    result.itineraries.append(
        {
            "source": "triplune_estimate",
            "duration_minutes": drive.minutes,
            "transfers": 0,
            "legs": [{"mode": drive.mode.upper(), "from_name": from_name, "to_name": to_name,
                      "duration_minutes": drive.minutes, "distance_m": drive.meters}],
            "verification": "estimate",
            "note": t(lang, "estimate_note", km=km, mode=drive.mode.replace("_", " ")),
            "booking_url": links.rome2rio(from_name, to_name),
        }
    )
    if km > 500:
        near_from = airports.nearest(from_lat, from_lon, limit=2, large_only=True)
        near_to = airports.nearest(to_lat, to_lon, limit=2, large_only=True)
        if near_from and near_to:
            result.notes.append(t(lang, "flying_faster", a=", ".join(a.iata for a in near_from), b=", ".join(a.iata for a in near_to)))
    return result


def default_checkout(checkin: date, nights: int) -> date:
    return checkin + timedelta(days=max(1, nights))
