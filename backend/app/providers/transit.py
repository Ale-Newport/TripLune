"""Public transport and rail itineraries from Transitous (MOTIS, open GTFS/NeTEx timetables, no key).

Results are timetable data: real scheduled services, sometimes with real-time updates, but *no fares* — we link to the
operator's fare page and label prices as unknown.
"""

from __future__ import annotations

from datetime import datetime
from typing import Any

from app.config import get_settings
from app.providers.base import TransitItinerary, TransitLeg
from app.providers.http import http

PROVIDER = "transitous"
ATTRIBUTION = "Routing by Transitous (MOTIS) using open timetable data; see transitous.org/sources"

RAIL_MODES = {"HIGHSPEED_RAIL", "LONG_DISTANCE", "NIGHT_RAIL", "REGIONAL_FAST_RAIL", "REGIONAL_RAIL", "RAIL"}


def _parse_time(value: str | None) -> datetime | None:
    if not value:
        return None
    return datetime.fromisoformat(value.replace("Z", "+00:00"))


def _leg(raw: dict[str, Any]) -> TransitLeg:
    origin = raw.get("from") or {}
    dest = raw.get("to") or {}
    return TransitLeg(
        mode=raw.get("mode", "UNKNOWN"),
        from_name=None if origin.get("name") == "START" else origin.get("name"),
        to_name=None if dest.get("name") == "END" else dest.get("name"),
        departure=_parse_time(raw.get("startTime")),
        arrival=_parse_time(raw.get("endTime")),
        duration_minutes=round((raw.get("duration") or 0) / 60),
        distance_m=raw.get("distance"),
        operator=raw.get("agencyName"),
        line=raw.get("displayName") or raw.get("routeShortName") or raw.get("tripShortName"),
        headsign=raw.get("headsign") or None,
    )


async def plan(
    from_lat: float,
    from_lon: float,
    to_lat: float,
    to_lon: float,
    when: datetime,
    *,
    arrive_by: bool = False,
    max_results: int = 5,
) -> list[TransitItinerary]:
    params = {
        "fromPlace": f"{from_lat:.5f},{from_lon:.5f}",
        "toPlace": f"{to_lat:.5f},{to_lon:.5f}",
        "time": when.isoformat().replace("+00:00", "Z"),
        "arriveBy": str(arrive_by).lower(),
    }
    data = await http.get_json(PROVIDER, f"{get_settings().transitous_base_url}/api/v5/plan", params=params, ttl=1800)
    out: list[TransitItinerary] = []
    for it in (data.get("itineraries") or [])[:max_results]:
        legs = [_leg(raw) for raw in it.get("legs", [])]
        realtime = any(raw.get("realTime") for raw in it.get("legs", []))
        fare_url = next((raw.get("agencyFareUrl") or raw.get("agencyUrl") for raw in it.get("legs", []) if raw.get("agencyFareUrl") or raw.get("agencyUrl")), None)
        reservation = any(raw.get("reservation") == "COMPULSORY" for raw in it.get("legs", []))
        out.append(
            TransitItinerary(
                source=PROVIDER,
                departure=_parse_time(it.get("startTime")),
                arrival=_parse_time(it.get("endTime")),
                duration_minutes=round((it.get("duration") or 0) / 60),
                transfers=it.get("transfers", 0),
                legs=legs,
                verification="live" if realtime else "cached",
                booking_url=fare_url or None,
                note="Seat reservation required on at least one train." if reservation else None,
            )
        )
    return out


def summarize_modes(itinerary: TransitItinerary) -> list[str]:
    return [leg.mode for leg in itinerary.legs if leg.mode != "WALK"]
