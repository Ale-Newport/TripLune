"""Destination context and real photographs from Wikipedia / Wikimedia Commons, with licence and attribution.

Images are only ever attached to the subject their source page is about (e.g. the "Kyoto" article's lead image is
used for Kyoto) and are labelled with the author/licence returned by Commons.
"""

from __future__ import annotations

import html
import re
from typing import Any
from urllib.parse import quote, unquote

from pydantic import BaseModel

from app.config import get_settings
from app.providers.base import ImageRef
from app.providers.http import http

PROVIDER = "wikipedia"
_commons_slots = None


def _slots():
    import asyncio

    global _commons_slots
    if _commons_slots is None:
        _commons_slots = asyncio.Semaphore(3)
    return _commons_slots
TAG_RE = re.compile(r"<[^>]+>")


class Summary(BaseModel):
    title: str
    description: str | None = None
    extract: str
    url: str
    lat: float | None = None
    lon: float | None = None
    image: ImageRef | None = None
    lang: str = "en"
    wikidata: str | None = None


def _strip(text: str | None) -> str | None:
    if not text:
        return None
    return html.unescape(TAG_RE.sub("", text)).strip() or None


async def commons_attribution(file_url: str) -> dict[str, Any]:
    """Look up author and licence of an upload.wikimedia.org file."""
    match = re.search(r"/(?:thumb/)?[0-9a-f]/[0-9a-f]{2}/([^/]+)", file_url)
    if not match:
        return {}
    filename = unquote(match.group(1))
    async with _slots():
        data = await _commons_query(filename)
    pages = (data.get("query") or {}).get("pages") or []
    if not pages or "imageinfo" not in pages[0]:
        return {}
    return _attribution(pages[0]["imageinfo"][0])


async def _commons_query(filename: str) -> dict[str, Any]:
    return await http.get_json(
        "wikimedia_commons",
        get_settings().commons_api_url,
        params={
            "action": "query", "titles": f"File:{filename}", "prop": "imageinfo", "iiprop": "url|extmetadata|size",
            "iiurlwidth": 1600, "format": "json", "formatversion": 2,
        },
        ttl=30 * 86400,
    )


def _attribution(info: dict[str, Any]) -> dict[str, Any]:
    meta = info.get("extmetadata", {})
    return {
        "url": info.get("thumburl") or info.get("url"),
        "width": info.get("thumbwidth") or info.get("width"),
        "height": info.get("thumbheight") or info.get("height"),
        "author": _strip((meta.get("Artist") or {}).get("value")),
        "license": _strip((meta.get("LicenseShortName") or {}).get("value")),
        "source_url": info.get("descriptionurl"),
    }


async def _search_title(query: str, lang: str) -> str | None:
    base = get_settings().wikipedia_base_url.format(lang=lang)
    try:
        data = await http.get_json(PROVIDER, f"{base}/w/rest.php/v1/search/page", params={"q": query, "limit": 3}, ttl=7 * 86400)
    except Exception:  # noqa: BLE001
        return None
    for page in data.get("pages") or []:
        if "disambiguation" not in (page.get("description") or "").lower():
            return page.get("key")
    return None


async def summary(title: str, *, lang: str = "en", with_attribution: bool = True, _retry: bool = True) -> Summary | None:
    base = get_settings().wikipedia_base_url.format(lang=lang)
    try:
        data = await http.get_json(
            PROVIDER, f"{base}/api/rest_v1/page/summary/{quote(title.replace(' ', '_'), safe='')}", ttl=7 * 86400
        )
    except Exception:  # noqa: BLE001 - missing article is a normal outcome
        data = {}
    if data.get("type") == "disambiguation" or not data.get("extract"):
        # Ambiguous names ("Banff") → the most relevant non-disambiguation article from Wikipedia search.
        if _retry and (key := await _search_title(title, lang)) and key.replace("_", " ") != title:
            return await summary(key.replace("_", " "), lang=lang, with_attribution=with_attribution, _retry=False)
        return None
    image = None
    original = (data.get("originalimage") or data.get("thumbnail") or {}).get("source")
    if original:
        attribution: dict[str, Any] = {}
        if with_attribution:
            try:
                attribution = await commons_attribution(original)
            except Exception:  # noqa: BLE001
                attribution = {}
        image = ImageRef(
            url=attribution.get("url") or original,
            thumb_url=(data.get("thumbnail") or {}).get("source"),
            width=attribution.get("width") or (data.get("originalimage") or {}).get("width"),
            height=attribution.get("height") or (data.get("originalimage") or {}).get("height"),
            kind="photo",
            subject=data.get("title"),
            attribution=attribution.get("author") or "Wikimedia Commons",
            license=attribution.get("license"),
            source_url=attribution.get("source_url") or (data.get("content_urls") or {}).get("desktop", {}).get("page"),
        )
    coords = data.get("coordinates") or {}
    return Summary(
        title=data["title"],
        description=data.get("description"),
        extract=data["extract"],
        url=(data.get("content_urls") or {}).get("desktop", {}).get("page") or f"{base}/wiki/{quote(title)}",
        lat=coords.get("lat"),
        lon=coords.get("lon"),
        image=image,
        lang=lang,
        wikidata=data.get("wikibase_item"),
    )


async def wikidata_claim(qid: str, prop: str) -> list[str]:
    """String values of a Wikidata property (e.g. P3134 Tripadvisor ID, P856 official website)."""
    data = await http.get_json(
        "wikidata", "https://www.wikidata.org/w/api.php",
        params={"action": "wbgetclaims", "entity": qid, "property": prop, "format": "json"}, ttl=30 * 86400,
    )
    values = []
    for claim in (data.get("claims") or {}).get(prop, []):
        value = ((claim.get("mainsnak") or {}).get("datavalue") or {}).get("value")
        if isinstance(value, str):
            values.append(value)
    return values


async def nearby_articles(lat: float, lon: float, *, radius_m: int = 10000, limit: int = 20, lang: str = "en") -> list[dict]:
    base = get_settings().wikipedia_base_url.format(lang=lang)
    data = await http.get_json(
        PROVIDER,
        f"{base}/w/api.php",
        params={
            "action": "query", "list": "geosearch", "gscoord": f"{lat}|{lon}", "gsradius": min(radius_m, 10000),
            "gslimit": limit, "format": "json", "formatversion": 2,
        },
        ttl=7 * 86400,
    )
    return [
        {"title": g["title"], "lat": g["lat"], "lon": g["lon"], "distance_m": g.get("dist"), "page_id": g.get("pageid")}
        for g in (data.get("query") or {}).get("geosearch", [])
    ]


# --- Notable places via Wikipedia geosearch (fallback POI source) --------------------------------------------------------

from app.providers.base import Place  # noqa: E402
from app.providers.geo import haversine_m  # noqa: E402

# Keyword → (subcategory, indoor). Order matters: first match wins. Derived from the article's short description.
KEYWORDS: list[tuple[str, str, bool | None]] = [
    ("aquarium", "aquarium", True), ("planetarium", "planetarium", True), ("art museum", "museum", True),
    ("museum", "museum", True), ("gallery", "gallery", True), ("ancient", "ruins", False), ("landmark", "attraction", None),
    ("column", "monument", False), ("opera house", "theatre", True), ("theatre", "theatre", True),
    ("theater", "theatre", True), ("concert hall", "theatre", True), ("cinema", "cinema", True), ("library", "library", True),
    ("basilica", "cathedral", True), ("cathedral", "cathedral", True), ("church", "church", True), ("mosque", "place_of_worship", True),
    ("synagogue", "place_of_worship", True), ("chapel", "church", True), ("temple", "temple", None), ("shrine", "shrine", False),
    ("palace", "palace", True), ("castle", "castle", None), ("fortress", "castle", False), ("shopping", "mall", True),
    ("market", "market", None), ("zoo", "zoo", False), ("botanical garden", "garden", False), ("garden", "garden", False),
    ("park", "park", False), ("square", "square", False), ("piazza", "square", False), ("plaza", "square", False),
    ("fountain", "fountain", False), ("bridge", "bridge", False), ("viewpoint", "viewpoint", False), ("tower", "tower", None),
    ("amphitheatre", "ruins", False), ("ruins", "ruins", False), ("archaeological", "archaeological_site", False),
    ("monument", "monument", False), ("memorial", "memorial", False), ("statue", "monument", False),
    ("obelisk", "monument", False), ("triumphal arch", "monument", False), ("beach", "beach", False),
    ("waterfall", "waterfall", False), ("lake", "lake", False), ("mountain", "peak", False), ("hill", "peak", False),
    ("island", "island", False), ("cemetery", "cemetery", False), ("street", "street", False),
]
EXCLUDE = ("railway station", "metro station", "subway station", "bus station", "school", "university", "hospital",
           "neighbourhood", "neighborhood", "district", "quarter of", "rione", "hotel", "company", "embassy", "airport",
           "ministry", "football club", "politician", "headquarters", "office building", "constituency", "village",
           "municipality", "commune", "comune", "city in", "town in", "suburb")
NATURE = {"beach", "waterfall", "lake", "peak", "island", "park", "garden"}


def classify_description(description: str | None) -> tuple[str | None, bool | None, bool]:
    """Return (subcategory, indoor, is_visitable) from a Wikipedia short description."""
    text = (description or "").lower()
    if any(x in text for x in EXCLUDE):
        return None, None, False
    for word, sub, indoor in KEYWORDS:
        if word in text:
            return sub, indoor, True
    return None, None, False


async def nearby_places(lat: float, lon: float, *, radius_m: int = 5000, limit: int = 40, lang: str = "en") -> list[Place]:
    """Notable places around a point. For city-wide radii (>4 km) several points are sampled so districts away from
    the geocoded centre (e.g. Asakusa vs Shinjuku in Tokyo) are covered too."""
    import asyncio
    import math

    points = [(lat, lon)]
    if radius_m > 4000:
        d = radius_m * 0.6 / 111_000
        points += [(lat + d * math.sin(a), lon + d * math.cos(a) / max(0.2, math.cos(math.radians(lat))))
                   for a in (0, math.pi / 2, math.pi, 3 * math.pi / 2)]
    batches = await asyncio.gather(*(_geosearch(p[0], p[1], min(radius_m, 10000) if len(points) == 1 else 4000, lang)
                                     for p in points), return_exceptions=True)
    seen: dict[str, Place] = {}
    for batch in batches:
        if isinstance(batch, BaseException):
            continue
        for place in batch:
            seen.setdefault(place.source_id, place)
    places = list(seen.values())
    for p in places:
        p.distance_m = haversine_m(lat, lon, p.lat, p.lon)
    places.sort(key=lambda p: -int(p.tags.get("pageviews_30d", "0")))
    return places[:limit]


async def _geosearch(lat: float, lon: float, radius_m: int, lang: str) -> list[Place]:
    base = get_settings().wikipedia_base_url.format(lang=lang)
    data = await http.get_json(
        PROVIDER,
        f"{base}/w/api.php",
        params={
            "action": "query", "generator": "geosearch", "ggscoord": f"{lat}|{lon}", "ggsradius": radius_m,
            "ggslimit": 150, "pilimit": "max", "colimit": "max", "prop": "coordinates|pageimages|description|pageprops|pageviews", "pvipdays": 30, "piprop": "thumbnail|name",
            "pithumbsize": 800, "pilicense": "free", "ppprop": "wikibase_item", "format": "json", "formatversion": 2,
        },
        ttl=7 * 86400,
    )
    places = []
    for page in (data.get("query") or {}).get("pages", []):
        coords = (page.get("coordinates") or [{}])[0]
        if "lat" not in coords:
            continue
        sub, indoor, ok = classify_description(page.get("description"))
        if not ok:
            continue
        thumb = page.get("thumbnail") or {}
        image = None
        if thumb.get("source") and page.get("pageimage"):
            image = ImageRef(
                url=thumb["source"], thumb_url=thumb["source"], width=thumb.get("width"), height=thumb.get("height"),
                kind="photo", subject=page["title"], attribution="Wikimedia Commons",
                source_url=f"https://commons.wikimedia.org/wiki/File:{page['pageimage']}",
            )
        views = sum(v or 0 for v in (page.get("pageviews") or {}).values())
        places.append(Place(
            name=page["title"], lat=coords["lat"], lon=coords["lon"], category="wikipedia", subcategory=sub, indoor=indoor,
            description=page.get("description"), wikidata=(page.get("pageprops") or {}).get("wikibase_item"),
            wikipedia=f"{lang}:{page['title']}", source="wikipedia", source_id=f"wikipedia/{lang}/{page['pageid']}",
            source_url=f"{base}/wiki/{quote(page['title'].replace(' ', '_'))}",
            distance_m=haversine_m(lat, lon, coords["lat"], coords["lon"]), image=image,
            tags={"pageviews_30d": str(views)},
        ))
    return places
