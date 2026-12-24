"""Deterministic itinerary logic: day planning, route ordering and conflict detection.

Pure functions over plain dicts so they are easy to test and reuse from tools, the API and the rule-based planner.
"""

from __future__ import annotations

import math
from dataclasses import dataclass, field
from datetime import date, datetime, time, timedelta
from typing import Any
from zoneinfo import ZoneInfo

from app.providers.geo import haversine_m
from app.providers.routing import best_city_mode
from app.services import opening_hours

# Typical visit length by place type (minutes). Conservative defaults, shown to the user as "suggested duration".
VISIT_MINUTES: dict[str, int] = {
    "museum": 120, "gallery": 90, "attraction": 75, "viewpoint": 40, "zoo": 180, "aquarium": 120, "theme_park": 300,
    "castle": 120, "palace": 120, "monument": 30, "memorial": 30, "ruins": 75, "archaeological_site": 90,
    "park": 60, "garden": 60, "nature_reserve": 120, "theatre": 150, "planetarium": 90, "arts_centre": 90,
    "place_of_worship": 40, "cathedral": 45, "church": 30, "temple": 60, "shrine": 45, "mall": 90, "spa": 150,
    "restaurant": 90, "cafe": 45, "bar": 90, "beach": 150, "peak": 180, "waterfall": 90, "artwork": 15,
}
PACE_SLOTS = {"relaxed": 3, "balanced": 4, "intense": 6}
DAY_START = {"relaxed": time(10, 0), "balanced": time(9, 30), "intense": time(8, 30)}
DAY_END = {"relaxed": time(19, 0), "balanced": time(20, 0), "intense": time(21, 30)}


@dataclass
class Activity:
    ref: str
    title: str
    lat: float
    lon: float
    kind: str = "activity"
    subcategory: str | None = None
    indoor: bool | None = None
    opening_hours: str | None = None
    minutes: int | None = None
    priority: int = 2
    data: dict[str, Any] = field(default_factory=dict)

    @property
    def visit_minutes(self) -> int:
        return self.minutes or VISIT_MINUTES.get(self.subcategory or "", 75)


def cluster_by_day(items: list[Activity], days: int) -> list[list[Activity]]:
    """Greedy geographic clustering: seed each day with far-apart anchors, then assign nearest-first with capacity."""
    if days <= 0 or not items:
        return [[] for _ in range(max(days, 0))]
    items = sorted(items, key=lambda a: a.priority)
    seeds = [items[0]]
    while len(seeds) < min(days, len(items)):
        far = max(
            (a for a in items if a not in seeds),
            key=lambda a: min(haversine_m(a.lat, a.lon, s.lat, s.lon) for s in seeds),
        )
        seeds.append(far)
    capacity = math.ceil(len(items) / days)
    buckets: list[list[Activity]] = [[s] for s in seeds] + [[] for _ in range(days - len(seeds))]
    for a in items:
        if a in seeds:
            continue
        order = sorted(
            range(len(buckets)),
            key=lambda i: haversine_m(a.lat, a.lon, buckets[i][0].lat, buckets[i][0].lon) if buckets[i] else 1e9,
        )
        target = next((i for i in order if len(buckets[i]) < capacity), order[0])
        buckets[target].append(a)
    return buckets


def order_route(items: list[Activity], start: tuple[float, float] | None = None) -> list[Activity]:
    """Nearest-neighbour tour followed by 2-opt improvement (good enough for ≤15 stops/day)."""
    if len(items) <= 2:
        return items
    remaining = list(items)
    if start:
        current = min(remaining, key=lambda a: haversine_m(start[0], start[1], a.lat, a.lon))
    else:
        current = remaining[0]
    route = [current]
    remaining.remove(current)
    while remaining:
        nxt = min(remaining, key=lambda a: haversine_m(route[-1].lat, route[-1].lon, a.lat, a.lon))
        route.append(nxt)
        remaining.remove(nxt)

    def length(r: list[Activity]) -> float:
        total = haversine_m(start[0], start[1], r[0].lat, r[0].lon) if start else 0.0
        return total + sum(haversine_m(r[i].lat, r[i].lon, r[i + 1].lat, r[i + 1].lon) for i in range(len(r) - 1))

    improved = True
    best = length(route)
    while improved:
        improved = False
        for i in range(0, len(route) - 1):
            for j in range(i + 2, len(route) + 1):
                candidate = route[:i] + route[i:j][::-1] + route[j:]
                cand_len = length(candidate)
                if cand_len + 1 < best:
                    route, best, improved = candidate, cand_len, True
    return route


def schedule_day(
    day: date,
    items: list[Activity],
    *,
    tz: str,
    pace: str = "balanced",
    start_point: tuple[float, float] | None = None,
    avoid_walking: bool = False,
    wet: bool = False,
) -> list[dict[str, Any]]:
    """Turn an ordered list of activities into timed events with travel legs, lunch and opening-hours checks."""
    zone = ZoneInfo(tz)
    cursor = datetime.combine(day, DAY_START.get(pace, time(9, 30)), tzinfo=zone)
    day_end = datetime.combine(day, DAY_END.get(pace, time(20, 0)), tzinfo=zone)
    events: list[dict[str, Any]] = []
    prev: tuple[float, float] | None = start_point
    lunch_done = False
    if wet:
        items = sorted(items, key=lambda a: 0 if a.indoor else 1)
    for act in items:
        leg = None
        if prev:
            leg = best_city_mode(prev[0], prev[1], act.lat, act.lon, avoid_walking=avoid_walking)
            cursor += timedelta(minutes=leg.minutes)
        if not lunch_done and cursor.time() >= time(12, 45):
            events.append({
                "kind": "restaurant", "title": "Lunch break", "start_at": cursor.isoformat(),
                "end_at": (cursor + timedelta(minutes=75)).isoformat(), "flexibility": "flexible",
                "notes": "Free slot for lunch nearby", "ref": None,
            })
            cursor += timedelta(minutes=75)
            lunch_done = True
        end = cursor + timedelta(minutes=act.visit_minutes)
        schedule = opening_hours.parse(act.opening_hours)
        spans = opening_hours.open_spans(schedule, day.weekday())
        status_note = None
        if spans is not None:
            if not spans:
                status_note = "Closed on this day according to OpenStreetMap opening hours"
            elif opening_hours.is_open(schedule, cursor, end) is False:
                fitting = next(
                    (a for a, b in spans
                     if datetime.combine(day, a, tzinfo=zone) >= cursor
                     and datetime.combine(day, a, tzinfo=zone) + timedelta(minutes=act.visit_minutes)
                     <= datetime.combine(day, b, tzinfo=zone)),
                    None,
                )
                if fitting:
                    cursor = datetime.combine(day, fitting, tzinfo=zone)
                    end = cursor + timedelta(minutes=act.visit_minutes)
                else:
                    status_note = "May not fit opening hours; check before going"
        if end > day_end and events:
            break
        events.append({
            "kind": act.kind,
            "title": act.title,
            "start_at": cursor.isoformat(),
            "end_at": end.isoformat(),
            "duration_minutes": act.visit_minutes,
            "location": {"name": act.title, "lat": act.lat, "lon": act.lon, **({"source_id": act.ref} if act.ref else {})},
            "indoor": act.indoor,
            "priority": act.priority,
            "flexibility": "flexible",
            "notes": status_note,
            "ref": act.ref,
            "travel_from_previous": {"mode": leg.mode, "minutes": leg.minutes, "meters": leg.meters,
                                     "verification": "estimate"} if leg else None,
            "data": act.data,
        })
        cursor = end
        prev = (act.lat, act.lon)
    return events


def plan_days(
    activities: list[Activity],
    days: list[date],
    *,
    tz: str,
    pace: str = "balanced",
    base: tuple[float, float] | None = None,
    wet_days: set[date] | None = None,
    avoid_walking: bool = False,
) -> dict[str, list[dict[str, Any]]]:
    per_day = PACE_SLOTS.get(pace, 4)
    wet_days = wet_days or set()
    chosen = sorted(activities, key=lambda a: a.priority)[: per_day * len(days)]
    # Outdoor items go to dry days when possible; indoor items fill wet days.
    indoor = [a for a in chosen if a.indoor]
    outdoor = [a for a in chosen if not a.indoor]
    dry = [d for d in days if d not in wet_days]
    wet = [d for d in days if d in wet_days]
    plan: dict[str, list[dict[str, Any]]] = {}
    if wet and dry:
        wet_items = indoor[: per_day * len(wet)]
        dry_items = outdoor + indoor[len(wet_items):]
        groups = list(zip(wet, cluster_by_day(wet_items, len(wet)), strict=False)) + list(
            zip(dry, cluster_by_day(dry_items, len(dry)), strict=False))
    else:
        groups = list(zip(days, cluster_by_day(chosen, len(days)), strict=False))
    for day, items in sorted(groups, key=lambda g: g[0]):
        route = order_route(items, base)
        plan[day.isoformat()] = schedule_day(
            day, route, tz=tz, pace=pace, start_point=base, avoid_walking=avoid_walking, wet=day in wet_days
        )
    return plan


# --- Conflicts ---------------------------------------------------------------------------------------------------------

FLIGHT_BUFFER_MIN = {"international": 150, "domestic": 90}


def _dt(value: Any) -> datetime | None:
    if value is None:
        return None
    if isinstance(value, datetime):
        return value
    return datetime.fromisoformat(str(value))


def _point(loc: dict[str, Any] | None) -> tuple[float, float] | None:
    if not loc or loc.get("lat") is None or loc.get("lon") is None:
        return None
    return float(loc["lat"]), float(loc["lon"])


def detect_conflicts(events: list[dict[str, Any]], *, pace: str = "balanced") -> list[dict[str, Any]]:
    """Return human-readable, typed conflicts. Severity: error (impossible), warning (risky), info."""
    timed = [e for e in events if _dt(e.get("start_at")) and not e.get("deleted") and e.get("status") != "cancelled"]
    timed.sort(key=lambda e: _dt(e["start_at"]))  # type: ignore[arg-type,return-value]
    conflicts: list[dict[str, Any]] = []
    for i, a in enumerate(timed):
        a_start = _dt(a["start_at"])
        a_end = _dt(a.get("end_at")) or (a_start + timedelta(minutes=a.get("duration_minutes") or 60))  # type: ignore[operator]
        for b in timed[i + 1:]:
            b_start = _dt(b["start_at"])
            if b_start >= a_end:  # type: ignore[operator]
                gap = (b_start - a_end).total_seconds() / 60  # type: ignore[operator]
                pa, pb = _point(a.get("end_location") or a.get("location")), _point(b.get("location"))
                if pa and pb and a.get("kind") not in {"stay"} and b.get("kind") not in {"stay"}:
                    leg = best_city_mode(pa[0], pa[1], pb[0], pb[1])
                    needed = leg.minutes
                    if b.get("kind") == "flight":
                        needed += FLIGHT_BUFFER_MIN["international" if b.get("international", True) else "domestic"]
                    if gap + 1 < needed:
                        conflicts.append({
                            "type": "travel_time",
                            "severity": "error" if gap < needed * 0.5 else "warning",
                            "event_ids": [a.get("id"), b.get("id")],
                            "message": f"Only {int(gap)} min between “{a['title']}” and “{b['title']}”; about "
                                       f"{needed} min needed ({leg.mode.replace('_', ' ')}"
                                       + (" + airport check-in" if b.get("kind") == "flight" else "") + ").",
                            "suggestion": "Move the later item or allow more time.",
                        })
                break
            if a.get("kind") == "stay" or b.get("kind") == "stay" or a.get("all_day") or b.get("all_day"):
                continue
            conflicts.append({
                "type": "overlap",
                "severity": "error",
                "event_ids": [a.get("id"), b.get("id")],
                "message": f"“{a['title']}” overlaps with “{b['title']}”.",
                "suggestion": "Shift one of them or mark one as optional.",
            })
        hours = (a.get("location") or {}).get("opening_hours") or a.get("opening_hours")
        if hours:
            schedule = opening_hours.parse(hours)
            zone = ZoneInfo(a["timezone"]) if a.get("timezone") else None
            start_local = a_start.astimezone(zone) if zone else a_start  # type: ignore[union-attr]
            end_local = a_end.astimezone(zone) if zone else a_end
            if opening_hours.is_open(schedule, start_local, end_local) is False:
                conflicts.append({
                    "type": "opening_hours",
                    "severity": "warning",
                    "event_ids": [a.get("id")],
                    "message": f"“{a['title']}” may be closed at that time (hours: {hours}).",
                    "suggestion": "Check the official website or move the visit.",
                })
    # Overloaded days relative to the chosen pace.
    by_day: dict[str, list[dict[str, Any]]] = {}
    for e in timed:
        if e.get("kind") in {"activity", "tour", "restaurant", "nightlife", "shopping"}:
            by_day.setdefault(_dt(e["start_at"]).date().isoformat(), []).append(e)  # type: ignore[union-attr]
    limit = PACE_SLOTS.get(pace, 4) + 2
    for day, items in by_day.items():
        if len(items) > limit:
            conflicts.append({
                "type": "overloaded_day",
                "severity": "info",
                "event_ids": [e.get("id") for e in items],
                "message": f"{day} has {len(items)} activities — more than a {pace} pace usually allows.",
                "suggestion": "Mark some as optional or spread them over other days.",
            })
    return conflicts


def optimize_order(events: list[dict[str, Any]], start: tuple[float, float] | None = None) -> list[dict[str, Any]]:
    """Reorder flexible events of a day to shorten travel, keeping fixed events at their times."""
    flexible = [e for e in events if e.get("flexibility") != "fixed" and _point(e.get("location"))]
    if len(flexible) < 3:
        return events
    acts = [Activity(ref=str(e.get("id")), title=e["title"], lat=_point(e["location"])[0],  # type: ignore[index]
                     lon=_point(e["location"])[1], minutes=e.get("duration_minutes")) for e in flexible]  # type: ignore[index]
    order = {a.ref: i for i, a in enumerate(order_route(acts, start))}
    times = sorted(_dt(e["start_at"]) for e in flexible if e.get("start_at"))  # type: ignore[type-var]
    reordered = sorted(flexible, key=lambda e: order[str(e.get("id"))])
    out = []
    for slot, e in zip(times, reordered, strict=False):
        duration = e.get("duration_minutes") or 60
        out.append({**e, "start_at": slot.isoformat(), "end_at": (slot + timedelta(minutes=duration)).isoformat()})  # type: ignore[union-attr]
    fixed = [e for e in events if e not in flexible]
    return sorted(fixed + out, key=lambda e: _dt(e.get("start_at")) or datetime.max)  # type: ignore[arg-type,return-value]
