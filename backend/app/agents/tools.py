"""Typed tools available to the travel assistant.

Each tool validates its arguments, calls deterministic services/providers, stores full results as artifacts (refs the
final answer can render) and returns a *compact* JSON summary to the model to keep token costs low. Tools never
perform irreversible actions: itinerary changes become proposals the user approves; bookings are never made here.
"""

from __future__ import annotations

import asyncio
import uuid
from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from datetime import UTC, date, datetime, timedelta
from decimal import Decimal
from typing import Any

from sqlalchemy import select

from app.agents import research
from app.agents.context import JobContext
from app.agents.llm import ToolSpec
from app.agents.schema import DATE, array, boolean, enum, integer, number, obj, string
from app.models import Stop, Trip, TripEvent
from app.providers import advice, airports, fx, pois, registry, weather, wiki
from app.providers.base import ProviderError
from app.providers.geo import search_cities
from app.services import changes, itinerary, scoring
from app.services import offers as offer_svc
from app.services.serialize import row_to_dict

Handler = Callable[[JobContext, dict[str, Any]], Awaitable[dict[str, Any]]]


@dataclass
class Tool:
    spec: ToolSpec
    handler: Handler
    label: str  # human progress label, e.g. "Searching flights"
    agent: str  # which specialist capability this belongs to


TOOLS: dict[str, Tool] = {}


def tool(name: str, description: str, parameters: dict[str, Any], label: str, agent: str) -> Callable[[Handler], Handler]:
    def deco(fn: Handler) -> Handler:
        TOOLS[name] = Tool(ToolSpec(name, description, parameters), fn, label, agent)
        return fn

    return deco


def _d(value: str | None) -> date | None:
    return date.fromisoformat(value) if value else None


async def _city(ctx: JobContext, name: str) -> Any:
    city = await research.resolve_city(name, ctx.language)
    if city is None:
        raise ProviderError("geocoding", "unsupported", f"Unknown place {name}")  # type: ignore[arg-type]
    return city


# --- Destination researcher ---------------------------------------------------------------------------------------------


@tool(
    "find_destinations",
    "Resolve a place name to real cities/regions (coordinates, country, timezone). Use before researching a place.",
    obj({"query": string("Place name, e.g. 'Kyoto' or 'Lake Como'")}),
    "Looking up places", "destination_researcher",
)
async def find_destinations(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    cities = await search_cities(args["query"], language=ctx.language, count=5)
    refs = [ctx.put("city", c.model_dump()) for c in cities]
    return {"results": [{"ref": r, "name": c.name, "country": c.country, "region": c.admin1, "population": c.population}
                        for r, c in zip(refs, cities, strict=True)]}


@tool(
    "destination_guide",
    "Get a factual overview of a destination: Wikipedia summary with a real photo, notable sights from "
    "OpenStreetMap (with opening hours when mapped) and nearest airports.",
    obj({"place": string(), "interests": array(enum(["sights", "indoor", "food", "nightlife", "nature"]))}),
    "Researching destination", "destination_researcher",
)
async def destination_guide(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    city = await _city(ctx, args["place"])
    cats = sorted(set(args.get("interests") or ["sights"]))
    summary, places = await asyncio.gather(
        wiki.summary(city.name, lang=ctx.language if ctx.language in {"en", "es", "fr", "de", "it"} else "en"),
        pois.nearby(city.lat, city.lon, categories=cats, radius_m=5000, limit=20),
        return_exceptions=True,
    )
    place_refs = [] if isinstance(places, BaseException) else [ctx.put("place", p.model_dump()) for p in places]
    guide = {
        "name": city.name, "country_code": city.country_code, "lat": city.lat, "lon": city.lon, "timezone": city.timezone,
        "summary": None if isinstance(summary, BaseException) or summary is None else summary.model_dump(),
        "place_refs": place_refs,
        "airports": [a.model_dump() for a in airports.nearest(city.lat, city.lon, limit=3)],
    }
    ref = ctx.put("guide", guide)
    return {
        "ref": ref,
        "summary": (guide["summary"] or {}).get("extract", "")[:500] if guide["summary"] else None,
        "places": [{"ref": r, "name": ctx.artifacts[r]["name"], "type": ctx.artifacts[r].get("subcategory"),
                    "indoor": ctx.artifacts[r].get("indoor")} for r in place_refs[:15]],
        "airports": [a["iata"] for a in guide["airports"]],
    }


@tool(
    "find_places",
    "Find real places near a destination or point: sights, indoor activities, food, nightlife, nature, stays or "
    "transport hubs. Returns OpenStreetMap places (no prices).",
    obj({
        "place": string("City or area name; ignored when lat/lon given"),
        "lat": number(), "lon": number(),
        "category": enum(["sights", "indoor", "food", "nightlife", "nature", "stays", "transport"]),
        "radius_m": integer(),
    }, optional={"lat", "lon", "radius_m"}),
    "Finding places", "experience_researcher",
)
async def find_places(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    lat, lon = args.get("lat"), args.get("lon")
    if lat is None or lon is None:
        city = await _city(ctx, args["place"])
        lat, lon = city.lat, city.lon
    places = await pois.nearby(lat, lon, categories=[args["category"]], radius_m=args.get("radius_m") or 2500, limit=20)
    refs = [ctx.put("place", p.model_dump()) for p in places]
    return {"places": [{"ref": r, "name": p.name, "type": p.subcategory, "indoor": p.indoor,
                        "distance_m": round(p.distance_m or 0), "opening_hours": p.opening_hours}
                       for r, p in zip(refs, places, strict=True)]}


# --- Flight / stay / experience / transport researchers ---------------------------------------------------------------------


async def _flight_code(ctx: JobContext, value: str) -> tuple[str, Any]:
    """IATA airport/city code for a code or a place name, plus the place (for coordinates)."""
    if len(value) == 3 and value.isalpha():
        up = value.upper()
        if up in airports.METRO_CODES or airports.get(up):
            ap = airports.get(airports.expand(up)[0])
            return up, ap
    city = await _city(ctx, value)
    near = airports.candidates(city.lat, city.lon, limit=1)
    if not near:
        raise ProviderError("airports", "unsupported", f"No airport near {value}")  # type: ignore[arg-type]
    return near[0][0], city


@tool(
    "search_flights",
    "Search real flight offers. Origin/destination may be IATA airport or city codes (LON, TYO) or city names. "
    "Returns ranked offers with live prices when a flight API is configured, otherwise search links.",
    obj({
        "origin": string(), "destination": string(), "depart_date": DATE, "return_date": DATE,
        "adults": integer(minimum=1, maximum=9), "children_ages": array(integer()),
        "cabin": enum(["economy", "premium_economy", "business", "first"]), "direct_only": boolean(),
        "rank_by": enum(["best_value", "cheapest", "fastest", "comfort"]),
    }, optional={"return_date"}),
    "Searching flights", "flight_researcher",
)
async def search_flights(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    (o_code, _), (d_code, d_place) = await asyncio.gather(_flight_code(ctx, args["origin"]), _flight_code(ctx, args["destination"]))
    result = await registry.search_flights(
        origin=o_code, destination=d_code, depart=date.fromisoformat(args["depart_date"]),
        return_date=_d(args.get("return_date")), adults=args["adults"], children_ages=args.get("children_ages") or [],
        cabin=args["cabin"], max_connections=0 if args["direct_only"] else None, currency=ctx.currency,
        lang=ctx.language,
    )
    offers = offer_svc.dedupe(result.offers)
    lat, lon = getattr(d_place, "lat", None), getattr(d_place, "lon", None)
    access = {o.external_id or "": offer_svc.flight_access(o, lat, lon) for o in offers}
    ranked = scoring.rank(offers, "flight", args["rank_by"], access_minutes={k: v["minutes"] for k, v in access.items() if v})
    for item in ranked:
        if acc := access.get(item["offer"].external_id or ""):
            item["access"] = acc
    refs = await research._save_offers(ctx, ranked[:15], "flight")
    await _emit_partial(ctx, "flight_comparison", refs)
    return {
        "offers": [_offer_summary(ctx, r) for r in refs[:10]],
        "errors": result.errors, "notes": result.notes,
    }


@tool(
    "find_cheapest_dates",
    "Flexible dates: the whole-trip fare for the party for each departure day in a window (e.g. 'any weekend in "
    "March', 'the cheapest week in May'). Optional departure weekdays (0=Mon … 4=Fri) and a price cap. Several "
    "destinations can be compared; each destination costs one request per 31 days, within the search's budget. "
    "Prices come from Ignav; re-check a chosen date with search_flights before proposing it.",
    obj({
        "origin": string(), "destinations": array(string(), "Places or airport/city codes, at most 8"),
        "window_start": DATE, "window_end": DATE, "nights": integer(minimum=1, maximum=30),
        "adults": integer(minimum=1, maximum=9), "depart_weekdays": array(integer(minimum=0, maximum=6)),
        "max_price": number("Whole-party cap in the user's currency"),
    }, optional={"depart_weekdays", "max_price"}),
    "Searching flexible dates", "flight_researcher",
)
async def find_cheapest_dates(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    from app.providers import control, ignav

    if not ignav.configured():
        return {"error": "Flexible-date fares need the Ignav flight API (TRIPLUNE_IGNAV_API_KEY).", "refs": []}
    start, end = date.fromisoformat(args["window_start"]), date.fromisoformat(args["window_end"])
    if end < start or (end - start).days > 92:
        return {"error": "Use a window of up to three months.", "refs": []}
    windows: list[tuple[date, date]] = []
    cursor = start
    while cursor <= end:
        windows.append((cursor, min(end, cursor + timedelta(days=30))))
        cursor += timedelta(days=31)
    o_code, _ = await _flight_code(ctx, args["origin"])
    dests = [d for d in dict.fromkeys(args["destinations"]) if d][:8]
    left = control.remaining_job_budget("ignav")
    if left is not None:
        dests = dests[: max(1, left // len(windows))]
    weekdays = set(args.get("depart_weekdays") or [])
    cap = args.get("max_price")
    refs: list[str] = []
    errors: list[dict[str, Any]] = []

    async def one(dest: str) -> None:
        try:
            d_code, place = await _flight_code(ctx, dest)
        except ProviderError as exc:
            errors.append(exc.as_dict())
            return
        days: list[dict[str, Any]] = []
        for w_start, w_end in windows:
            try:
                rows = await ignav.cheapest_dates(origin=o_code, destination=d_code, start=w_start, end=w_end,
                                                  stay_days=args["nights"], adults=args["adults"], currency=ctx.currency)
            except ProviderError as exc:
                errors.append(exc.as_dict())
                continue
            for r in rows:
                if r.get("amount") is None or not r.get("departure_date"):
                    continue
                dep = date.fromisoformat(r["departure_date"])
                if weekdays and dep.weekday() not in weekdays:
                    continue
                days.append({**r, "weekday": dep.weekday(), "within_cap": cap is None or r["amount"] <= cap,
                             "verification_level": "price_checked" if r.get("status") == "verified" else "price_reported"})
        if not days:
            return
        days.sort(key=lambda r: r["departure_date"])
        cheapest = min(days, key=lambda r: r["amount"])
        name = getattr(place, "name", None) or dest
        refs.append(ctx.put("price_calendar", {
            "origin": o_code, "destination": d_code, "destination_name": name, "nights": args["nights"],
            "adults": args["adults"], "currency": cheapest.get("currency"), "days": days, "cheapest": cheapest,
            "within_cap": sum(1 for r in days if r["within_cap"]), "max_price": cap, "provider": "ignav",
            "price_basis": "Whole round trip for all travellers, as Ignav reported it; bags and seats not included",
            "note": "Re-check the chosen date before booking: calendar fares can change or sell out.",
        }))

    await asyncio.gather(*(one(d) for d in dests))
    refs.sort(key=lambda r: ctx.artifacts[r]["cheapest"]["amount"])
    return {
        "refs": refs,
        "results": [{"ref": r, "destination": ctx.artifacts[r]["destination_name"],
                     "cheapest": ctx.artifacts[r]["cheapest"], "dates_within_cap": ctx.artifacts[r]["within_cap"]}
                    for r in refs],
        "errors": errors, "searched": len(dests), "requested": len(args["destinations"]),
    }


async def _emit_partial(ctx: JobContext, ctype: str, refs: list[str]) -> None:
    """Stream a fully hydrated component as soon as one specialist finishes (progressive results)."""
    from app.agents import components

    hydrated, _ = components.hydrate(ctx, [{"type": ctype, "refs": refs}])
    if hydrated:
        comp = hydrated[0]
        comp["artifacts"] = components.related_artifacts(ctx, hydrated)
        await ctx.emit("partial", {"component": comp})


def _offer_summary(ctx: JobContext, ref: str) -> dict[str, Any]:
    a = ctx.artifacts[ref]
    ev = a.get("evidence") or {}
    out = {"ref": ref, "title": a["title"], "provider": a["provider"], "verification": a["verification"],
           "verification_level": ev.get("verification_level"), "availability": ev.get("availability_status"),
           "price": ev.get("total_price"), "currency": ev.get("currency"), "pricing_unit": ev.get("pricing_unit"),
           "price_completeness": ev.get("price_completeness"), "badges": a.get("badges"),
           "pros": a.get("pros"), "cons": a.get("cons")}
    if ev.get("verification_level") == "sandbox":
        out["test_environment"] = ("Provider test environment: price and availability are not real. Never present it as "
                                   "an option for a real trip; it exists only to try a test booking.")
    if a["category"] == "flight":
        out["slices"] = [{"from": s["origin"], "to": s["destination"], "dep": s["departing_at"], "arr": s["arriving_at"],
                          "stops": s["stops"], "minutes": s["duration_minutes"]} for s in a["data"].get("slices", [])]
        if a.get("access"):
            out["airport_access_minutes"] = a["access"]["minutes"]  # time estimate only; transfer fares are not known
    elif a["category"] == "stay":
        out.update({k: a["data"].get(k) for k in ("rating", "stars", "distance_to_center_km", "board", "cheapest_site",
                                                  "sites_compared") if a["data"].get(k) is not None})
        if (a.get("price_breakdown") or {}).get("per_night") is not None:
            out["per_room_per_night"] = a["price_breakdown"]["per_night"]
            out["taxes_included"] = a.get("taxes_included")
    elif a["category"] == "experience":
        out.update({k: a["data"].get(k) for k in ("rating", "review_count", "duration_minutes") if a["data"].get(k) is not None})
    return out


@tool(
    "search_stays",
    "Search accommodation for given dates. Returns hotels with live rates read from booking sites (per room per night, "
    "taxes may be extra), plus real stays from OpenStreetMap (unpriced) and provider search links.",
    obj({
        "place": string(), "checkin": DATE, "checkout": DATE, "adults": integer(minimum=1, maximum=12),
        "rank_by": enum(["best_value", "cheapest", "best_location", "comfort"]),
    }),
    "Searching accommodation", "accommodation_researcher",
)
async def search_stays(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    city = await _city(ctx, args["place"])
    result = await registry.search_stays(
        city=city.name, country_code=city.country_code, lat=city.lat, lon=city.lon,
        checkin=date.fromisoformat(args["checkin"]), checkout=date.fromisoformat(args["checkout"]), adults=args["adults"],
        currency=ctx.currency, lang=ctx.language,
    )
    ranked = scoring.rank(offer_svc.dedupe(result.offers), "stay", args["rank_by"])
    refs = await research._save_offers(ctx, ranked[:15], "stay")
    place_refs = [ctx.put("place", p) for p in result.places[:15]]
    await _emit_partial(ctx, "stay_comparison", refs)
    return {"offers": [_offer_summary(ctx, r) for r in refs[:10]],
            "unpriced_stays": [{"ref": r, "name": ctx.artifacts[r]["name"], "stars": ctx.artifacts[r].get("stars")} for r in place_refs],
            "errors": result.errors, "notes": result.notes}


@tool(
    "search_experiences",
    "Search bookable tours/tickets (Viator when configured) and real sights from OpenStreetMap for a place and dates.",
    obj({"place": string(), "start_date": DATE, "end_date": DATE, "indoor_only": boolean()},
        optional={"start_date", "end_date"}),
    "Searching experiences", "experience_researcher",
)
async def search_experiences(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    city = await _city(ctx, args["place"])
    result = await registry.search_experiences(
        city=city.name, lat=city.lat, lon=city.lon, start=_d(args.get("start_date")), end=_d(args.get("end_date")),
        currency=ctx.currency, indoor_only=args["indoor_only"],
    )
    ranked = scoring.rank(result.offers, "experience", "best_value")
    refs = await research._save_offers(ctx, ranked[:12], "experience")
    place_refs = [ctx.put("place", p) for p in result.places[:15]]
    return {"offers": [_offer_summary(ctx, r) for r in refs], "places": [
        {"ref": r, "name": ctx.artifacts[r]["name"], "type": ctx.artifacts[r].get("subcategory"),
         "indoor": ctx.artifacts[r].get("indoor")} for r in place_refs], "errors": result.errors}


@tool(
    "plan_transport",
    "Find trains, buses and ferries between two places on a date using open timetables, with a door-to-door "
    "estimate for driving. No fares are returned (link to the operator).",
    obj({"from_place": string(), "to_place": string(), "date": DATE, "depart_time": string("HH:MM local, optional")},
        optional={"depart_time"}),
    "Checking trains and ground transport", "transport_researcher",
)
async def plan_transport(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    a, b = await asyncio.gather(_city(ctx, args["from_place"]), _city(ctx, args["to_place"]))
    hh, mm = (args.get("depart_time") or "08:00").split(":")[:2]
    when = datetime.fromisoformat(f"{args['date']}T{int(hh):02d}:{int(mm):02d}:00").replace(tzinfo=UTC)
    result = await registry.search_transport(from_name=a.name, from_lat=a.lat, from_lon=a.lon, to_name=b.name,
                                             to_lat=b.lat, to_lon=b.lon, when=when)
    refs = [ctx.put("transport", {**it, "from": a.name, "to": b.name}) for it in result.itineraries]
    return {"options": [{"ref": r, "source": ctx.artifacts[r]["source"], "minutes": ctx.artifacts[r]["duration_minutes"],
                         "transfers": ctx.artifacts[r].get("transfers"), "departure": ctx.artifacts[r].get("departure"),
                         "modes": [x["mode"] for x in ctx.artifacts[r].get("legs", []) if x["mode"] != "WALK"],
                         "verification": ctx.artifacts[r]["verification"]} for r in refs],
            "notes": result.notes, "errors": result.errors}


# --- Weather / advice / money ----------------------------------------------------------------------------------------------


@tool(
    "get_weather",
    "Weather for a place: a real forecast for the next 16 days, or typical weather from past years for later dates.",
    obj({"place": string(), "start_date": DATE, "end_date": DATE}, optional={"start_date", "end_date"}),
    "Checking the weather", "travel_companion",
)
async def get_weather(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    city = await _city(ctx, args["place"])
    start = _d(args.get("start_date")) or date.today()
    end = _d(args.get("end_date")) or start + timedelta(days=6)
    if (start - date.today()).days <= 14:
        fc = await weather.forecast(city.lat, city.lon, days=16, hourly=False)
        days = [d for d in fc.daily if start <= d.date <= end]
        kind = "forecast"
    else:
        days = await weather.climate_outlook(city.lat, city.lon, start, end)
        kind = "climate"
    ref = ctx.put("weather", {"place": city.name, "lat": city.lat, "lon": city.lon, "forecast_kind": kind,
                              "days": [d.model_dump(mode="json") for d in days], "attribution": weather.ATTRIBUTION})
    return {"ref": ref, "kind": kind, "days": [{"date": d.date.isoformat(), "max": d.temp_max_c, "min": d.temp_min_c,
                                                "rain_prob": d.precipitation_probability, "rain_mm": d.precipitation_mm,
                                                "summary": d.summary, "bad_for_outdoor": weather.is_bad_outdoor_day(d)}
                                               for d in days]}


@tool(
    "travel_advice",
    "Official UK government (FCDO) travel advice for a country: entry requirements, safety, health. Written for "
    "British nationals; always cite it as such.",
    obj({"country": string()}),
    "Reading official travel advice", "travel_companion",
)
async def travel_advice(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    adv = await advice.travel_advice(args["country"])
    ref = ctx.put("advice", adv.model_dump())
    entry = next((p for p in adv.parts if "entry" in p.slug), None)
    return {"ref": ref, "country": adv.country, "updated_at": adv.updated_at, "audience": adv.audience,
            "alerts": adv.alert_status, "entry_requirements_excerpt": entry.text[:1500] if entry else None,
            "url": adv.url}


@tool(
    "convert_currency",
    "Convert an amount with European Central Bank reference rates.",
    obj({"amount": number(), "from_currency": string(), "to_currency": string()}),
    "Converting currency", "budget_optimizer",
)
async def convert_currency(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    value, rate, ref_date = await fx.convert(Decimal(str(args["amount"])), args["from_currency"], args["to_currency"])
    return {"amount": float(value), "rate": float(rate), "rate_date": ref_date, "source": "ECB via Frankfurter"}


# --- Trip state & planning -------------------------------------------------------------------------------------------------


async def _trip_events(ctx: JobContext) -> tuple[Trip, list[dict[str, Any]], list[Stop]]:
    if ctx.trip_id is None:
        raise ProviderError("trip", "unsupported", "No trip is open in this conversation")  # type: ignore[arg-type]
    async with ctx.sessionmaker() as session:
        trip = await session.get(Trip, ctx.trip_id)
        rows = (await session.execute(select(TripEvent).where(TripEvent.trip_id == ctx.trip_id, TripEvent.deleted.is_(False))
                                      .order_by(TripEvent.start_at))).scalars().all()
        stops = (await session.execute(select(Stop).where(Stop.trip_id == ctx.trip_id, Stop.deleted.is_(False))
                                       .order_by(Stop.position))).scalars().all()
        assert trip is not None
        return trip, [row_to_dict(r) for r in rows], list(stops)


@tool(
    "get_trip",
    "Read the open trip: dates, stops, and every itinerary item with its id, time, place, status and price.",
    obj({"day": DATE}, optional={"day"}),
    "Reading your trip", "travel_planner",
)
async def get_trip(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    trip, events, stops = await _trip_events(ctx)
    day = args.get("day")
    if day:
        events = [e for e in events if (e.get("start_at") or "").startswith(day)]
    return {
        "trip": {"title": trip.title, "start": str(trip.start_date), "end": str(trip.end_date), "pace": trip.pace,
                 "budget": float(trip.budget_total) if trip.budget_total else None, "currency": trip.currency},
        "stops": [{"name": s.name, "arrive": str(s.arrive_date), "depart": str(s.depart_date), "lat": s.lat, "lon": s.lon}
                  for s in stops],
        "events": [{"id": e["id"], "kind": e["kind"], "title": e["title"], "start": e["start_at"], "end": e["end_at"],
                    "status": e["status"], "indoor": e["indoor"], "flexibility": e["flexibility"],
                    "place": (e.get("location") or {}).get("name"), "lat": (e.get("location") or {}).get("lat"),
                    "lon": (e.get("location") or {}).get("lon")} for e in events[:80]],
    }


@tool(
    "check_trip",
    "Validate the open trip: overlaps, impossible travel times, opening hours, overloaded days, and outdoor "
    "activities on days with bad forecast weather.",
    obj({}),
    "Checking the itinerary", "itinerary_optimizer",
)
async def check_trip(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    trip, events, stops = await _trip_events(ctx)
    conflicts = itinerary.detect_conflicts(events, pace=trip.pace or "balanced")
    weather_risks = await _weather_risks(events, stops)
    ref = ctx.put("conflicts", {"conflicts": conflicts, "weather_risks": weather_risks})
    return {"ref": ref, "conflicts": conflicts, "weather_risks": weather_risks}


async def _weather_risks(events: list[dict[str, Any]], stops: list[Stop]) -> list[dict[str, Any]]:
    risks = []
    today = date.today()
    forecasts: dict[str, Any] = {}
    for e in events:
        start = e.get("start_at")
        loc = e.get("location") or {}
        if not start or e.get("indoor") is not False or loc.get("lat") is None:
            continue
        day = datetime.fromisoformat(start).date()
        if not (today <= day <= today + timedelta(days=15)):
            continue
        key = f"{round(loc['lat'], 1)},{round(loc['lon'], 1)}"
        if key not in forecasts:
            try:
                forecasts[key] = await weather.forecast(loc["lat"], loc["lon"], days=16, hourly=False)
            except ProviderError:
                continue
        daily = next((d for d in forecasts[key].daily if d.date == day), None)
        if daily and weather.is_bad_outdoor_day(daily):
            risks.append({"event_id": e["id"], "title": e["title"], "date": day.isoformat(), "summary": daily.summary,
                          "rain_prob": daily.precipitation_probability, "rain_mm": daily.precipitation_mm,
                          "lat": loc["lat"], "lon": loc["lon"]})
    return risks


OPERATION = obj({
    "op": enum(["add_event", "update_event", "remove_event", "replace_event"]),
    "event_id": string("Existing event id for update/remove/replace"),
    "place_ref": string("A place:N ref from a tool result to use as the location"),
    "offer_ref": string("An offer:N ref from a tool result to attach (price comes from the offer)"),
    "fields": obj({
        "title": string(), "kind": enum(["activity", "tour", "restaurant", "rest", "note", "transfer", "shopping", "nightlife"]),
        "start_at": string("ISO 8601 with offset"), "end_at": string("ISO 8601 with offset"),
        "notes": string(), "indoor": boolean(), "flexibility": enum(["fixed", "flexible", "optional"]),
    }, optional={"title", "kind", "start_at", "end_at", "notes", "indoor", "flexibility"}),
}, optional={"event_id", "place_ref", "offer_ref"})


@tool(
    "propose_changes",
    "Propose concrete changes to the open trip. They are shown to the user for approval and only applied if accepted. "
    "Use place_ref/offer_ref from tool results so locations and prices are real.",
    obj({"summary": string("One sentence describing the change for the user"), "operations": array(OPERATION)}),
    "Preparing changes", "travel_planner",
)
async def propose_changes(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    if ctx.trip_id is None:
        return {"error": "No trip open"}
    ops = [changes.resolve_operation(op, ctx.artifacts) for op in args["operations"]]
    async with ctx.sessionmaker() as session:
        proposal = await changes.create_proposal(session, user_id=ctx.user_id, trip_id=ctx.trip_id,
                                                 summary=args["summary"], operations=ops, job_id=ctx.job_id)
        await session.commit()
        ref = ctx.put("change", {"change_id": str(proposal.id), "summary": proposal.summary, "operations": ops,
                                 "affects_bookings": proposal.affects_bookings})
    return {"ref": ref, "affects_bookings": proposal.affects_bookings, "status": "awaiting_user_approval"}


@tool(
    "replan_for_weather",
    "For outdoor activities on days with bad forecast weather, find verified indoor alternatives nearby and propose "
    "swaps (user approval required).",
    obj({"day": DATE}, optional={"day"}),
    "Replanning around the weather", "travel_companion",
)
async def replan_for_weather(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    _trip, events, stops = await _trip_events(ctx)
    risks = await _weather_risks(events, stops)
    if args.get("day"):
        risks = [r for r in risks if r["date"] == args["day"]]
    if not risks:
        return {"risks": [], "message": "No outdoor plans at weather risk in the forecast window."}
    ops = []
    suggestions = []
    used: set[str] = set()
    for risk in risks[:4]:
        places = await pois.nearby(risk["lat"], risk["lon"], categories=["indoor"], radius_m=2500, limit=12)
        candidates = [p for p in places if p.source_id not in used and p.subcategory in {"museum", "gallery", "aquarium", "theatre", "planetarium", "arts_centre", "mall"}]
        if not candidates:
            continue
        pick = candidates[0]
        used.add(pick.source_id)
        ref = ctx.put("place", pick.model_dump())
        suggestions.append({"event_id": risk["event_id"], "instead_of": risk["title"], "alternative_ref": ref,
                            "alternative": pick.name, "distance_m": round(pick.distance_m or 0),
                            "alternatives": [ctx.put("place", p.model_dump()) for p in candidates[1:4]]})
        ops.append(changes.resolve_operation({"op": "replace_event", "event_id": risk["event_id"], "place_ref": ref,
                                              "fields": {"indoor": True, "notes": f"Indoor alternative because of forecast: {risk['summary']}"}},
                                             ctx.artifacts))
    if not ops:
        return {"risks": risks, "message": "No indoor alternatives found nearby in OpenStreetMap."}
    async with ctx.sessionmaker() as session:
        proposal = await changes.create_proposal(
            session, user_id=ctx.user_id, trip_id=ctx.trip_id, job_id=ctx.job_id,  # type: ignore[arg-type]
            summary="Swap outdoor plans at weather risk for nearby indoor alternatives", operations=ops,
        )
        await session.commit()
    ref = ctx.put("change", {"change_id": str(proposal.id), "summary": proposal.summary, "operations": ops,
                             "affects_bookings": proposal.affects_bookings, "suggestions": suggestions, "risks": risks})
    return {"ref": ref, "risks": risks, "suggestions": suggestions, "status": "awaiting_user_approval"}


@tool(
    "optimize_day",
    "Reorder the flexible activities of one day of the open trip to reduce travel (fixed items keep their times). "
    "Creates a proposal for approval.",
    obj({"day": DATE, "avoid_walking": boolean()}),
    "Optimising the route", "itinerary_optimizer",
)
async def optimize_day(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    _trip, events, _stops = await _trip_events(ctx)
    day_events = [e for e in events if (e.get("start_at") or "").startswith(args["day"])]
    reordered = itinerary.optimize_order(day_events)
    ops = []
    for before, after in zip(sorted(day_events, key=lambda e: e["id"]), sorted(reordered, key=lambda e: e["id"]), strict=False):
        if before["start_at"] != after["start_at"]:
            ops.append({"op": "update_event", "event_id": after["id"],
                        "fields": {"start_at": after["start_at"], "end_at": after["end_at"]}})
    if not ops:
        return {"message": "This day is already in a good order."}
    async with ctx.sessionmaker() as session:
        proposal = await changes.create_proposal(session, user_id=ctx.user_id, trip_id=ctx.trip_id,  # type: ignore[arg-type]
                                                 summary=f"Reorder {args['day']} to reduce travel", operations=ops,
                                                 job_id=ctx.job_id)
        await session.commit()
    ref = ctx.put("change", {"change_id": str(proposal.id), "summary": proposal.summary, "operations": ops,
                             "affects_bookings": proposal.affects_bookings})
    return {"ref": ref, "changes": len(ops), "status": "awaiting_user_approval"}


TRIP_REQUEST = obj({
    "origin": string("Departure city or IATA code"),
    "destinations": array(string(), "Destinations in visiting order; empty to let TripLune suggest"),
    "start_date": DATE, "end_date": DATE, "nights": integer(), "month": integer(minimum=1, maximum=12),
    "adults": integer(minimum=1, maximum=12), "children_ages": array(integer()),
    "budget_total": number("Total budget for the whole party"), "currency": string(),
    "pace": enum(["relaxed", "balanced", "intense"]),
    "interests": array(enum(["culture", "history", "museums", "art", "food", "nightlife", "nature", "hiking", "beach",
                             "shopping", "romantic", "family", "adventure", "relax", "ski"])),
    "style": enum(["romantic", "family", "friends", "solo", "business", "backpacking", "road_trip", "interrail", "ski",
                   "beach", "city_break", "adventure", "luxury"]),
    "transport": enum(["any", "fly", "train", "drive"]), "direct_only": boolean(), "avoid_walking": boolean(),
    "rank_by": enum(["best_value", "cheapest", "fastest", "comfort", "best_location"]),
    "return_to": string("Return city if different from origin"),
}, optional={"origin", "start_date", "end_date", "nights", "month", "budget_total", "style", "return_to", "currency"})


@tool(
    "research_trip",
    "Autonomously research a whole trip: destinations, transport between every stop, stays per stop, sights and "
    "experiences, weather, budget fit and a day-by-day draft. Use for 'plan me a trip…' requests.",
    obj({"request": TRIP_REQUEST}),
    "Researching the whole trip", "travel_planner",
)
async def research_trip(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    raw = {k: v for k, v in args["request"].items() if v is not None}
    raw.setdefault("currency", ctx.currency)
    req = research.TripRequest(**raw)
    plan = await research.run(ctx, req)
    if not plan.stops:
        # Nothing to plan: tell the user what's missing instead of showing an empty plan.
        return {"error": " ".join(plan.notes) or "I couldn't identify the destination; which city or region should I plan?"}
    ref = ctx.put("plan", plan.model_dump(mode="json"))
    await ctx.emit("partial", {"component": {"type": "trip_plan", "refs": [ref]}})
    return {
        "ref": ref,
        "title": plan.title,
        "stops": [{"name": s.name, "nights": s.nights, "arrive": s.arrive.isoformat(), "weather": s.weather_kind,
                   "stay_choice": _offer_summary(ctx, s.stay_choice) if s.stay_choice else None} for s in plan.stops],
        "legs": [{"from": leg["from"], "to": leg["to"], "choice": _offer_summary(ctx, leg["choice"]) if (leg.get("choice") or "").startswith("offer") else (ctx.artifacts.get(leg.get("choice") or "") or {}).get("duration_minutes")}
                 for leg in plan.legs],
        "budget": plan.budget,
        "conflicts": len(plan.conflicts),
        "days_planned": len(plan.days),
        "notes": plan.notes,
        "provider_errors": plan.errors[:5],
    }


@tool(
    "suggest_destinations",
    "Suggest destinations for open-ended requests ('somewhere warm in March', 'a romantic weekend'). Returns real "
    "places with distance, season fit and a photo; follow with research_trip for the chosen one.",
    obj({"origin": string(), "month": integer(minimum=1, maximum=12), "nights": integer(),
         "interests": array(string()), "style": string()}, optional={"origin", "month", "style"}),
    "Finding destination ideas", "destination_researcher",
)
async def suggest_destinations(ctx: JobContext, args: dict[str, Any]) -> dict[str, Any]:
    req = research.TripRequest(origin=args.get("origin"), month=args.get("month"), nights=args["nights"],
                               interests=args.get("interests") or [], style=args.get("style"))
    start, _ = research.resolve_dates(req)
    origin = await research.resolve_city(req.origin, ctx.language) if req.origin else None
    picks = await research.suggest_destinations(req, origin, start, args["nights"], limit=4, language=ctx.language)
    summaries = await asyncio.gather(*(wiki.summary(p["name"], lang="en") for p in picks), return_exceptions=True)
    refs = []
    for p, s in zip(picks, summaries, strict=True):
        s_ok = s if not isinstance(s, BaseException) else None
        refs.append(ctx.put("destination", {
            **p, "summary": s_ok.extract if s_ok else None, "url": s_ok.url if s_ok else None,
            "image": s_ok.image.model_dump() if s_ok and s_ok.image else None,
        }))
    return {"destinations": [{"ref": r, "name": ctx.artifacts[r]["name"], "distance_km": ctx.artifacts[r].get("distance_km"),
                              "season_fit": ctx.artifacts[r].get("season_fit"), "tags": ctx.artifacts[r].get("tags")}
                             for r in refs]}


def specs(names: list[str] | None = None) -> list[ToolSpec]:
    return [t.spec for n, t in TOOLS.items() if names is None or n in names]


async def execute(ctx: JobContext, name: str, arguments: dict[str, Any], *, timeout: float = 90) -> dict[str, Any]:
    tool_ = TOOLS.get(name)
    if tool_ is None:
        return {"error": f"Unknown tool {name}"}
    if "__invalid_json__" in arguments:
        return {"error": "Arguments were not valid JSON"}
    call_id = uuid.uuid4().hex[:8]
    await ctx.emit("tool_started", {"tool": name, "label": tool_.label, "agent": tool_.agent, "call": call_id})
    try:
        result = await asyncio.wait_for(tool_.handler(ctx, arguments), timeout=timeout)
        await ctx.emit("tool_finished", {"tool": name, "label": tool_.label, "call": call_id, "ok": True})
        return result
    except TimeoutError:
        await ctx.emit("tool_finished", {"tool": name, "label": tool_.label, "call": call_id, "ok": False, "error": "timeout"})
        return {"error": f"{name} timed out; continue with what you have and tell the user it was unavailable."}
    except (ProviderError, changes.ChangeError, ValueError, KeyError) as exc:
        message = exc.message if isinstance(exc, ProviderError) else str(exc)
        await ctx.emit("tool_finished", {"tool": name, "label": tool_.label, "call": call_id, "ok": False, "error": message})
        return {"error": message}
