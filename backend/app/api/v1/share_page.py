"""Server-rendered page for private share links, so family and friends can follow a trip in any browser.

Only the privacy-filtered data from ``collab.view_shared`` is rendered; every value is HTML-escaped. No scripts,
no trackers, ``noindex``.
"""

from __future__ import annotations

from collections import defaultdict
from datetime import datetime
from html import escape
from typing import Any


def _fmt_day(value: str | None) -> str:
    if not value:
        return ""
    try:
        return datetime.fromisoformat(value).strftime("%a %-d %b")
    except ValueError:
        return escape(value)


def _fmt_time(value: str | None) -> str:
    if not value:
        return ""
    try:
        return datetime.fromisoformat(value).strftime("%H:%M")
    except ValueError:
        return ""


ICONS = {"flight": "✈️", "train": "🚆", "bus": "🚌", "ferry": "⛴️", "activity": "⭐️", "tour": "🚶", "restaurant": "🍽️",
         "nightlife": "🎶", "shopping": "🛍️", "rest": "☕️", "transfer": "🚕", "drive": "🚗", "note": "📝"}


def render(data: dict[str, Any]) -> str:
    title = escape(data.get("title") or "Trip")
    dates = " – ".join(x for x in (_fmt_day(data.get("start_date")), _fmt_day(data.get("end_date"))) if x)
    cover = (data.get("cover") or {}).get("url")
    credit = (data.get("cover") or {}).get("attribution")
    stops = " → ".join(escape(s["name"]) for s in data.get("stops", []))
    by_day: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for e in data.get("events", []):
        by_day[(e.get("start_at") or "")[:10] or "Unscheduled"].append(e)
    days_html = []
    for day in sorted(by_day):
        items = "".join(
            f'<li><span class="t">{_fmt_time(e.get("start_at"))}</span>'
            f'<span class="i">{ICONS.get(e.get("kind", ""), "•")}</span>'
            f'<span>{escape(e.get("title") or "")}'
            f'{f" <small>· {escape(e["place"])}</small>" if e.get("place") else ""}</span></li>'
            for e in by_day[day]
        )
        label = _fmt_day(day) if day != "Unscheduled" else "Unscheduled"
        days_html.append(f"<section><h3>{label}</h3><ul>{items}</ul></section>")
    travelers = ", ".join(escape(t) for t in data.get("travelers", []))
    hero_style = f"background-image:linear-gradient(transparent,rgba(0,0,0,.65)),url('{escape(cover, quote=True)}')" if cover else ""
    return f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex,nofollow"><title>{title} · TripLune</title>
<style>
:root{{color-scheme:light dark;--ink:#141233;--bg:#f6f5fd;--card:#fff;--accent:#6c5ce7;--coral:#ff7a59}}
@media (prefers-color-scheme:dark){{:root{{--ink:#f4f3fe;--bg:#0c0b1c;--card:#1e1b38}}}}
body{{margin:0;font:16px/1.45 -apple-system,system-ui,sans-serif;background:var(--bg);color:var(--ink)}}
.hero{{min-height:260px;display:flex;align-items:flex-end;padding:28px 22px;color:#fff;
background:linear-gradient(135deg,#211a54,#6c5ce7 60%,#ff7a59);background-size:cover;background-position:center}}
.hero h1{{font:700 34px/1.1 ui-rounded,-apple-system,system-ui;margin:0 0 6px}}
main{{max-width:680px;margin:0 auto;padding:18px}}
.meta{{opacity:.9}} section{{background:var(--card);border-radius:20px;padding:14px 18px;margin:14px 0;box-shadow:0 4px 14px rgba(0,0,0,.06)}}
h3{{margin:4px 0 8px;font:600 17px ui-rounded,-apple-system}} ul{{list-style:none;padding:0;margin:0}}
li{{display:flex;gap:10px;padding:7px 0;border-top:1px solid rgba(127,127,127,.15)}} li:first-child{{border-top:0}}
.t{{width:48px;font-variant-numeric:tabular-nums;opacity:.7}} small{{opacity:.7}}
footer{{text-align:center;font-size:13px;opacity:.65;padding:20px}} .credit{{font-size:11px;opacity:.75}}
</style></head><body>
<header class="hero" style="{hero_style}"><div><h1>{title}</h1>
<div class="meta">{dates}{" · " + stops if stops else ""}</div>
{f'<div class="meta">With {travelers}</div>' if travelers else ""}
{f'<div class="credit">Photo: {escape(credit)}</div>' if cover and credit else ""}</div></header>
<main>{"".join(days_html) or "<section>No public plans yet.</section>"}</main>
<footer>Shared privately with TripLune · locations shown at city level unless the traveller chose otherwise.</footer>
</body></html>"""
