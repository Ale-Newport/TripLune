"""Developer Studio: what the travel agent's data sources are doing, for the people building TripLune.

Shows provider tiers, configuration (yes/no), health, quotas, circuit breakers, feature flags, recent agent runs and
booking-attempt outcomes. Never returns keys, tokens, passenger names, documents or payment data. Open to any signed-in
user outside production; in production only to handles listed in TRIPLUNE_STUDIO_HANDLES.
"""

from __future__ import annotations

from datetime import UTC, datetime, timedelta
from typing import Any

from fastapi import APIRouter, HTTPException, status
from sqlalchemy import func, select

from app.config import get_settings
from app.models import AgentJob, AttemptState, BookingAttempt, User
from app.providers import control, registry
from app.security.auth import CurrentUser, DBSession
from app.services import evidence

router = APIRouter(prefix="/studio", tags=["studio"])

# Universal Travel Research Engine tiers (docs/TRAVEL_AGENT_ARCHITECTURE.md).
TIERS = {
    1: "Official API with booking",
    2: "Official or authorised search API",
    3: "Authorised autonomous browsing",
    4: "Assisted checkout / page the user opened",
    5: "Manual import",
}
PROVIDER_TIER = {"duffel": 1, "liteapi": 1, "booking_demand": 2, "ignav": 2, "xotelo": 2, "viator": 2, "getyourguide": 4,
                 "transitous": 2, "overpass": 2, "open_meteo": 2, "frankfurter": 2, "govuk_fcdo": 2, "wikipedia": 2,
                 "links": 4}


def _allowed(user: User) -> None:
    s = get_settings()
    if s.env != "production":
        return
    handles = {h.strip().lower() for h in s.studio_handles.split(",") if h.strip()}
    if (user.dev_handle or "").lower() not in handles:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Developer Studio is not enabled for this account")


@router.get("/providers")
async def providers(user: CurrentUser) -> dict[str, Any]:
    _allowed(user)
    out = []
    for info in registry.provider_infos():
        profile = evidence.PROFILES.get(info.name)
        out.append({
            "name": info.name, "label": info.label, "category": info.category, "access": info.access,
            "configured": info.configured, "capabilities": info.capabilities, "note": info.note,
            "tier": PROVIDER_TIER.get(info.name), "tier_label": TIERS.get(PROVIDER_TIER.get(info.name, 0)),
            "booking_capability": profile.capability.value if profile else None,
            "enabled": info.name not in control.disabled(),
            "health": await control.health(info.name),
        })
    out.sort(key=lambda p: (p["tier"] or 9, p["category"], p["name"]))
    return {"tiers": TIERS, "providers": out, "generated_at": datetime.now(UTC).isoformat(),
            "disabled_by_flag": sorted(control.disabled())}


@router.get("/runs")
async def runs(user: CurrentUser, session: DBSession) -> dict[str, Any]:
    """Your recent agent runs: status, duration, provider budget left and errors (no conversation text)."""
    _allowed(user)
    since = datetime.now(UTC) - timedelta(days=7)
    rows = (await session.execute(select(AgentJob).where(AgentJob.user_id == user.id, AgentJob.created_at >= since)
                                  .order_by(AgentJob.created_at.desc()).limit(30))).scalars().all()
    items = []
    for j in rows:
        result = j.result or {}
        items.append({
            "id": str(j.id), "kind": j.kind, "status": j.status.value, "progress": j.progress,
            "created_at": j.created_at.isoformat(),
            "duration_s": round((j.finished_at - j.created_at).total_seconds(), 1) if j.finished_at else None,
            "provider_budget_left": result.get("provider_budget_left"),
            "errors": [{"provider": e.get("provider"), "kind": e.get("kind")} for e in result.get("errors", [])][:10],
            "components": [c.get("type") for c in result.get("components", [])][:20],
            "error": (j.error or "")[:200] or None,
        })
    counts = dict((await session.execute(select(AgentJob.status, func.count()).where(
        AgentJob.user_id == user.id, AgentJob.created_at >= since).group_by(AgentJob.status))).all())
    attempts = dict((await session.execute(select(BookingAttempt.state, func.count()).where(
        BookingAttempt.user_id == user.id).group_by(BookingAttempt.state))).all())
    return {"runs": items, "status_counts": {k.value: v for k, v in counts.items()},
            "booking_attempts": {s.value: attempts.get(s, 0) for s in AttemptState}}
