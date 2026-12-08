"""A small, conservative parser for the common subset of OSM ``opening_hours`` syntax.

Supported: ``24/7``, weekday ranges and lists (``Mo-Fr``, ``Tu,Th``), multiple time spans (``09:00-12:00,14:00-18:00``),
``off``/``closed`` rules, rules separated by ``;`` where later rules override earlier ones for the same days, and
``PH off`` (ignored — holidays are unknown). Anything else returns ``None`` ("unknown"), never a guess.
"""

from __future__ import annotations

import re
from datetime import datetime, time

DAYS = ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]
DAY_RE = re.compile(r"^(Mo|Tu|We|Th|Fr|Sa|Su)(?:-(Mo|Tu|We|Th|Fr|Sa|Su))?$")
SPAN_RE = re.compile(r"^(\d{1,2}):(\d{2})-(\d{1,2}):(\d{2})\+?$")

Schedule = dict[int, list[tuple[time, time]]]


def _days(token: str) -> list[int] | None:
    out: list[int] = []
    for part in token.split(","):
        m = DAY_RE.match(part.strip())
        if not m:
            return None
        a = DAYS.index(m.group(1))
        b = DAYS.index(m.group(2)) if m.group(2) else a
        out += list(range(a, b + 1)) if a <= b else list(range(a, 7)) + list(range(0, b + 1))
    return out


def _spans(token: str) -> list[tuple[time, time]] | None:
    out = []
    for part in token.split(","):
        m = SPAN_RE.match(part.strip())
        if not m:
            return None
        h1, m1, h2, m2 = (int(x) for x in m.groups())
        if h2 == 24:
            h2, m2 = 23, 59
        if h1 > 23 or h2 > 23 or m1 > 59 or m2 > 59:
            return None
        out.append((time(h1, m1), time(h2, m2)))
    return out


def parse(spec: str | None) -> Schedule | None:
    if not spec:
        return None
    spec = spec.strip()
    if spec == "24/7":
        return {d: [(time(0, 0), time(23, 59))] for d in range(7)}
    schedule: Schedule = {}
    for rule in [r.strip() for r in spec.split(";") if r.strip()]:
        if rule.startswith("PH"):
            continue
        parts = rule.split(None, 1)
        if len(parts) == 1:
            # Bare time spans apply to every day.
            spans = _spans(parts[0])
            if spans is None:
                return None
            for d in range(7):
                schedule[d] = spans
            continue
        day_token, rest = parts
        days = _days(day_token)
        if days is None:
            return None
        rest = rest.strip()
        if rest in {"off", "closed"}:
            for d in days:
                schedule[d] = []
            continue
        spans = _spans(rest)
        if spans is None:
            return None
        for d in days:
            schedule[d] = spans
    if not schedule:
        return None
    # OSM semantics: weekdays not covered by any rule are closed.
    for d in range(7):
        schedule.setdefault(d, [])
    return schedule


def is_open(schedule: Schedule | None, start: datetime, end: datetime) -> bool | None:
    """True if the whole visit fits in one opening span; False if it clearly doesn't; None if unknown."""
    if schedule is None:
        return None
    day = start.weekday()
    if day not in schedule:
        return None
    for a, b in schedule[day]:
        if a <= start.time() and end.time() <= b and start.date() == end.date():
            return True
    return False


def open_spans(schedule: Schedule | None, weekday: int) -> list[tuple[time, time]] | None:
    if schedule is None or weekday not in schedule:
        return None
    return schedule[weekday]
