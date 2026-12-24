"""Typed itinerary operations proposed by the assistant (or the rule-based planner) and applied after approval.

Operations are resolved when proposed (artifact refs → concrete location/price/offer ids) so applying them later does
not depend on the job that produced them. Anything that touches a confirmed or in-progress reservation is flagged:
the app changes its plan, but cancelling or modifying the reservation itself is the user's action with the provider.
"""

from __future__ import annotations

import uuid
from datetime import UTC, datetime
from typing import Any

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import BookingStatus, ProposedChange, Trip, TripEvent
from app.services.serialize import row_to_dict
from app.services.sync import PatchError, audit, create_entity, merge_patch

OPS = {"add_event", "update_event", "remove_event", "replace_event", "update_trip"}
EVENT_FIELDS = {
    "title", "kind", "description", "start_at", "end_at", "timezone", "notes", "status", "indoor", "priority",
    "flexibility", "location", "price_amount", "price_currency", "offer_id", "duration_minutes", "links", "images",
    "stop_id", "transport_to_next", "end_location",
}
TRIP_FIELDS = {"title", "start_date", "end_date", "pace", "budget_total", "currency", "notes", "status"}
PROTECTED = {BookingStatus.confirmed, BookingStatus.in_progress}


class ChangeError(ValueError):
    pass


def _clean(fields: dict[str, Any] | None, allowed: set[str]) -> dict[str, Any]:
    return {k: v for k, v in (fields or {}).items() if v is not None and k in allowed}


def resolve_operation(op: dict[str, Any], artifacts: dict[str, dict[str, Any]]) -> dict[str, Any]:
    """Replace place/offer refs with concrete data copied from tool artifacts. Unknown refs are rejected."""
    kind = op.get("op")
    if kind not in OPS:
        raise ChangeError(f"Unknown operation {kind}")
    fields = _clean(op.get("fields"), EVENT_FIELDS if kind != "update_trip" else TRIP_FIELDS)
    if place_ref := op.get("place_ref"):
        place = artifacts.get(place_ref)
        if not place or place.get("kind") != "place":
            raise ChangeError(f"Unknown place reference {place_ref}")
        fields["location"] = {
            "name": place["name"], "lat": place["lat"], "lon": place["lon"], "address": place.get("address"),
            "source": place.get("source"), "source_id": place.get("source_id"), "opening_hours": place.get("opening_hours"),
            "website": place.get("website"),
        }
        fields.setdefault("title", place["name"])
        if place.get("indoor") is not None:
            fields.setdefault("indoor", place["indoor"])
    if offer_ref := op.get("offer_ref"):
        offer = artifacts.get(offer_ref)
        if not offer or offer.get("kind") != "offer":
            raise ChangeError(f"Unknown offer reference {offer_ref}")
        fields["offer_id"] = offer["offer_id"]
        fields.setdefault("title", offer["title"])
        if offer.get("price_total") is not None:
            fields["price_amount"] = offer["price_total"]
            fields["price_currency"] = offer.get("currency")
        if offer.get("url"):
            fields["links"] = [{"title": offer.get("provider_label") or offer["provider"], "url": offer["url"]}]
        fields.setdefault("status", "selected")
    return {"op": kind, "event_id": op.get("event_id"), "fields": fields}


async def create_proposal(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    trip_id: uuid.UUID,
    summary: str,
    operations: list[dict[str, Any]],
    job_id: uuid.UUID | None = None,
) -> ProposedChange:
    events = {
        str(e.id): e
        for e in (await session.execute(select(TripEvent).where(TripEvent.trip_id == trip_id))).scalars()
    }
    affects = False
    previews = []
    for op in operations:
        eid = op.get("event_id")
        if op["op"] in {"update_event", "remove_event", "replace_event"}:
            if not eid or eid not in events or events[eid].deleted:
                raise ChangeError(f"Event {eid} is not part of this trip")
            current = events[eid]
            if current.status in PROTECTED or current.booking_id:
                affects = True
            previews.append({"event_id": eid, "before": {"title": current.title,
                                                         "start_at": current.start_at.isoformat() if current.start_at else None}})
    proposal = ProposedChange(
        user_id=user_id, trip_id=trip_id, job_id=job_id, summary=summary, operations=operations,
        affects_bookings=affects,
    )
    session.add(proposal)
    await session.flush()
    return proposal


async def apply_proposal(session: AsyncSession, proposal: ProposedChange, actor_id: uuid.UUID) -> list[dict[str, Any]]:
    if proposal.status != "pending":
        raise ChangeError(f"Proposal already {proposal.status}")
    trip = await session.get(Trip, proposal.trip_id)
    if trip is None:
        raise ChangeError("Trip no longer exists")
    results = []
    for op in proposal.operations:
        results.append(await apply_operation(session, trip, op, actor_id))
    proposal.status = "applied"
    proposal.decided_at = datetime.now(UTC)
    return results


async def apply_operation(session: AsyncSession, trip: Trip, op: dict[str, Any], actor_id: uuid.UUID) -> dict[str, Any]:
    kind = op["op"]
    fields = dict(op.get("fields") or {})
    try:
        if kind == "update_trip":
            result = merge_patch(trip, fields, None, actor_id)
            audit(session, trip.id, actor_id, "trip", trip.id, "update", result.applied, actor_kind="assistant")
            return {"op": kind, "applied": result.applied}
        if kind == "add_event":
            fields.setdefault("title", "New activity")
            event = create_entity(TripEvent, fields, trip_id=trip.id, created_by=actor_id, updated_by=actor_id)
            session.add(event)
            await session.flush()
            audit(session, trip.id, actor_id, "event", event.id, "create", fields, actor_kind="assistant")
            return {"op": kind, "event": row_to_dict(event)}
        event = await session.get(TripEvent, uuid.UUID(op["event_id"]))
        if event is None or event.trip_id != trip.id:
            raise ChangeError("Event not found in trip")
        if kind == "remove_event":
            event.deleted = True
            event.version += 1
            event.updated_by = actor_id
            audit(session, trip.id, actor_id, "event", event.id, "delete", {}, actor_kind="assistant")
            return {"op": kind, "event_id": str(event.id)}
        if kind == "replace_event":
            # Keep the original as an alternative so the user can swap back in one tap.
            previous = {"title": event.title, "location": event.location, "kind": event.kind.value}
            fields["alternatives"] = [previous, *(event.alternatives or [])][:5]
            if "status" not in fields and event.status in PROTECTED:
                fields["status"] = "proposal"
        result = merge_patch(event, fields, None, actor_id)
        audit(session, trip.id, actor_id, "event", event.id, "update", result.applied, actor_kind="assistant")
        return {"op": kind, "event": row_to_dict(event)}
    except PatchError as exc:
        raise ChangeError(str(exc)) from exc
