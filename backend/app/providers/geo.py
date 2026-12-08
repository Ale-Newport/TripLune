"""Geocoding: cities via Open-Meteo geocoding (has timezone + population), addresses/POIs via Photon, reverse via
Nominatim. All OpenStreetMap-derived results carry the ODbL attribution."""

from __future__ import annotations

import math
from typing import Any

from pydantic import BaseModel

from app.config import get_settings
from app.providers.base import Place
from app.providers.http import http

OSM_ATTRIBUTION = "© OpenStreetMap contributors (ODbL)"


class City(BaseModel):
    name: str
    lat: float
    lon: float
    country: str | None = None
    country_code: str | None = None
    admin1: str | None = None
    timezone: str | None = None
    population: int | None = None
    feature_code: str | None = None  # GeoNames code: PPL* = populated place, PCL* = country
    source: str = "open_meteo_geocoding"
    source_id: str


def haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371000.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = p2 - p1
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))


async def search_cities(query: str, *, language: str = "en", count: int = 8) -> list[City]:
    data = await http.get_json(
        "open_meteo_geocoding",
        f"{get_settings().open_meteo_geocoding_url}/search",
        params={"name": query, "count": count, "language": language, "format": "json"},
        ttl=7 * 86400,
    )
    out = []
    for r in data.get("results") or []:
        out.append(
            City(
                name=r["name"],
                lat=r["latitude"],
                lon=r["longitude"],
                country=r.get("country"),
                country_code=(r.get("country_code") or "").upper() or None,
                admin1=r.get("admin1"),
                timezone=r.get("timezone"),
                population=r.get("population"),
                feature_code=r.get("feature_code"),
                source_id=str(r.get("id")),
            )
        )
    # Prefer populated places: "Paris" should be Paris, France before Paris, Texas.
    out.sort(key=lambda c: -(c.population or 0))
    return out


async def search_places(
    query: str, *, near: tuple[float, float] | None = None, language: str = "en", limit: int = 8
) -> list[Place]:
    params: dict[str, Any] = {"q": query, "limit": limit}
    if language in {"en", "de", "fr"}:
        params["lang"] = language
    if near:
        params["lat"], params["lon"] = near
    data = await http.get_json("photon", f"{get_settings().photon_base_url}/api", params=params, ttl=86400)
    places = []
    for f in data.get("features") or []:
        props = f.get("properties", {})
        lon, lat = f["geometry"]["coordinates"][:2]
        address = ", ".join(
            p for p in [
                " ".join(x for x in [props.get("housenumber"), props.get("street")] if x),
                props.get("postcode"),
                props.get("city"),
                props.get("country"),
            ] if p
        )
        osm_type = {"N": "node", "W": "way", "R": "relation"}.get(props.get("osm_type", ""), "node")
        places.append(
            Place(
                name=props.get("name") or address or query,
                lat=lat,
                lon=lon,
                category=props.get("osm_key"),
                subcategory=props.get("osm_value"),
                address=address or None,
                city=props.get("city"),
                country_code=(props.get("countrycode") or "").upper() or None,
                source="osm",
                source_id=f"{osm_type}/{props.get('osm_id')}",
                source_url=f"https://www.openstreetmap.org/{osm_type}/{props.get('osm_id')}",
                distance_m=haversine_m(near[0], near[1], lat, lon) if near else None,
            )
        )
    return places


async def reverse(lat: float, lon: float, *, language: str = "en") -> dict[str, Any]:
    data = await http.get_json(
        "nominatim",
        f"{get_settings().nominatim_base_url}/reverse",
        params={"lat": round(lat, 5), "lon": round(lon, 5), "format": "jsonv2", "zoom": 14, "accept-language": language},
        ttl=30 * 86400,
    )
    addr = data.get("address", {})
    return {
        "display_name": data.get("display_name"),
        "city": addr.get("city") or addr.get("town") or addr.get("village") or addr.get("municipality"),
        "country": addr.get("country"),
        "country_code": (addr.get("country_code") or "").upper() or None,
        "attribution": OSM_ATTRIBUTION,
    }
