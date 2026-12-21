from __future__ import annotations

import uuid
from typing import Any

from fastapi import APIRouter, HTTPException, Request, status
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, Field
from sqlalchemy import select

from app.agents import research, tools
from app.agents.context import JobContext
from app.agents.safety import sanitize
from app.db import sessionmaker
from app.jobs import events
from app.jobs.runner import enqueue
from app.models import (
    AgentJob,
    BookingStatus,
    Conversation,
    JobStatus,
    MemberRole,
    Message,
    ProposedChange,
    Stop,
    Traveler,
    Trip,
    TripEvent,
    TripMember,
)
from app.security import ratelimit
from app.security.auth import CurrentUser, DBSession
from app.services import changes
from app.services.access import require_trip
from app.services.serialize import jsonable, row_to_dict
from app.services.sync import audit, create_entity

router = APIRouter(tags=["assistant"])


class MessageBody(BaseModel):
    text: str = Field(min_length=1, max_length=4000)
    conversation_id: uuid.UUID | None = None
    trip_id: uuid.UUID | None = None
    language: str | None = Field(default=None, max_length=8)


class SearchBody(BaseModel):
    trip_request: research.TripRequest
    trip_id: uuid.UUID | None = None
    language: str | None = None


def job_view(job: AgentJob, include_result: bool = True) -> dict[str, Any]:
    out = row_to_dict(job, exclude={"result", "field_versions"})
    if include_result and job.result:
        out["result"] = {k: v for k, v in job.result.items() if k != "_artifacts"}
    return out


@router.post("/assistant/messages", status_code=202)
async def send_message(body: MessageBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    await ratelimit.enforce(str(user.id), "assistant", limit=40, window_s=600)
    if body.trip_id:
        await require_trip(session, body.trip_id, user)
    conv = await session.get(Conversation, body.conversation_id) if body.conversation_id else None
    if conv is not None and conv.user_id != user.id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Conversation not found")
    if conv is None:
        conv = Conversation(user_id=user.id, trip_id=body.trip_id, title=body.text[:80])
        session.add(conv)
        await session.flush()
    session.add(Message(conversation_id=conv.id, role="user", text=body.text))
    job = AgentJob(user_id=user.id, trip_id=body.trip_id or conv.trip_id, conversation_id=conv.id, kind="assistant",
                   request={"text": body.text, "language": body.language})
    session.add(job)
    await session.commit()
    await enqueue(job.id)
    return {"conversation_id": str(conv.id), "job_id": str(job.id), "events_url": f"/v1/jobs/{job.id}/events"}


@router.post("/trip-search", status_code=202, summary="Start an autonomous trip research job")
async def trip_search(body: SearchBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    await ratelimit.enforce(str(user.id), "search", limit=20, window_s=600)
    if body.trip_id:
        await require_trip(session, body.trip_id, user)
    job = AgentJob(user_id=user.id, trip_id=body.trip_id, kind="trip_search",
                   request={"trip_request": body.trip_request.model_dump(mode="json"), "language": body.language})
    session.add(job)
    await session.commit()
    await enqueue(job.id)
    return {"job_id": str(job.id), "events_url": f"/v1/jobs/{job.id}/events"}


@router.get("/conversations")
async def list_conversations(user: CurrentUser, session: DBSession, trip_id: uuid.UUID | None = None) -> list[dict[str, Any]]:
    q = select(Conversation).where(Conversation.user_id == user.id).order_by(Conversation.updated_at.desc()).limit(50)
    if trip_id:
        q = q.where(Conversation.trip_id == trip_id)
    return [row_to_dict(c) for c in (await session.execute(q)).scalars()]


@router.get("/conversations/{conversation_id}/messages")
async def conversation_messages(conversation_id: uuid.UUID, user: CurrentUser, session: DBSession) -> list[dict[str, Any]]:
    conv = await session.get(Conversation, conversation_id)
    if conv is None or conv.user_id != user.id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Conversation not found")
    rows = (await session.execute(select(Message).where(Message.conversation_id == conversation_id)
                                  .order_by(Message.created_at))).scalars().all()
    return [row_to_dict(m) for m in rows]


async def _own_job(session: DBSession, job_id: uuid.UUID, user_id: uuid.UUID) -> AgentJob:
    job = await session.get(AgentJob, job_id)
    if job is None or job.user_id != user_id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Job not found")
    return job


@router.get("/jobs/{job_id}")
async def get_job(job_id: uuid.UUID, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    return job_view(await _own_job(session, job_id, user.id))


@router.get("/jobs/{job_id}/events", summary="Server-Sent Events stream of job progress (resumable)")
async def job_events(job_id: uuid.UUID, request: Request, user: CurrentUser, session: DBSession, after: int = 0) -> StreamingResponse:
    await _own_job(session, job_id, user.id)
    last_id = request.headers.get("last-event-id")
    start = int(last_id) if last_id and last_id.isdigit() else after
    return StreamingResponse(events.stream(job_id, start), media_type="text/event-stream",
                             headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"})


@router.post("/jobs/{job_id}/cancel")
async def cancel_job(job_id: uuid.UUID, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    job = await _own_job(session, job_id, user.id)
    if job.status in events.TERMINAL:
        return job_view(job)
    job.cancel_requested = True
    if job.status == JobStatus.queued:
        job.status = JobStatus.cancelled
    await session.commit()
    return job_view(job)


@router.post("/jobs/{job_id}/retry", status_code=202)
async def retry_job(job_id: uuid.UUID, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    old = await _own_job(session, job_id, user.id)
    if old.status not in {JobStatus.failed, JobStatus.cancelled, JobStatus.partial}:
        raise HTTPException(status.HTTP_409_CONFLICT, "Only failed, partial or cancelled jobs can be retried")
    job = AgentJob(user_id=user.id, trip_id=old.trip_id, conversation_id=old.conversation_id, kind=old.kind, request=old.request)
    session.add(job)
    await session.commit()
    await enqueue(job.id)
    return {"job_id": str(job.id)}


@router.post("/jobs/{job_id}/plans/{ref}/accept", status_code=201, summary="Create a trip from a researched plan")
async def accept_plan(job_id: uuid.UUID, ref: str, user: CurrentUser, session: DBSession,
                      alternative: str | None = None) -> dict[str, Any]:
    """Create the trip from the plan, or from one of its alternative proposals (``?alternative=cheapest``)."""
    job = await _own_job(session, job_id, user.id)
    artifacts = (job.result or {}).get("_artifacts") or {}
    art = artifacts.get(ref)
    if not art or art.get("kind") != "plan":
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Plan not found in this job")
    return await _create_trip_from_plan(session, user, art, artifacts, source=str(job_id), alternative=alternative)


class PlanBody(BaseModel):
    plan: dict[str, Any]
    artifacts: dict[str, dict[str, Any]] = {}


@router.post("/plans/accept", status_code=201, summary="Create a trip from a plan produced on the device (ChatGPT-plan mode)")
async def accept_device_plan(body: PlanBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    await ratelimit.enforce(str(user.id), "plans", limit=30, window_s=600)
    artifacts = {k: sanitize(v) for k, v in body.artifacts.items() if isinstance(v, dict)}
    return await _create_trip_from_plan(session, user, sanitize(body.plan), artifacts, source="device")


async def _create_trip_from_plan(session: DBSession, user: Any, art: dict[str, Any], artifacts: dict[str, Any], *, source: str,
                                alternative: str | None = None) -> dict[str, Any]:
    try:
        plan = research.TripPlan(**{k: v for k, v in art.items() if k not in {"kind", "ref"}})
    except Exception as exc:  # noqa: BLE001 - malformed client payload
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, f"Invalid plan: {type(exc).__name__}") from exc
    if alternative:
        try:
            plan = research.apply_alternative(plan, alternative)
        except ValueError as exc:
            raise HTTPException(status.HTTP_404_NOT_FOUND, str(exc)) from exc
    payload = research.plan_to_trip_payload(plan, artifacts)
    trip = create_entity(Trip, {k: v for k, v in payload["trip"].items() if v is not None}, owner_id=user.id, updated_by=user.id)
    session.add(trip)
    await session.flush()
    session.add(TripMember(trip_id=trip.id, user_id=user.id, role=MemberRole.owner))
    session.add(Traveler(trip_id=trip.id, user_id=user.id, name=user.display_name, field_versions={}))
    for i in range(1, int(payload["travelers"])):
        session.add(Traveler(trip_id=trip.id, name=f"Traveller {i + 1}", field_versions={}))
    for s in payload["stops"]:
        session.add(create_entity(Stop, {k: v for k, v in s.items() if v is not None}, trip_id=trip.id, updated_by=user.id))
    await session.flush()
    for e in payload["events"]:
        session.add(create_entity(TripEvent, {k: v for k, v in e.items() if v is not None}, trip_id=trip.id,
                                  created_by=user.id, updated_by=user.id))
    audit(session, trip.id, user.id, "trip", trip.id, "create", {"from": source}, actor_kind="assistant")
    await session.commit()
    from app.api.v1.trips import trip_bundle

    await session.refresh(trip)
    return await trip_bundle(session, trip, MemberRole.owner)


# --- Proposed changes -------------------------------------------------------------------------------------------------------


@router.get("/trips/{trip_id}/changes")
async def list_changes(trip_id: uuid.UUID, user: CurrentUser, session: DBSession, status_: str = "pending") -> list[dict[str, Any]]:
    await require_trip(session, trip_id, user)
    rows = (await session.execute(select(ProposedChange).where(ProposedChange.trip_id == trip_id,
                                                               ProposedChange.status == status_)
                                  .order_by(ProposedChange.created_at.desc()))).scalars().all()
    return [row_to_dict(r) for r in rows]


@router.post("/changes/{change_id}/apply")
async def apply_change(change_id: uuid.UUID, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    proposal = await session.get(ProposedChange, change_id)
    if proposal is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Change not found")
    await require_trip(session, proposal.trip_id, user, MemberRole.editor)
    try:
        results = await changes.apply_proposal(session, proposal, user.id)
    except changes.ChangeError as exc:
        raise HTTPException(status.HTTP_409_CONFLICT, str(exc)) from exc
    await session.commit()
    warning = None
    if proposal.affects_bookings:
        warning = ("Your itinerary was updated, but existing reservations were not changed or cancelled. "
                   "Contact the provider to modify them.")
    return {"status": "applied", "results": jsonable(results), "warning": warning}


@router.post("/changes/{change_id}/reject")
async def reject_change(change_id: uuid.UUID, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    proposal = await session.get(ProposedChange, change_id)
    if proposal is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Change not found")
    await require_trip(session, proposal.trip_id, user)
    proposal.status = "rejected"
    await session.commit()
    return {"status": "rejected"}


# --- Tool API (used by the on-device orchestrator in Sign in with ChatGPT mode) ----------------------------------------------


class ToolCallBody(BaseModel):
    arguments: dict[str, Any]
    trip_id: uuid.UUID | None = None
    language: str = "en"
    artifacts: dict[str, dict[str, Any]] = {}


@router.get("/tools", summary="Typed tool schemas (strict JSON Schema) for client-side orchestration")
async def list_tools(user: CurrentUser) -> list[dict[str, Any]]:
    return [{"name": t.spec.name, "description": t.spec.description, "parameters": t.spec.parameters,
             "label": t.label, "agent": t.agent} for t in tools.TOOLS.values()]


@router.post("/tools/{name}")
async def call_tool(name: str, body: ToolCallBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    await ratelimit.enforce(str(user.id), "tools", limit=120, window_s=600)
    if name not in tools.TOOLS:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Unknown tool")
    if body.trip_id:
        await require_trip(session, body.trip_id, user)
    # The client sends back previously returned artifacts so refs stay resolvable; only the kinds tools produce, sanitised.
    allowed_kinds = {"place", "offer", "city", "guide", "transport", "weather", "advice", "destination", "plan", "change", "conflicts"}
    prior = {k: sanitize(v) for k, v in body.artifacts.items() if isinstance(v, dict) and v.get("kind") in allowed_kinds}
    ctx = JobContext(sessionmaker=sessionmaker(), user_id=user.id, trip_id=body.trip_id, currency=user.currency,
                     language=body.language[:2], profile=user.profile.data if user.profile else {})
    ctx.artifacts.update(prior)
    for ref in prior:
        kind, _, n = ref.partition(":")
        if n.isdigit():
            ctx.counters[kind] = max(ctx.counters.get(kind, 0), int(n))
    output = await tools.execute(ctx, name, body.arguments)
    new = {k: v for k, v in ctx.artifacts.items() if k not in prior}
    return {"output": jsonable(sanitize(output)), "artifacts": jsonable(new)}


@router.post("/assistant/render", summary="Hydrate an on-device model answer into verified components")
async def render_answer(body: dict[str, Any], user: CurrentUser) -> dict[str, Any]:
    from app.agents import orchestrator

    artifacts = body.get("artifacts") or {}
    ctx = JobContext(sessionmaker=sessionmaker(), user_id=user.id, currency=user.currency)
    ctx.artifacts.update({k: v for k, v in artifacts.items() if isinstance(v, dict) and "kind" in v})
    answer = body.get("answer") or {}
    return jsonable(orchestrator.finalize(ctx, answer, mode="siwc"))


@router.post("/trips/{trip_id}/events/{event_id}/status")
async def set_event_status(trip_id: uuid.UUID, event_id: uuid.UUID, body: dict[str, str], user: CurrentUser,
                           session: DBSession) -> dict[str, Any]:
    """Move an itinerary item through proposal → selected → pending → in_progress → confirmed/cancelled."""
    await require_trip(session, trip_id, user, MemberRole.editor)
    event = await session.get(TripEvent, event_id)
    if event is None or event.trip_id != trip_id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Event not found")
    try:
        new = BookingStatus(body.get("status", ""))
    except ValueError as exc:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "Invalid status") from exc
    if new == BookingStatus.confirmed and not (event.booking_id or body.get("confirmation_code")):
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY,
                            "A confirmed item needs a booking or a confirmation code — an opened checkout is not a booking.")
    event.status = new
    event.version += 1
    if body.get("confirmation_code"):
        event.notes = f"{event.notes or ''}\nConfirmation: {body['confirmation_code']}".strip()
    audit(session, trip_id, user.id, "event", event_id, "status", {"status": new.value})
    await session.commit()
    return row_to_dict(event)
