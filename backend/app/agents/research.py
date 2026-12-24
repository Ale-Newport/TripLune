"""Autonomous trip research pipeline.

Interprets a structured ``TripRequest`` and investigates real options in parallel — places, weather, flights or trains,
stays, experiences — then normalises, ranks, fits the combination to the budget and drafts a conflict-checked day
plan. The LLM (when connected) only turns free text into a ``TripRequest`` and writes the narrative; every fact shown
comes from a provider and carries its provenance.
"""

from __future__ import annotations

import asyncio
import json
import uuid
from datetime import UTC, date, datetime, time, timedelta
from decimal import Decimal
from itertools import product
from pathlib import Path
from typing import Any

from pydantic import BaseModel, Field

from app.agents.context import JobContext
from app.i18n import t
from app.models import Offer
from app.providers import airports, control, pois, registry, weather, wiki
from app.providers.base import OfferData, ProviderError
from app.providers.geo import City, haversine_m, search_cities
from app.services import evidence, itinerary, scoring
from app.services import offers as offer_svc

CATALOGUE = json.loads((Path(__file__).resolve().parent.parent / "data" / "destinations.json").read_text())["destinations"]

INTEREST_TO_POI = {
    "museums": "sights", "culture": "sights", "history": "sights", "art": "sights", "nature": "nature",
    "hiking": "nature", "beach": "nature", "food": "food", "nightlife": "nightlife",
}


class TripRequest(BaseModel):
    origin: str | None = None
    destinations: list[str] = []
    start_date: date | None = None
    end_date: date | None = None
    nights: int | None = None
    month: int | None = None  # 1–12 when only a month is known
    year: int | None = None
    adults: int = 2
    children_ages: list[int] = []
    budget_total: float | None = None
    currency: str = "EUR"
    pace: str = "balanced"
    interests: list[str] = []
    style: str | None = None
    transport: str = "any"  # any | fly | train | drive
    direct_only: bool = False
    avoid_walking: bool = False
    rank_by: str = "best_value"
    return_to: str | None = None
    include_estimates: bool = False  # orientative figures (e.g. transfers), listed apart and never added to totals
    stop_nights: dict[str, int] = {}  # nights the traveller asked for at a stop ("ski two days in Laax")
    raw_text: str | None = None

    @property
    def party(self) -> int:
        return self.adults + len(self.children_ages)


class StopPlan(BaseModel):
    name: str
    country_code: str | None
    lat: float
    lon: float
    timezone: str | None
    population: int | None = None
    arrive: date
    depart: date
    nights: int
    summary: str | None = None
    summary_url: str | None = None
    image: dict[str, Any] | None = None
    weather: list[dict[str, Any]] = []
    weather_kind: str = "forecast"
    stay_refs: list[str] = []
    stay_choice: str | None = None
    place_refs: list[str] = []
    experience_refs: list[str] = []
    airports: list[str] = []


class TripPlan(BaseModel):
    title: str
    request: dict[str, Any]
    origin: dict[str, Any] | None
    stops: list[StopPlan]
    legs: list[dict[str, Any]] = []
    days: dict[str, list[dict[str, Any]]] = {}
    budget: dict[str, Any] = {}
    alternatives: list[dict[str, Any]] = []  # other priced combinations (cheapest, most comfortable, least travel time…)
    conflicts: list[dict[str, Any]] = []
    notes: list[str] = []
    sources: list[str] = []
    errors: list[dict[str, Any]] = []
    generated_at: datetime = Field(default_factory=lambda: datetime.now(UTC))


# --- helpers -------------------------------------------------------------------------------------------------------------


def resolve_dates(req: TripRequest, today: date | None = None) -> tuple[date, date]:
    today = today or date.today()
    nights = req.nights or (max(1, (req.end_date - req.start_date).days) if req.start_date and req.end_date else 3)
    if req.start_date:
        start = req.start_date
    elif req.month:
        year = req.year or (today.year if req.month >= today.month else today.year + 1)
        start = date(year, req.month, 1)
        if start <= today:
            start = today + timedelta(days=14)
        if nights <= 3:  # weekend getaway: first Friday of that month (or after today)
            while start.weekday() != 4:
                start += timedelta(days=1)
    else:
        start = today + timedelta(days=30)
        if nights <= 3:
            while start.weekday() != 4:
                start += timedelta(days=1)
    end = req.end_date or start + timedelta(days=nights)
    if end <= start:
        end = start + timedelta(days=nights)
    return start, end


def rules_fold(text: str) -> str:
    """Case- and accent-insensitive key, matching rules.fold (kept here to avoid a circular import)."""
    import unicodedata

    text = unicodedata.normalize("NFKD", text.lower())
    return "".join(c for c in text if not unicodedata.combining(c)).strip()


def split_nights(total: int, n: int, requested: list[int | None] | None = None) -> list[int]:
    """Spread the trip's nights over n stops. Stops with requested nights get them (capped so every other stop
    keeps at least one night); the rest share what is left, earlier stops first."""
    if n <= 0:
        return []
    requested = list(requested or [None] * n)
    free = [i for i, r in enumerate(requested) if not r]
    out = [0] * n
    available = max(0, total - len(free))
    for i, r in enumerate(requested):
        if r:
            out[i] = max(1, min(r, available))
            available = max(0, available - out[i])
    rest = total - sum(out)
    if free:
        for k, i in enumerate(free):
            out[i] = rest // len(free) + (1 if k < rest % len(free) else 0)
    elif rest:
        out[-1] = max(1, out[-1] + rest)
    return [max(1, x) for x in out]


async def expand_country(country: City, nights: int, language: str = "en") -> list[City]:
    """Turn a country into a sensible route of its catalogue cities, ordered by geography (nearest-neighbour)."""
    entries = [d for d in CATALOGUE if d["country_code"] == country.country_code]
    if not entries:
        return []
    count = max(1, min(len(entries), round(nights / 3.5)))
    found = await asyncio.gather(*(resolve_city(d["name"], language) for d in entries), return_exceptions=True)
    cities = [c for c in found if isinstance(c, City) and c.country_code == country.country_code]
    if not cities:
        return []
    cities.sort(key=lambda c: -(c.population or 0))
    chosen = cities[:count]
    route = [chosen.pop(0)]
    while chosen:
        nxt = min(chosen, key=lambda c: haversine_m(route[-1].lat, route[-1].lon, c.lat, c.lon))
        route.append(nxt)
        chosen.remove(nxt)
    return route


async def resolve_city(name: str, language: str = "en") -> City | None:
    if len(name) == 3 and name.isupper() and (ap := airports.get(name)):
        return City(name=ap.city or ap.name, lat=ap.lat, lon=ap.lon, country_code=ap.country, source_id=f"iata:{ap.iata}")
    langs = [language] + [lang for lang in ("en", "es", "fr", "de", "it") if lang != language]
    best: City | None = None
    for lang in langs:
        try:
            cities = await search_cities(name, language=lang, count=5)
        except ProviderError:
            continue
        if cities and (best is None or (cities[0].population or 0) > (best.population or 0)):
            best = cities[0]
        # A big city in the user's language is unambiguous enough; otherwise check other languages too
        # ("Londres" in English finds a small town in Argentina, in Spanish finds London).
        if best and (best.population or 0) >= 300_000:
            break
    return best


async def suggest_destinations(
    req: TripRequest, origin: City | None, start: date, nights: int, limit: int = 4, language: str = "en"
) -> list[dict[str, Any]]:
    """Editorial shortlist when the user gave no destination and no AI is connected. Ranks by interest/style match
    and season fit, then keeps places at a distance that suits the trip length. Coordinates come from live geocoding."""
    wanted = {t.lower() for t in [*req.interests, *([req.style] if req.style else [])]}
    max_km = 2200 if nights <= 3 else 5500 if nights <= 8 else 20000
    min_km = 150
    scored = []
    for d in CATALOGUE:
        tags = set(d["tags"])
        score = 3 * len(tags & wanted) + (2 if start.month in d["best_months"] else -1)
        if origin and d["country_code"] == origin.country_code:
            score -= 1
        scored.append((score, d))
    scored.sort(key=lambda x: -x[0])
    candidates = [d for _, d in scored[: limit * 4]]
    cities = await asyncio.gather(*(resolve_city(d["name"], language) for d in candidates), return_exceptions=True)
    out = []
    for d, city in zip(candidates, cities, strict=True):
        if not isinstance(city, City):
            continue
        km = haversine_m(origin.lat, origin.lon, city.lat, city.lon) / 1000 if origin else None
        if km is not None and not (min_km <= km <= max_km):
            continue
        out.append({**d, "lat": city.lat, "lon": city.lon, "timezone": city.timezone, "distance_km": round(km) if km else None,
                    "season_fit": start.month in d["best_months"], "matched_tags": sorted(set(d["tags"]) & wanted)})
        if len(out) >= limit:
            break
    return out


async def _save_offers(ctx: JobContext, ranked: list[dict[str, Any]], category: str) -> list[str]:
    refs: list[str] = []
    async with ctx.sessionmaker() as session:
        for item in ranked:
            offer: OfferData = item["offer"]
            row = Offer(
                job_id=ctx.job_id, trip_id=ctx.trip_id, category=category, provider=offer.provider,
                external_id=offer.external_id, title=offer.title, url=offer.url, price_total=offer.price_total,
                currency=offer.currency, price_breakdown=offer.price_breakdown, taxes_included=offer.taxes_included,
                party_size=offer.party_size, checked_at=offer.checked_at, valid_until=offer.valid_until,
                availability=offer.availability, verification=offer.verification, cancellation=offer.cancellation,
                inclusions=offer.inclusions, data=json.loads(json.dumps(offer.data, default=str)),
                images=[i.model_dump() for i in offer.images],
                score={"score": item["score"], "criteria": item["criteria"], "badges": item["badges"],
                       "pros": item["pros"], "cons": item["cons"]},
                evidence=evidence.stored(offer),
            )
            session.add(row)
            await session.flush()
            data = offer.model_dump(mode="json")
            data.update(
                offer_id=str(row.id), score=item["score"], badges=item["badges"], pros=item["pros"],
                cons=item["cons"], criteria=item["criteria"], freshness=offer_svc.freshness(offer),
                provider_label=offer.data.get("label"), evidence=evidence.from_stored(row.evidence).public(),
            )
            if "access" in item:
                data["access"] = item["access"]
            refs.append(ctx.put("offer", data))
        await session.commit()
    return refs


def _place_ref(ctx: JobContext, place: Any) -> str:
    data = place.model_dump() if hasattr(place, "model_dump") else dict(place)
    for ref, art in ctx.artifacts.items():
        if art["kind"] == "place" and art.get("source_id") == data.get("source_id"):
            return ref
    return ctx.put("place", data)


# --- pipeline steps ------------------------------------------------------------------------------------------------------


async def research_stop(ctx: JobContext, stop: StopPlan, req: TripRequest, errors: list[dict[str, Any]]) -> None:
    async def guide() -> None:
        s = await wiki.summary(stop.name, lang=ctx.language if ctx.language in {"en", "es", "fr", "de", "it"} else "en")
        if s is None and ctx.language != "en":
            s = await wiki.summary(stop.name, lang="en")
        if s:
            stop.summary = s.extract
            stop.summary_url = s.url
            stop.image = s.image.model_dump() if s.image else None

    async def forecast() -> None:
        days_ahead = (stop.arrive - date.today()).days
        if days_ahead <= 14:
            fc = await weather.forecast(stop.lat, stop.lon, days=16, hourly=False)
            stop.weather = [d.model_dump(mode="json") for d in fc.daily if stop.arrive <= d.date <= stop.depart]
            stop.weather_kind = "forecast"
        else:
            outlook = await weather.climate_outlook(stop.lat, stop.lon, stop.arrive, stop.depart)
            stop.weather = [d.model_dump(mode="json") for d in outlook]
            stop.weather_kind = "climate"

    async def sights() -> None:
        cats = {"sights"} | {INTEREST_TO_POI[i] for i in req.interests if i in INTEREST_TO_POI}
        pop = stop.population or 0
        radius = 9000 if pop > 3_000_000 else 6000 if pop > 800_000 else 4000
        places = await pois.nearby(stop.lat, stop.lon, categories=sorted(cats), radius_m=radius, limit=40)
        stop.place_refs = [_place_ref(ctx, p) for p in places]

    async def stays() -> None:
        result = await registry.search_stays(
            city=stop.name, country_code=stop.country_code, lat=stop.lat, lon=stop.lon, checkin=stop.arrive,
            checkout=stop.depart, adults=req.adults, currency=req.currency, lang=ctx.language,
        )
        errors.extend(result.errors)
        profile = "best_location" if req.rank_by == "best_location" else ("cheapest" if req.rank_by == "cheapest" else "best_value")
        ranked = scoring.rank(offer_svc.dedupe(result.offers), "stay", profile)
        stop.stay_refs = await _save_offers(ctx, ranked[:12], "stay")
        priced = [r for r in stop.stay_refs if ctx.artifacts[r].get("price_total") is not None]
        stop.stay_choice = priced[0] if priced else None
        for place in result.places[:15]:
            _place_ref(ctx, place)

    async def experiences() -> None:
        result = await registry.search_experiences(
            city=stop.name, lat=stop.lat, lon=stop.lon, start=stop.arrive, end=stop.depart, currency=req.currency
        )
        errors.extend(result.errors)
        ranked = scoring.rank(result.offers, "experience", "best_value")
        stop.experience_refs = await _save_offers(ctx, ranked[:10], "experience")

    stop.airports = [a.iata for a in airports.nearest(stop.lat, stop.lon, limit=3)]
    tasks = {"guide": guide(), "weather": forecast(), "sights": sights(), "stays": stays(), "experiences": experiences()}
    outcomes = await asyncio.gather(*tasks.values(), return_exceptions=True)
    for name, outcome in zip(tasks, outcomes, strict=True):
        if isinstance(outcome, ProviderError):
            errors.append({**outcome.as_dict(), "step": f"{stop.name}:{name}"})
        elif isinstance(outcome, BaseException):
            errors.append({"provider": name, "kind": "internal", "message": repr(outcome)[:200], "step": stop.name})
    await ctx.emit("progress", {"step": "stop_ready", "label": f"Researched {stop.name}", "stop": stop.name})


async def research_leg(
    ctx: JobContext,
    req: TripRequest,
    origin: dict[str, Any],
    dest: dict[str, Any],
    when: date,
    return_date: date | None,
    errors: list[dict[str, Any]],
) -> dict[str, Any]:
    """Find how to get from origin to dest: flights when far, trains/buses (open timetables) when reasonable."""
    km = haversine_m(origin["lat"], origin["lon"], dest["lat"], dest["lon"]) / 1000
    leg: dict[str, Any] = {"from": origin["name"], "to": dest["name"], "date": when.isoformat(), "km": round(km),
                           "flight_refs": [], "ground_refs": [], "choice": None}
    want_fly = (req.transport in {"any", "fly"} and km > 350) or km > 1500  # no train London→Tokyo
    want_ground = req.transport in {"any", "train", "drive"} and km < 1500
    tasks: dict[str, Any] = {}
    if want_fly:
        pairs = airport_pairs(origin, dest)
        if pairs:
            leg["airports"] = list(pairs[0])
            leg["airport_pairs"] = [list(p) for p in pairs]
            tasks["flights"] = _search_pairs(pairs, when=when, return_date=return_date, req=req, lang=ctx.language)
    if want_ground:
        tasks["ground"] = registry.search_transport(
            from_name=origin["name"], from_lat=origin["lat"], from_lon=origin["lon"], to_name=dest["name"],
            to_lat=dest["lat"], to_lon=dest["lon"], when=datetime.combine(when, time(8, 0), tzinfo=UTC),
        )
    outcomes = await asyncio.gather(*tasks.values(), return_exceptions=True)
    for name, outcome in zip(tasks, outcomes, strict=True):
        if isinstance(outcome, BaseException):
            errors.append({"provider": name, "kind": "internal", "message": repr(outcome)[:200]})
            continue
        errors.extend(outcome.errors)
        if name == "flights":
            offers = offer_svc.dedupe(outcome.offers)
            access = {o.external_id or "": offer_svc.flight_access(o, dest["lat"], dest["lon"]) for o in offers}
            ranked = scoring.rank(offers, "flight", req.rank_by if req.rank_by in scoring.PROFILES["flight"] else "best_value",
                                  access_minutes={k: v["minutes"] for k, v in access.items() if v})
            for item in ranked:
                if acc := access.get(item["offer"].external_id or ""):
                    item["access"] = acc
            leg["flight_refs"] = await _save_offers(ctx, ranked[:12], "flight")
            leg["notes"] = outcome.notes
        else:
            for it in outcome.itineraries[:6]:
                leg["ground_refs"].append(ctx.put("transport", {**it, "from": origin["name"], "to": dest["name"]}))
            leg.setdefault("notes", []).extend(outcome.notes)
    priced_flights = [r for r in leg["flight_refs"] if ctx.artifacts[r].get("price_total") is not None]
    real_ground = [r for r in leg["ground_refs"] if ctx.artifacts[r].get("source") == "transitous"]
    if priced_flights and (not real_ground or km > 900):
        leg["choice"] = priced_flights[0]
    elif real_ground:
        leg["choice"] = min(real_ground, key=lambda r: ctx.artifacts[r]["duration_minutes"])
    elif priced_flights:
        leg["choice"] = priced_flights[0]
    elif leg["ground_refs"]:
        leg["choice"] = leg["ground_refs"][-1]
    await ctx.emit("progress", {"step": "leg_ready", "label": f"Transport {origin['name']} → {dest['name']}"})
    return leg


def short_haul_ideas(lat: float, lon: float, month: int | None = None, limit: int = 6,
                     max_km: float = 2600) -> list[dict[str, Any]]:
    """Catalogue destinations reachable on a short flight from a point (no network): for "anywhere cheap" searches.

    Uses the bundled airport database (matched on city *and* country) for distances and the catalogue's best months;
    nearest-first so the query budget goes to realistic weekend trips.
    """
    ideas = []
    for d in CATALOGUE:
        if month and d.get("best_months") and month not in d["best_months"]:
            continue
        ap = next((a for a in airports.search(d["name"], limit=6) if a.large and a.country == d["country_code"]), None)
        if ap is None:
            continue
        km = haversine_m(lat, lon, ap.lat, ap.lon) / 1000
        if 300 < km <= max_km:
            ideas.append({"name": d["name"], "iata": airports.metro_of(ap.iata), "km": round(km)})
    ideas.sort(key=lambda i: i["km"])
    seen: set[str] = set()
    out = []
    for i in ideas:
        if i["iata"] not in seen:
            seen.add(i["iata"])
            out.append(i)
    return out[:limit]


def _metro(iata: str) -> str:
    return airports.metro_of(iata)


def airport_pairs(origin: dict[str, Any], dest: dict[str, Any], max_searches: int = 3) -> list[tuple[str, str]]:
    """Origin × destination airports to search, nearest first, within the job's flight-query budget.

    Rome → [FCO+CIA as ROM]; Laax → [ZRH, …]; a resort between two airports gets both. Each pair costs one request
    per flight provider, so the number of pairs is capped by ``max_searches`` and by what is left of the job budget.
    """
    o = [(origin["iata"], None)] if origin.get("iata") else airports.candidates(origin["lat"], origin["lon"])
    d = airports.candidates(dest["lat"], dest["lon"])
    left = control.remaining_job_budget("ignav")
    cap = max(1, min(max_searches, left if left is not None else max_searches)) if ignav_configured() else 1
    pairs: list[tuple[str, str]] = []
    for i in range(max(len(o), len(d))):  # (o1,d1), (o1,d2), (o2,d1), (o2,d2)…
        for oc, _ in o[: i + 1]:
            for dc, _ in d[: i + 1]:
                if oc != dc and (oc, dc) not in pairs:
                    pairs.append((oc, dc))
    return pairs[:cap]


def ignav_configured() -> bool:
    from app.providers import ignav

    return ignav.configured()


async def _search_pairs(pairs: list[tuple[str, str]], *, when: date, return_date: date | None, req: TripRequest,
                        lang: str) -> registry.CategoryResult:
    """Search every airport pair and merge the results (links only for the first pair, to avoid duplicates)."""
    results = await asyncio.gather(*(
        registry.search_flights(origin=o, destination=d, depart=when, return_date=return_date, adults=req.adults,
                                children_ages=req.children_ages, max_connections=0 if req.direct_only else None,
                                currency=req.currency, lang=lang)
        for o, d in pairs), return_exceptions=True)
    merged = registry.CategoryResult("flight")
    for i, r in enumerate(results):
        if isinstance(r, BaseException):
            merged.errors.append({"provider": "flights", "kind": "internal", "message": repr(r)[:200]})
            continue
        merged.offers.extend(o for o in r.offers if i == 0 or not o.data.get("link_only"))
        merged.errors.extend(r.errors)
        merged.sources.extend(s for s in r.sources if s not in merged.sources)
        if i == 0:
            merged.notes.extend(r.notes)
    return merged


def airport_matrix(ctx: JobContext, leg: dict[str, Any]) -> list[dict[str, Any]]:
    """Cheapest priced fare and access time per arrival airport for a leg — the comparison a travel agent would make."""
    rows: dict[str, dict[str, Any]] = {}
    for ref in leg.get("flight_refs", []):
        art = ctx.artifacts[ref]
        ev = _evidence(art)
        slices = art.get("data", {}).get("slices") or []
        if not slices or not ev.is_priced():
            continue
        key = f"{slices[0]['origin']}→{slices[0]['destination']}"
        acc = (art.get("access") or {}).get("transfers") or [{}]
        row = rows.get(key)
        if row is None or float(ev.total_price or 0) < row["cheapest"]:
            rows[key] = {"route": key, "from": slices[0]["origin"], "to": slices[0]["destination"],
                         "cheapest": float(ev.total_price or 0), "currency": ev.currency, "ref": ref,
                         "access_minutes": acc[0].get("minutes"), "access_km": acc[0].get("km"),
                         "verification_level": ev.effective_level().value}
    return sorted(rows.values(), key=lambda r: r["cheapest"])


async def attach_transfers(ctx: JobContext, plan: TripPlan, req: TripRequest) -> None:
    """For each chosen flight, look up real public transport from the arrival airport to the stop (timetables only).

    The fare stays unknown unless a provider returns it; the budget lists the transfer as unpriced with its duration.
    """
    async def one(leg: dict[str, Any], stop: StopPlan) -> None:
        art = ctx.artifacts.get(leg.get("choice") or "")
        if not art or art.get("kind") != "offer" or art.get("category") != "flight":
            return
        slices = art.get("data", {}).get("slices") or []
        if not slices:
            return
        ap = airports.get(slices[0]["destination"])
        arrive = _parse_dt(slices[0].get("arriving_at_offset") or slices[0].get("arriving_at"))
        if ap is None or arrive is None:
            return
        if haversine_m(ap.lat, ap.lon, stop.lat, stop.lon) < 3000:
            return
        try:
            res = await registry.search_transport(from_name=ap.name, from_lat=ap.lat, from_lon=ap.lon, to_name=stop.name,
                                                  to_lat=stop.lat, to_lon=stop.lon, when=arrive + timedelta(minutes=40))
        except ProviderError:
            return
        real = [it for it in res.itineraries if it.get("source") == "transitous"]
        if real:
            best = min(real, key=lambda it: it.get("duration_minutes") or 10**6)
            leg["transfer_ref"] = ctx.put("transport", {**best, "from": ap.name, "to": stop.name, "role": "airport_transfer",
                                                        "airport": ap.iata})

    stops = {s.name: s for s in plan.stops}
    await asyncio.gather(*(one(leg, stops[leg["to"]]) for leg in plan.legs if leg.get("to") in stops),
                         return_exceptions=True)


def _parse_dt(value: str | None) -> datetime | None:
    if not value:
        return None
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=UTC)


def _evidence(art: dict[str, Any]) -> evidence.Evidence:
    if art.get("evidence"):
        stored = dict(art["evidence"])
        stored["verification_level"] = stored.get("stored_level") or stored["verification_level"]
        return evidence.Evidence.model_validate(stored)
    return evidence.build(OfferData.model_validate({k: art[k] for k in OfferData.model_fields if k in art}))


def _priced(ctx: JobContext, refs: list[str]) -> list[str]:
    return [r for r in refs if ctx.artifacts[r].get("kind") == "offer" and _evidence(ctx.artifacts[r]).is_priced()]


def optimise_budget(ctx: JobContext, plan: TripPlan, budget: float | None, currency: str,
                    include_estimates: bool = False) -> dict[str, Any]:
    """Choose the combination of transport and stays with the best total score that fits the budget, and report the
    money honestly (docs/PRICE_VERIFICATION.md):

    - only offers whose evidence carries a price (checked, reported or observed, not expired) take part;
    - ``verified_subtotal`` holds prices checked with a provider for these exact dates and travellers;
      ``reported_subtotal`` prices a comparison source or a web page showed but nobody re-checked;
    - items whose taxes or fees may be extra are listed in ``taxes_pending``; mandatory items with no price
      (a leg, a stay, an airport transfer) in ``unpriced``;
    - ``within_budget`` is True only when every mandatory item has a verified, complete price within the budget;
      False when verified prices alone already exceed it; otherwise None (``status`` says why);
    - estimates are never added; with ``include_estimates`` they are listed apart in ``planning_estimates``.
    """
    slots: list[tuple[str, list[str]]] = []
    for i, leg in enumerate(plan.legs):
        if priced := _priced(ctx, leg.get("flight_refs", []))[:5]:
            slots.append((f"leg:{i}", priced))
    for i, stop in enumerate(plan.stops):
        if priced := _priced(ctx, stop.stay_refs)[:5]:
            slots.append((f"stay:{i}", priced))

    def amount(ref: str) -> float:
        return float(_evidence(ctx.artifacts[ref]).total_price or 0)

    best = None
    combos = product(*[refs for _, refs in slots]) if slots else iter([()])
    for count, combo in enumerate(combos):
        if count > 5000:
            break
        total = sum(amount(r) for r in combo)
        score = sum(ctx.artifacts[r].get("score") or 0 for r in combo)
        fits = budget is None or total <= budget
        key = (fits, score if fits else -total)
        if best is None or key > best[0]:
            best = (key, combo, total)
    items = []
    if best:
        for (slot, _), ref in zip(slots, best[1], strict=True):
            art = ctx.artifacts[ref]
            ev = _evidence(art)
            if slot.startswith("leg:"):
                plan.legs[int(slot[4:])]["choice"] = ref
            else:
                plan.stops[int(slot[5:])].stay_choice = ref
            items.append({"slot": slot, "ref": ref, "title": art["title"], "amount": amount(ref),
                          "currency": ev.currency, "verification": art["verification"],
                          "verification_level": ev.effective_level().value, "verified": ev.is_verified(),
                          "price_completeness": ev.price_completeness.value,
                          "availability": ev.availability_status.value, "pricing_unit": ev.pricing_unit.value})
    unpriced: list[dict[str, Any]] = []
    estimates: list[dict[str, Any]] = []
    for i, leg in enumerate(plan.legs):
        choice = ctx.artifacts.get(leg.get("choice") or "")
        if not any(it["slot"] == f"leg:{i}" for it in items):
            what = (f"Transport {leg['from']} → {leg['to']}" if not choice or choice.get("kind") != "transport"
                    else f"{_mode_label(choice)} {leg['from']} → {leg['to']} (timetable found; fare not available)")
            unpriced.append({"slot": f"leg:{i}", "label": what, "kind": "transport"})
        elif choice and choice.get("access"):
            transfer = ctx.artifacts.get(leg.get("transfer_ref") or "")
            for n, acc in enumerate(choice["access"]["transfers"]):
                if n == 0 and transfer:
                    label = (f"{_mode_label(transfer)} {acc['airport']} → {leg['to']}, {transfer['duration_minutes']} min "
                             "(timetable from Transitous; fare not available)")
                else:
                    label = f"Airport transfer {acc['airport']} ↔ {leg['to']} (≈{acc['minutes']} min, fare not checked)"
                unpriced.append({"slot": f"transfer:{i}:{n}", "kind": "transfer", "label": label,
                                 "ref": leg.get("transfer_ref") if n == 0 else None})
            if include_estimates and (est := offer_svc.planning_transfer_estimate(choice["access"], plan.request.get("adults", 1)
                                                                                + len(plan.request.get("children_ages") or []))):
                estimates.append({"label": f"Airport transfers for {leg['to']}", **est})
    for i, stop in enumerate(plan.stops):
        if not any(it["slot"] == f"stay:{i}" for it in items):
            unpriced.append({"slot": f"stay:{i}", "label": f"Accommodation in {stop.name}", "kind": "stay"})
    currencies = {it["currency"] for it in items if it["currency"]}
    cur = currencies.pop() if len(currencies) == 1 else (currency if not currencies else "mixed")
    verified = round(sum(it["amount"] for it in items if it["verified"]), 2)
    reported = round(sum(it["amount"] for it in items if not it["verified"]), 2)
    subtotal = round(verified + reported, 2) if items else None
    taxes_pending = [it["title"] for it in items if it["price_completeness"] != "complete"]
    unverified = [it["title"] for it in items if not it["verified"]]
    complete = not unpriced and not taxes_pending and not unverified and bool(items)
    if budget is None:
        status = "no_budget"
    elif cur == "mixed":
        status = "undetermined"
    elif verified > budget:
        status = "over"
    elif subtotal is not None and subtotal > budget:
        status = "likely_over"
    elif complete:
        status = "within"
    elif items:
        status = "within_so_far"
    else:
        status = "undetermined"
    return {
        "items": items,
        "verified_subtotal": verified if items else None,
        "reported_subtotal": reported if items else None,
        "subtotal": subtotal,
        "total_known": subtotal,  # kept for older app builds: the same figure as ``subtotal``
        "booked": 0.0,
        "spent": 0.0,
        "currency": cur,
        "taxes_pending": taxes_pending,
        "unverified": unverified,
        "unpriced": unpriced,
        "unknown": [u["label"] for u in unpriced],
        "complete": complete,
        "budget": budget,
        "status": status,
        "within_budget": True if status == "within" else False if status == "over" else None,
        "gap": None if budget is None or subtotal is None or cur == "mixed" else round(budget - subtotal, 2),
        "planning_estimates": estimates,
        "note": "Only prices checked with a provider or seen on a seller's page are added; nothing is estimated.",
    }


ALTERNATIVE_PROFILES = {
    "best_value": "Best value",
    "cheapest": "Cheapest",
    "comfort": "Most comfortable",
    "fastest": "Least travel time",
}


def _comfort(art: dict[str, Any]) -> float:
    c = art.get("criteria") or {}
    keys = ("stops", "schedule", "duration", "baggage") if art.get("category") == "flight" else ("rating", "stars", "location")
    vals = [c[k] for k in keys if isinstance(c.get(k), int | float)]
    return sum(vals) / len(vals) if vals else 0.5


def _travel_minutes(art: dict[str, Any]) -> float:
    if art.get("category") == "flight":
        flying = sum(sl.get("duration_minutes") or 0 for sl in (art.get("data") or {}).get("slices", []))
        return flying + float((art.get("access") or {}).get("minutes") or 0)
    km = (art.get("data") or {}).get("distance_to_center_km")
    return float(km) * 12 if isinstance(km, int | float) else 30.0  # a central stay saves local travel time


def plan_alternatives(ctx: JobContext, plan: TripPlan, budget: float | None, currency: str) -> list[dict[str, Any]]:
    """Distinct priced combinations, one per profile, each with its own money summary (no estimates).

    The main plan keeps the best-value choice; alternatives can be accepted instead (``accept?alternative=cheapest``).
    Identical combinations are merged ("Cheapest · Best value").
    """
    slots: list[tuple[str, list[str]]] = []
    for i, leg in enumerate(plan.legs):
        if priced := _priced(ctx, leg.get("flight_refs", []))[:5]:
            slots.append((f"leg:{i}", priced))
    for i, stop in enumerate(plan.stops):
        if priced := _priced(ctx, stop.stay_refs)[:5]:
            slots.append((f"stay:{i}", priced))
    if not slots:
        return []

    def amount(ref: str) -> float:
        return float(_evidence(ctx.artifacts[ref]).total_price or 0)

    keys = {
        "best_value": lambda combo: sum(ctx.artifacts[r].get("score") or 0 for r in combo),
        "cheapest": lambda combo: -sum(amount(r) for r in combo),
        "comfort": lambda combo: sum(_comfort(ctx.artifacts[r]) for r in combo),
        "fastest": lambda combo: -sum(_travel_minutes(ctx.artifacts[r]) for r in combo),
    }
    best: dict[str, tuple[tuple[bool, float], tuple[str, ...]]] = {}
    for count, combo in enumerate(product(*[refs for _, refs in slots])):
        if count > 5000:
            break
        fits = budget is None or sum(amount(r) for r in combo) <= budget
        for name, key in keys.items():
            k = (fits, key(combo))
            if name not in best or k > best[name][0]:
                best[name] = (k, combo)
    merged: dict[tuple[str, ...], dict[str, Any]] = {}
    for name in ALTERNATIVE_PROFILES:
        combo = best[name][1]
        if combo in merged:
            merged[combo]["profiles"].append(name)
            continue
        evs = [_evidence(ctx.artifacts[r]) for r in combo]
        subtotal = round(sum(amount(r) for r in combo), 2)
        verified = round(sum(float(e.total_price or 0) for e in evs if e.is_verified()), 2)
        merged[combo] = {
            "id": name, "profiles": [name], "choices": {slot: ref for (slot, _), ref in zip(slots, combo, strict=True)},
            "titles": {slot: ctx.artifacts[ref]["title"] for (slot, _), ref in zip(slots, combo, strict=True)},
            "subtotal": subtotal, "verified_subtotal": verified, "currency": evs[0].currency if evs else currency,
            "fits_budget": None if budget is None else (subtotal <= budget if all(e.is_verified() for e in evs) else None),
            "over_budget": budget is not None and verified > budget,
            "taxes_pending": [ctx.artifacts[r]["title"] for r, e in zip(combo, evs, strict=True)
                              if e.price_completeness.value != "complete"],
            "travel_minutes": round(sum(_travel_minutes(ctx.artifacts[r]) for r in combo if ctx.artifacts[r].get("category") == "flight")),
        }
    out = list(merged.values())
    for alt in out:
        alt["label"] = " · ".join(ALTERNATIVE_PROFILES[p] for p in alt["profiles"])
    return out


def apply_alternative(plan: TripPlan, alternative_id: str) -> TripPlan:
    """A copy of the plan using one alternative's choices (used when the user accepts that proposal)."""
    alt = next((a for a in plan.alternatives if a["id"] == alternative_id or alternative_id in a.get("profiles", [])), None)
    if alt is None:
        raise ValueError(f"Unknown alternative {alternative_id}")
    copy = plan.model_copy(deep=True)
    for slot, ref in alt["choices"].items():
        kind, idx = slot.split(":")
        if kind == "leg":
            copy.legs[int(idx)]["choice"] = ref
        else:
            copy.stops[int(idx)].stay_choice = ref
    return copy


def _mode_label(itinerary: dict[str, Any]) -> str:
    modes = [leg.get("mode", "") for leg in itinerary.get("legs", [])]
    if any("RAIL" in m or "TRAIN" in m for m in modes):
        return "Train"
    if any("BUS" in m or "COACH" in m for m in modes):
        return "Bus"
    if any("FERRY" in m for m in modes):
        return "Ferry"
    return "Journey"


def draft_days(ctx: JobContext, plan: TripPlan, req: TripRequest) -> None:
    for stop in plan.stops:
        acts = []
        for i, ref in enumerate(stop.place_refs):
            p = ctx.artifacts[ref]
            if p.get("category") in {"amenity"} and p.get("subcategory") in {"restaurant", "cafe", "bar", "pub"}:
                continue
            priority = 1 if (p.get("wikidata") or p.get("wikipedia")) and i < 8 else 2
            acts.append(itinerary.Activity(
                ref=ref, title=p["name"], lat=p["lat"], lon=p["lon"], subcategory=p.get("subcategory"),
                indoor=p.get("indoor"), opening_hours=p.get("opening_hours"), priority=priority,
                data={"source_url": p.get("source_url"), "website": p.get("website")},
            ))
        first_full = stop.arrive + timedelta(days=1) if stop.nights >= 2 else stop.arrive
        days = [first_full + timedelta(days=i) for i in range((stop.depart - first_full).days)] or [stop.arrive]
        wet = {date.fromisoformat(w["date"]) for w in stop.weather
               if weather.is_bad_outdoor_day(weather.DailyWeather(**w))}
        choice = ctx.artifacts.get(stop.stay_choice or "") or {}
        base = (choice["data"]["lat"], choice["data"]["lon"]) if choice.get("data", {}).get("lat") else (stop.lat, stop.lon)
        days_plan = itinerary.plan_days(
            acts, days, tz=stop.timezone or "UTC", pace=req.pace, base=base, wet_days=wet,
            avoid_walking=req.avoid_walking,
        )
        for day, events in days_plan.items():
            for e in events:
                e["stop"] = stop.name
            plan.days.setdefault(day, []).extend(events)


async def run(ctx: JobContext, req: TripRequest) -> TripPlan:
    errors: list[dict[str, Any]] = []
    start, end = resolve_dates(req)
    nights_total = (end - start).days
    await ctx.emit("progress", {"step": "dates", "label": f"Dates {start.isoformat()} → {end.isoformat()}",
                                "progress": 0.05})

    origin_city = await resolve_city(req.origin, ctx.language) if req.origin else None
    origin = None
    if origin_city:
        origin = {"name": origin_city.name, "lat": origin_city.lat, "lon": origin_city.lon,
                  "country_code": origin_city.country_code}
        if req.origin and len(req.origin) == 3 and req.origin.isupper():
            origin["iata"] = req.origin

    names = list(req.destinations)
    notes: list[str] = []
    if not names:
        picks = await suggest_destinations(req, origin_city, start, nights_total, language=ctx.language)
        names = [picks[0]["name"]] if picks else []
        notes.append(t(ctx.language, "no_destination"))
    cities = await asyncio.gather(*(resolve_city(n, ctx.language) for n in names))
    expanded: list[tuple[str, City | None]] = []
    for n, c in zip(names, cities, strict=True):
        if c is not None and (c.feature_code or "").startswith("PCL"):
            picks = await expand_country(c, nights_total if len(names) == 1 else max(3, nights_total // len(names)), ctx.language)
            if picks:
                notes.append(t(ctx.language, "country_route", country=c.name, route=" → ".join(p.name for p in picks)))
                expanded += [(p.name, p) for p in picks]
                continue
            notes.append(t(ctx.language, "country_ask_cities", country=c.name))
            continue
        expanded.append((n, c))
    names = [n for n, _ in expanded]
    cities = [c for _, c in expanded]
    resolved = [(n, c) for n, c in zip(names, cities, strict=True) if c]
    for n, c in zip(names, cities, strict=True):
        if c is None:
            notes.append(t(ctx.language, "place_not_found", name=n))
    if not resolved:
        return TripPlan(title="Trip", request=req.model_dump(mode="json"), origin=origin, stops=[], notes=notes,
                        errors=errors)

    asked = {rules_fold(k): v for k, v in req.stop_nights.items()}
    per_stop = split_nights(nights_total, len(resolved), [asked.get(rules_fold(n)) for n, _ in resolved])
    stops: list[StopPlan] = []
    cursor = start
    for (_, city), n in zip(resolved, per_stop, strict=True):
        stops.append(StopPlan(name=city.name, country_code=city.country_code, lat=city.lat, lon=city.lon,
                              timezone=city.timezone, population=city.population, arrive=cursor, depart=cursor + timedelta(days=n), nights=n))
        cursor += timedelta(days=n)
    if stops:
        stops[-1].depart = end
    await ctx.emit("progress", {"step": "places", "label": "Destinations: " + ", ".join(s.name for s in stops),
                                "progress": 0.15})

    title = " · ".join(s.name for s in stops)
    plan = TripPlan(title=title, request=req.model_dump(mode="json"), origin=origin, stops=stops, notes=notes)

    stop_points = [{"name": s.name, "lat": s.lat, "lon": s.lon} for s in stops]
    leg_tasks = []
    if origin:
        round_trip = len(stops) == 1 and not req.return_to
        leg_tasks.append(research_leg(ctx, req, origin, stop_points[0], start, end if round_trip else None, errors))
    for a, b, s in zip(stop_points, stop_points[1:], stops[1:], strict=False):
        leg_tasks.append(research_leg(ctx, req, a, b, s.arrive, None, errors))
    if origin and len(stops) > 1:
        back = origin
        if req.return_to and (rc := await resolve_city(req.return_to, ctx.language)):
            back = {"name": rc.name, "lat": rc.lat, "lon": rc.lon}
        leg_tasks.append(research_leg(ctx, req, stop_points[-1], back, end, None, errors))

    results = await asyncio.gather(
        *(research_stop(ctx, s, req, errors) for s in stops), *leg_tasks, return_exceptions=True
    )
    for r in results:
        if isinstance(r, dict):
            plan.legs.append(r)
        elif isinstance(r, BaseException):
            errors.append({"provider": "pipeline", "kind": "internal", "message": repr(r)[:200]})
    await ctx.emit("progress", {"step": "compare", "label": "Comparing options", "progress": 0.8})

    plan.budget = optimise_budget(ctx, plan, req.budget_total, req.currency, req.include_estimates)
    await ctx.emit("progress", {"step": "transfers", "label": "Checking airport transfers", "progress": 0.85})
    await attach_transfers(ctx, plan, req)
    for leg in plan.legs:
        leg["airport_matrix"] = airport_matrix(ctx, leg)
    plan.budget = optimise_budget(ctx, plan, req.budget_total, req.currency, req.include_estimates)
    plan.budget["note"] = t(ctx.language, "budget_note")
    plan.alternatives = plan_alternatives(ctx, plan, req.budget_total, req.currency)
    draft_days(ctx, plan, req)
    all_events = [dict(e, id=f"draft-{d}-{i}", status="proposal") for d, evs in plan.days.items() for i, e in enumerate(evs)]
    plan.conflicts = itinerary.detect_conflicts(all_events, pace=req.pace)
    plan.errors = errors
    plan.sources = sorted({a.get("provider") or a.get("source") or "" for a in ctx.artifacts.values()} - {""})
    if plan.budget.get("status") in {"over", "likely_over"}:
        plan.notes.append(t(ctx.language, "over_budget", gap=abs(plan.budget["gap"]), currency=plan.budget["currency"]))
    elif plan.budget.get("status") == "within_so_far":
        plan.notes.append(t(ctx.language, "budget_pending", count=len(plan.budget["unpriced"]) + len(plan.budget["taxes_pending"])))
    await ctx.emit("progress", {"step": "done", "label": "Plan ready", "progress": 0.95})
    return plan


def plan_to_trip_payload(plan: TripPlan, artifacts: dict[str, dict[str, Any]]) -> dict[str, Any]:
    """Convert a researched plan into trip/stop/event creation payloads (used when the user accepts it)."""
    req = plan.request
    start = min((s.arrive for s in plan.stops), default=None)
    end = max((s.depart for s in plan.stops), default=None)
    stop_ids = {s.name: str(uuid.uuid4()) for s in plan.stops}
    events: list[dict[str, Any]] = []
    for leg in plan.legs:
        ref = leg.get("choice")
        art = artifacts.get(ref or "")
        if not art:
            continue
        if art["kind"] == "offer" and art["category"] == "flight":
            for sl in art["data"].get("slices", []):
                events.append({
                    "kind": "flight", "title": f"Flight {sl['origin']} → {sl['destination']}",
                    "start_at": sl.get("departing_at_offset"), "end_at": sl.get("arriving_at_offset"),
                    "location": {"name": sl.get("origin_name") or sl["origin"], "iata": sl["origin"]},
                    "end_location": {"name": sl.get("destination_name") or sl["destination"], "iata": sl["destination"]},
                    "status": "selected", "offer_id": art["offer_id"], "flexibility": "fixed",
                    "price_amount": art.get("price_total"), "price_currency": art.get("currency"),
                    "notes": f"{art['title']} · price checked {art['checked_at'][:16]}Z ({art['verification']})",
                })
                art = {**art, "price_total": None}  # count the price once for round trips
        elif art["kind"] == "transport":
            dep = art.get("departure") or f"{leg['date']}T09:00:00+00:00"
            events.append({
                "kind": "train" if any("RAIL" in (x.get("mode") or "") for x in art.get("legs", [])) else "transfer",
                "title": f"{leg['from']} → {leg['to']}", "start_at": dep,
                "end_at": art.get("arrival") or (datetime.fromisoformat(dep) + timedelta(minutes=art["duration_minutes"])).isoformat(),
                "status": "proposal", "flexibility": "flexible",
                "notes": ("Timetable from open data; fares not included. " + (art.get("note") or "")).strip(),
                "links": [{"title": "Fares & tickets", "url": art["booking_url"]}] if art.get("booking_url") else [],
            })
    for s in plan.stops:
        choice = artifacts.get(s.stay_choice or "")
        if choice:
            d = choice.get("data", {})
            events.append({
                "kind": "stay", "title": choice["title"], "stop_id": stop_ids[s.name],
                "start_at": datetime.combine(s.arrive, time(15, 0)).replace(tzinfo=UTC).isoformat(),
                "end_at": datetime.combine(s.depart, time(11, 0)).replace(tzinfo=UTC).isoformat(),
                "timezone": s.timezone, "status": "selected", "offer_id": choice["offer_id"], "flexibility": "fixed",
                "location": {"name": choice["title"], "lat": d.get("lat"), "lon": d.get("lon"), "address": d.get("address")}
                if d.get("lat") else None,
                "price_amount": choice.get("price_total"), "price_currency": choice.get("currency"),
            })
    for _day, evs in plan.days.items():
        for e in evs:
            ev = {k: e[k] for k in ("kind", "title", "start_at", "end_at", "duration_minutes", "location", "indoor",
                                    "priority", "flexibility", "notes") if k in e and e[k] is not None}
            ev["stop_id"] = stop_ids.get(e.get("stop", ""))
            ev["status"] = "proposal"
            ev["timezone"] = next((s.timezone for s in plan.stops if s.name == e.get("stop")), None)
            if e.get("travel_from_previous"):
                ev["transport_to_next"] = None
            events.append(ev)
    first_image = next((s.image for s in plan.stops if s.image), None)
    return {
        "trip": {
            "title": plan.title, "start_date": start.isoformat() if start else None,
            "end_date": end.isoformat() if end else None, "pace": req.get("pace"),
            "budget_total": req.get("budget_total"), "currency": req.get("currency") or "EUR",
            "origin": plan.origin, "cover": first_image, "kind": req.get("style"),
        },
        "stops": [
            {"id": stop_ids[s.name], "position": i, "name": s.name, "country_code": s.country_code, "lat": s.lat,
             "lon": s.lon, "timezone": s.timezone, "arrive_date": s.arrive.isoformat(),
             "depart_date": s.depart.isoformat(), "image": s.image}
            for i, s in enumerate(plan.stops)
        ],
        "events": events,
        "travelers": req.get("adults", 2),
    }


def amount_or_none(value: Any) -> Decimal | None:
    return Decimal(str(value)) if value is not None else None
