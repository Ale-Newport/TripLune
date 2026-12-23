"""Typed visual components for assistant answers, and their hydration from verified artifacts.

The model chooses *which* component to show and *which* artifact refs it contains; the data inside always comes from
tool results. Unknown refs are dropped, components whose data is missing are removed, and any money amount in the
free text that does not match a tool result is flagged as unverified. The iOS renderer only knows these types — the
model can't make it run arbitrary UI.
"""

from __future__ import annotations

import re
from typing import Any

from app.agents.context import JobContext
from app.agents.schema import array, enum, obj, string

COMPONENT_TYPES: dict[str, set[str]] = {
    # type: artifact kinds it may reference
    "destination_cards": {"destination", "guide", "city"},
    "trip_plan": {"plan"},
    "flight_comparison": {"offer"},
    "stay_comparison": {"offer", "place"},
    "experience_carousel": {"offer", "place"},
    "place_list": {"place"},
    "trip_map": {"place", "plan", "guide", "offer"},
    "transport_options": {"transport", "offer"},
    "weather": {"weather"},
    "travel_advice": {"advice"},
    "change_proposal": {"change"},
    "conflicts": {"conflicts"},
    "budget_chart": {"plan"},
    "day_timeline": set(),  # rendered from the trip on device; needs only a date
    "price_calendar": {"price_calendar"},  # flexible dates: fare per departure day (and per destination)
    "airport_comparison": {"plan"},  # arrival airports of a plan's legs: fare vs. time to the destination
}
REF_FREE = {"day_timeline", "budget_chart", "trip_map"}

ANSWER_SCHEMA = obj({
    "message": string("Short, friendly answer in the user's language. No prices unless taken from tool results."),
    "components": array(obj({
        "type": enum(sorted(COMPONENT_TYPES)),
        "title": string(),
        "refs": array(string(), "Artifact refs from tool results, e.g. offer:3, place:7, plan:1"),
        "date": string("ISO date for day-specific components"),
    }, optional={"title", "date"})),
    "suggestions": array(string(), "Up to 4 short follow-up actions the user might tap"),
})

MONEY_RE = re.compile(
    r"(?:(?P<sym>[€$£¥])\s?(?P<a>\d[\d.,\s]*\d|\d))|(?:(?P<b>\d[\d.,\s]*\d|\d)\s?(?P<code>€|EUR|USD|GBP|JPY|£|\$|euros?|dólares|libras))",
    re.I,
)


def _num(raw: str) -> float | None:
    raw = raw.replace(" ", "")
    if raw.count(",") and raw.count("."):
        raw = raw.replace(",", "") if raw.rfind(".") > raw.rfind(",") else raw.replace(".", "").replace(",", ".")
    elif raw.count(",") == 1 and len(raw.split(",")[1]) == 2:
        raw = raw.replace(",", ".")
    else:
        raw = raw.replace(",", "")
    try:
        return float(raw)
    except ValueError:
        return None


def _known_amounts(artifacts: dict[str, dict[str, Any]]) -> list[float]:
    known: list[float] = []

    def walk(value: Any, key: str = "") -> None:
        if isinstance(value, dict):
            for k, v in value.items():
                walk(v, k)
        elif isinstance(value, list):
            for v in value:
                walk(v, key)
        elif isinstance(value, int | float) and not isinstance(value, bool):
            if any(t in key for t in ("price", "amount", "total", "budget", "gap", "cost", "per_night", "per_person")):
                known.append(float(value))
        elif isinstance(value, str) and any(t in key for t in ("price", "amount", "total", "per_night", "per_person")):
            n = _num(value)
            if n is not None:
                known.append(n)

    # A provider test-environment price is not real, so it never makes an amount in the model's text "known".
    walk({ref: a for ref, a in artifacts.items() if not _sandbox_artifact(a)})
    return known


def _sandbox_artifact(a: Any) -> bool:
    if not isinstance(a, dict):
        return False
    d = a.get("data") or {}
    return bool(d.get("test_mode") or d.get("sandbox") or (a.get("evidence") or {}).get("verification_level") == "sandbox")


def guard_amounts(text: str, ctx: JobContext, extra: list[float] | None = None) -> tuple[str, list[str]]:
    """Flag money amounts in model text that no tool returned (tolerance ±1 unit or 1%)."""
    known = _known_amounts(ctx.artifacts) + list(extra or [])
    flagged: list[str] = []

    def check(match: re.Match[str]) -> str:
        value = _num(match.group("a") or match.group("b") or "")
        if value is None:
            return match.group(0)
        ok = any(abs(value - k) <= max(1.0, 0.01 * k) for k in known)
        if ok:
            return match.group(0)
        flagged.append(match.group(0))
        return f"{match.group(0)} (unverified)"

    return MONEY_RE.sub(check, text), flagged


def hydrate(ctx: JobContext, components: list[dict[str, Any]]) -> tuple[list[dict[str, Any]], list[str]]:
    out: list[dict[str, Any]] = []
    dropped: list[str] = []
    for comp in components:
        ctype = comp.get("type")
        allowed = COMPONENT_TYPES.get(ctype or "")
        if allowed is None:
            dropped.append(f"type:{ctype}")
            continue
        items = []
        for ref in comp.get("refs") or []:
            art = ctx.artifacts.get(ref)
            if art is None or art["kind"] not in allowed:
                dropped.append(ref)
                continue
            items.append({"ref": ref, **art})
        if not items and ctype not in REF_FREE:
            continue
        out.append({"type": ctype, "title": comp.get("title"), "date": comp.get("date"), "items": items,
                    "trip_id": str(ctx.trip_id) if ctx.trip_id else None})
    return out, dropped


def auto_components(ctx: JobContext) -> list[dict[str, Any]]:
    """Sensible default components from what the tools produced (used by the rule-based planner and as a fallback
    when the model forgets to attach any)."""
    comps: list[dict[str, Any]] = []
    for ref in ctx.refs("plan"):
        comps.append({"type": "trip_plan", "refs": [ref]})
        if any(leg.get("airport_matrix") and len(leg["airport_matrix"]) > 1 for leg in ctx.artifacts[ref].get("legs", [])):
            comps.append({"type": "airport_comparison", "refs": [ref]})
    if calendars := ctx.refs("price_calendar"):
        calendars.sort(key=lambda r: ctx.artifacts[r]["cheapest"]["amount"])
        comps.append({"type": "price_calendar", "refs": calendars})
    dests = ctx.refs("destination")
    if dests:
        comps.append({"type": "destination_cards", "refs": dests})
    offers_by_cat: dict[str, list[str]] = {}
    in_plan = bool(ctx.refs("plan"))
    if not in_plan:
        for ref in ctx.refs("offer"):
            offers_by_cat.setdefault(ctx.artifacts[ref]["category"], []).append(ref)
    mapping = {"flight": "flight_comparison", "stay": "stay_comparison", "experience": "experience_carousel"}
    for cat, refs in offers_by_cat.items():
        comps.append({"type": mapping.get(cat, "place_list"), "refs": refs})
    for kind, ctype in (("change", "change_proposal"), ("weather", "weather"), ("advice", "travel_advice"),
                        ("conflicts", "conflicts")):
        for ref in ctx.refs(kind):
            comps.append({"type": ctype, "refs": [ref]})
    transport = ctx.refs("transport")
    if transport and not in_plan:
        comps.append({"type": "transport_options", "refs": transport})
    places = ctx.refs("place")
    if places and not in_plan and not offers_by_cat and not ctx.refs("change"):
        comps.append({"type": "place_list", "refs": places[:15]})
        comps.append({"type": "trip_map", "refs": places[:25]})
    return comps


def related_artifacts(ctx: JobContext, comps: list[dict[str, Any]], limit: int = 120) -> dict[str, dict[str, Any]]:
    """Artifacts referenced *inside* rendered items (e.g. a plan's alternative flights/stays/places), so the client
    can show full alternatives without another request."""
    wanted: list[str] = []

    def collect(value: Any) -> None:
        if isinstance(value, str) and ":" in value and value in ctx.artifacts:
            wanted.append(value)
        elif isinstance(value, dict):
            for v in value.values():
                collect(v)
        elif isinstance(value, list):
            for v in value:
                collect(v)

    for comp in comps:
        for item in comp.get("items", []):
            collect({k: v for k, v in item.items() if k != "ref"})
    out: dict[str, dict[str, Any]] = {}
    for ref in wanted:
        if ref not in out:
            out[ref] = ctx.artifacts[ref]
        if len(out) >= limit:
            break
    return out
