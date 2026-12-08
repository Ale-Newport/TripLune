"""Travel-time estimates between itinerary points.

The iOS app asks MapKit for precise walking/driving/transit ETAs on device. The backend needs quick, explainable
estimates for planning (clustering, conflict detection); they are always labelled ``estimate``. OSRM's public demo
server can be enabled for development only, per its usage policy.
"""

from __future__ import annotations

from dataclasses import dataclass

from app.config import get_settings
from app.providers.geo import haversine_m
from app.providers.http import http

# Detour factors (network distance / straight line) and average speeds, conservative on purpose.
PROFILES: dict[str, tuple[float, float]] = {
    "walk": (1.3, 4.5),
    "bike": (1.3, 14.0),
    "transit_city": (1.4, 18.0),
    "drive_city": (1.35, 24.0),
    "drive_road": (1.25, 75.0),
    "rail": (1.15, 110.0),
    "highspeed_rail": (1.1, 200.0),
    "flight": (1.05, 750.0),
}


@dataclass
class Leg:
    mode: str
    meters: float
    minutes: int
    source: str
    verification: str = "estimate"


def estimate(lat1: float, lon1: float, lat2: float, lon2: float, mode: str) -> Leg:
    straight = haversine_m(lat1, lon1, lat2, lon2)
    factor, kmh = PROFILES[mode]
    meters = straight * factor
    minutes = meters / 1000 / kmh * 60
    if mode == "transit_city":
        minutes += 6  # average wait
    if mode == "flight":
        minutes += 40  # taxi, climb, descent
    return Leg(mode=mode, meters=round(meters), minutes=max(1, round(minutes)), source="triplune_estimate")


def best_city_mode(lat1: float, lon1: float, lat2: float, lon2: float, *, avoid_walking: bool = False) -> Leg:
    """Pick a sensible mode inside a city: walk short hops, transit/taxi otherwise."""
    walk = estimate(lat1, lon1, lat2, lon2, "walk")
    if walk.minutes <= (8 if avoid_walking else 20):
        return walk
    transit = estimate(lat1, lon1, lat2, lon2, "transit_city")
    drive = estimate(lat1, lon1, lat2, lon2, "drive_city")
    return transit if transit.minutes <= drive.minutes + 10 else drive


def intercity_mode(lat1: float, lon1: float, lat2: float, lon2: float) -> Leg:
    km = haversine_m(lat1, lon1, lat2, lon2) / 1000
    if km < 120:
        return estimate(lat1, lon1, lat2, lon2, "drive_road")
    if km < 900:
        return estimate(lat1, lon1, lat2, lon2, "rail")
    return estimate(lat1, lon1, lat2, lon2, "flight")


async def osrm_route(lat1: float, lon1: float, lat2: float, lon2: float, profile: str = "driving") -> Leg | None:
    """Road distance/time from OSRM. Disabled unless explicitly enabled (demo server is not for production)."""
    settings = get_settings()
    if not settings.enable_osrm_demo:
        return None
    data = await http.get_json(
        "osrm",
        f"{settings.osrm_base_url}/route/v1/{profile}/{lon1:.5f},{lat1:.5f};{lon2:.5f},{lat2:.5f}",
        params={"overview": "false"},
        ttl=86400,
    )
    routes = data.get("routes") or []
    if not routes:
        return None
    r = routes[0]
    return Leg(mode="drive_road", meters=r["distance"], minutes=round(r["duration"] / 60), source="osrm")
