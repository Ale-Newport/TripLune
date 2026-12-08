"""Points of interest from OpenStreetMap via Overpass: attractions, museums, restaurants, stays, stations.

OSM gives real, verifiable places (with opening_hours, website, wheelchair tags when mapped) but no prices,
availability or reviews; results are therefore "place facts", never commercial offers.
"""

from __future__ import annotations

from typing import Any

from app.config import get_settings
from app.providers.base import Place, ProviderError, ProviderErrorKind
from app.providers.geo import haversine_m
from app.providers.http import http

PROVIDER = "overpass"

CATEGORY_FILTERS: dict[str, list[str]] = {
    "sights": [
        '["tourism"~"^(attraction|museum|gallery|viewpoint|zoo|aquarium|theme_park|artwork)$"]["name"]',
        '["historic"~"^(castle|monument|ruins|palace|archaeological_site|fort|memorial|city_gate)$"]["name"]',
        '["amenity"~"^(theatre|planetarium|arts_centre)$"]["name"]',
        '["leisure"~"^(park|garden|nature_reserve|water_park)$"]["name"]',
        '["building"~"^(cathedral|church|mosque|temple|shrine)$"]["name"]["tourism"]',
        '["amenity"="place_of_worship"]["name"]["tourism"]',
    ],
    "indoor": [
        '["tourism"~"^(museum|gallery|aquarium)$"]["name"]',
        '["amenity"~"^(theatre|cinema|planetarium|arts_centre|library)$"]["name"]',
        '["shop"="mall"]["name"]',
        '["leisure"~"^(sports_centre|bowling_alley|escape_game|amusement_arcade|ice_rink)$"]["name"]',
        '["amenity"~"^(spa|public_bath)$"]["name"]',
        '["leisure"="spa"]["name"]',
    ],
    "food": [
        '["amenity"~"^(restaurant|cafe|food_court|bar|pub|ice_cream)$"]["name"]',
    ],
    "nightlife": ['["amenity"~"^(bar|pub|nightclub|biergarten)$"]["name"]'],
    "stays": ['["tourism"~"^(hotel|hostel|guest_house|apartment|motel|camp_site|alpine_hut)$"]["name"]'],
    "transport": [
        '["railway"="station"]["name"]',
        '["amenity"="bus_station"]["name"]',
        '["aeroway"="aerodrome"]["iata"]',
        '["amenity"="ferry_terminal"]["name"]',
    ],
    "nature": [
        '["natural"~"^(peak|beach|waterfall|cave_entrance|bay|volcano|hot_spring)$"]["name"]',
        '["leisure"="nature_reserve"]["name"]',
        '["boundary"="national_park"]["name"]',
    ],
}

INDOOR_VALUES = {
    "museum", "gallery", "aquarium", "theatre", "cinema", "planetarium", "arts_centre", "library", "mall",
    "sports_centre", "bowling_alley", "escape_game", "amusement_arcade", "ice_rink", "spa", "public_bath",
    "restaurant", "cafe", "food_court", "bar", "pub", "nightclub",
}
OUTDOOR_VALUES = {
    "viewpoint", "park", "garden", "nature_reserve", "water_park", "zoo", "theme_park", "ruins", "archaeological_site",
    "monument", "memorial", "artwork", "city_gate", "peak", "beach", "waterfall", "bay", "volcano", "fort", "hot_spring",
    "camp_site", "biergarten",
}


def classify_indoor(tags: dict[str, str]) -> bool | None:
    if tags.get("indoor") in {"yes", "room", "area"}:
        return True
    values = {tags.get(k) for k in ("tourism", "amenity", "leisure", "historic", "shop", "natural")}
    if values & INDOOR_VALUES:
        return True
    if values & OUTDOOR_VALUES:
        return False
    return None


def _category(tags: dict[str, str]) -> tuple[str | None, str | None]:
    for key in ("tourism", "historic", "amenity", "leisure", "natural", "shop", "railway", "aeroway", "boundary", "building"):
        if key in tags:
            return key, tags[key]
    return None, None


def element_to_place(el: dict[str, Any], origin: tuple[float, float] | None = None) -> Place | None:
    tags = el.get("tags", {})
    name = tags.get("name:en") or tags.get("name")
    if not name:
        return None
    lat = el.get("lat") or (el.get("center") or {}).get("lat")
    lon = el.get("lon") or (el.get("center") or {}).get("lon")
    if lat is None or lon is None:
        return None
    cat, sub = _category(tags)
    address = ", ".join(
        x for x in [
            " ".join(y for y in [tags.get("addr:street"), tags.get("addr:housenumber")] if y),
            tags.get("addr:postcode"),
            tags.get("addr:city"),
        ] if x
    )
    stars = tags.get("stars")
    try:
        stars_val = float(stars) if stars else None
    except ValueError:
        stars_val = None
    return Place(
        name=name,
        lat=lat,
        lon=lon,
        category=cat,
        subcategory=sub,
        address=address or None,
        city=tags.get("addr:city"),
        opening_hours=tags.get("opening_hours"),
        website=tags.get("website") or tags.get("contact:website"),
        phone=tags.get("phone") or tags.get("contact:phone"),
        wikidata=tags.get("wikidata"),
        wikipedia=tags.get("wikipedia"),
        indoor=classify_indoor(tags),
        cuisine=tags.get("cuisine"),
        wheelchair=tags.get("wheelchair"),
        stars=stars_val,
        source="osm",
        source_id=f"{el['type']}/{el['id']}",
        source_url=f"https://www.openstreetmap.org/{el['type']}/{el['id']}",
        distance_m=haversine_m(origin[0], origin[1], lat, lon) if origin else None,
        tags={k: v for k, v in tags.items() if k in {"diet:vegetarian", "diet:vegan", "fee", "charge", "iata", "operator"}},
    )


def build_query(lat: float, lon: float, radius_m: int, categories: list[str], limit: int) -> str:
    parts = []
    for cat in categories:
        filters = CATEGORY_FILTERS.get(cat)
        if not filters:
            raise ProviderError(PROVIDER, ProviderErrorKind.unsupported, f"Unknown POI category {cat}")
        parts += [f"nwr{f}(around:{radius_m},{lat:.5f},{lon:.5f});" for f in filters]
    body = "".join(parts)
    return f"[out:json][timeout:25];({body});out center tags {max(10, min(limit * 3, 400))};"


_overpass_down_until = 0.0
WIKI_CATEGORIES = {"sights", "indoor", "nature"}


async def _query(query: str) -> dict[str, Any]:
    """POST to the first Overpass instance that answers. Public instances are often at capacity and ask automated
    clients to self-host, so failures trip a 10-minute circuit breaker and callers fall back to other sources."""
    import time

    global _overpass_down_until
    if time.monotonic() < _overpass_down_until:
        raise ProviderError(PROVIDER, ProviderErrorKind.rate_limited, "Overpass temporarily unavailable", retryable=True)
    last: ProviderError | None = None
    for url in get_settings().overpass_urls:
        try:
            resp = await http.request(PROVIDER, "POST", url, data={"data": query}, timeout=8, retries=0)
            return resp.json()
        except ProviderError as exc:
            last = exc
            if not exc.retryable and exc.kind not in (ProviderErrorKind.rate_limited, ProviderErrorKind.http):
                raise
        except ValueError as exc:  # HTML error page instead of JSON
            last = ProviderError(PROVIDER, ProviderErrorKind.invalid_response, f"Bad response from {url}: {exc}")
    _overpass_down_until = time.monotonic() + 600
    assert last is not None
    raise last


async def nearby(
    lat: float, lon: float, *, categories: list[str], radius_m: int = 3000, limit: int = 40
) -> list[Place]:
    """Places near a point. OpenStreetMap (Overpass) first; for sights/indoor/nature fall back to Wikipedia geosearch
    when Overpass is unavailable. Food/nightlife/stays have no fallback here (the app uses MapKit on device)."""
    if set(categories) <= WIKI_CATEGORIES:
        # Notable sights: Wikipedia geosearch ranks by readership and comes with free-licensed photos.
        from app.providers import wiki

        places = await wiki.nearby_places(lat, lon, radius_m=max(radius_m, 2000), limit=limit * 2)
        if "indoor" in categories and not set(categories) & {"sights", "nature"}:
            places = [p for p in places if p.indoor]
        elif "nature" in categories and not set(categories) & {"sights", "indoor"}:
            places = [p for p in places if p.subcategory in wiki.NATURE]
        if len(places) >= min(limit, 8):
            return places[:limit]
    query = build_query(lat, lon, radius_m, categories, limit)
    from app.providers.http import cache, cache_key

    key = cache_key(PROVIDER, query)
    data = await cache.get(key)
    if data is None:
        try:
            data = await _query(query)
            await cache.set(key, data, 6 * 3600)
        except ProviderError:
            if not set(categories) & WIKI_CATEGORIES:
                raise
            from app.providers import wiki

            places = await wiki.nearby_places(lat, lon, radius_m=max(radius_m, 2000), limit=limit)
            if "indoor" in categories and not set(categories) & {"sights", "nature"}:
                places = [p for p in places if p.indoor]
            elif "nature" in categories and not set(categories) & {"sights", "indoor"}:
                places = [p for p in places if p.subcategory in wiki.NATURE]
            return places[:limit]
    places = [p for el in data.get("elements", []) if (p := element_to_place(el, (lat, lon)))]
    # Notable places first (Wikipedia/Wikidata linked), then by distance.
    seen: set[str] = set()
    unique = []
    for p in sorted(places, key=lambda p: (0 if p.wikidata or p.wikipedia else 1, p.distance_m or 0)):
        key_name = p.name.lower()
        if key_name in seen:
            continue
        seen.add(key_name)
        unique.append(p)
    return unique[:limit]
