"""Airport lookup from the bundled OurAirports extract (public domain)."""

from __future__ import annotations

import csv
from functools import lru_cache
from pathlib import Path

from pydantic import BaseModel

from app.providers.geo import haversine_m

DATA = Path(__file__).resolve().parent.parent / "data" / "airports.csv"

# City codes that group several airports (searching "LON" searches all London airports).
METRO_CODES: dict[str, list[str]] = {
    "LON": ["LHR", "LGW", "STN", "LTN", "LCY", "SEN"],
    "PAR": ["CDG", "ORY", "BVA"],
    "NYC": ["JFK", "EWR", "LGA"],
    "TYO": ["HND", "NRT"],
    "OSA": ["KIX", "ITM"],
    "ROM": ["FCO", "CIA"],
    "MIL": ["MXP", "LIN", "BGY"],
    "STO": ["ARN", "BMA", "NYO"],
    "BER": ["BER"],
    "CHI": ["ORD", "MDW"],
    "WAS": ["IAD", "DCA", "BWI"],
    "SAO": ["GRU", "CGH", "VCP"],
    "BUE": ["EZE", "AEP"],
    "SEL": ["ICN", "GMP"],
    "BJS": ["PEK", "PKX"],
    "SHA": ["PVG", "SHA"],
}


class Airport(BaseModel):
    iata: str
    name: str
    city: str
    country: str
    lat: float
    lon: float
    large: bool
    distance_km: float | None = None


@lru_cache
def all_airports() -> dict[str, Airport]:
    with DATA.open(encoding="utf-8") as fh:
        return {
            r["iata"]: Airport(
                iata=r["iata"], name=r["name"], city=r["city"], country=r["country"], lat=float(r["lat"]),
                lon=float(r["lon"]), large=r["type"] == "L",
            )
            for r in csv.DictReader(fh)
        }


def get(code: str) -> Airport | None:
    return all_airports().get(code.upper())


def expand(code: str) -> list[str]:
    code = code.upper()
    return METRO_CODES.get(code, [code])


def nearest(lat: float, lon: float, *, limit: int = 3, max_km: float = 150, large_only: bool = False) -> list[Airport]:
    out = []
    for a in all_airports().values():
        if large_only and not a.large:
            continue
        km = haversine_m(lat, lon, a.lat, a.lon) / 1000
        if km <= max_km:
            out.append(a.model_copy(update={"distance_km": round(km, 1)}))
    out.sort(key=lambda a: (a.distance_km or 0) - (25 if a.large else 0))
    return out[:limit]


def metro_of(iata: str) -> str:
    """City code for an airport that shares one (LGW → LON); itself otherwise."""
    for metro, codes in METRO_CODES.items():
        if iata in codes and len(codes) > 1:
            return metro
    return iata


def candidates(lat: float, lon: float, *, limit: int = 2, max_km: float = 160) -> list[tuple[str, Airport]]:
    """Distinct airports (or city codes) worth searching for a place, nearest first.

    Large airports within ``max_km``; a city code (LON, ROM, MIL…) stands for all its airports in one search. Falls back
    to the nearest airport of any size when no large one is in range.
    """
    seen: set[str] = set()
    out: list[tuple[str, Airport]] = []
    for a in nearest(lat, lon, limit=8, max_km=max_km, large_only=True) or nearest(lat, lon, limit=1, max_km=max_km * 2):
        code = metro_of(a.iata)
        if code in seen:
            continue
        seen.add(code)
        out.append((code, a))
        if len(out) >= limit:
            break
    return out


def search(query: str, limit: int = 10) -> list[Airport]:
    q = query.strip().lower()
    if not q:
        return []
    if len(q) == 3 and (exact := get(q)):
        return [exact]
    hits = [a for a in all_airports().values() if q in a.city.lower() or q in a.name.lower()]
    hits.sort(key=lambda a: (not a.large, not a.city.lower().startswith(q), a.name))
    return hits[:limit]
