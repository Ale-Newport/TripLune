"""Group travel: invites, roles, polls/votes, comments and privacy-filtered share links."""

from __future__ import annotations

import uuid
from datetime import UTC, datetime, timedelta
from typing import Any, Literal

from fastapi import APIRouter, HTTPException, Request, status
from fastapi.responses import HTMLResponse
from pydantic import BaseModel, Field
from sqlalchemy import delete, select

from app.config import get_settings
from app.models import (
    Comment,
    MemberRole,
    Poll,
    ShareLink,
    Stop,
    Traveler,
    Trip,
    TripEvent,
    TripInvite,
    TripMember,
    User,
    Vote,
)
from app.security.auth import CurrentUser, DBSession
from app.security.crypto import new_token, token_hash
from app.services.access import RANK, require_trip
from app.services.serialize import row_to_dict
from app.services.sync import audit

router = APIRouter(tags=["collaboration"])


class InviteBody(BaseModel):
    role: Literal["editor", "viewer"] = "editor"
    expires_in_days: int = Field(default=14, ge=1, le=90)
    max_uses: int = Field(default=10, ge=1, le=50)


@router.post("/trips/{trip_id}/invites", status_code=201)
async def create_invite(trip_id: uuid.UUID, body: InviteBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    await require_trip(session, trip_id, user, MemberRole.editor)
    token = new_token(18)
    invite = TripInvite(trip_id=trip_id, token_hash=token_hash(token), role=MemberRole(body.role), created_by=user.id,
                        expires_at=datetime.now(UTC) + timedelta(days=body.expires_in_days), max_uses=body.max_uses)
    session.add(invite)
    await session.commit()
    return {"id": str(invite.id), "token": token, "url": f"triplune://invite/{token}",
            "web_url": f"{get_settings().api_base_url}/v1/invites/{token}", "role": body.role,
            "expires_at": invite.expires_at.isoformat()}


@router.get("/invites/{token}")
async def preview_invite(token: str, session: DBSession) -> dict[str, Any]:
    invite = (await session.execute(select(TripInvite).where(TripInvite.token_hash == token_hash(token)))).scalar_one_or_none()
    if invite is None or invite.revoked or invite.expires_at < datetime.now(UTC) or invite.uses >= invite.max_uses:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Invite not found or expired")
    trip = await session.get(Trip, invite.trip_id)
    inviter = await session.get(User, invite.created_by)
    return {"trip_title": trip.title if trip else None, "start_date": str(trip.start_date) if trip and trip.start_date else None,
            "invited_by": inviter.display_name if inviter else None, "role": invite.role.value}


@router.post("/invites/{token}/accept")
async def accept_invite(token: str, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    invite = (await session.execute(select(TripInvite).where(TripInvite.token_hash == token_hash(token)))).scalar_one_or_none()
    if invite is None or invite.revoked or invite.expires_at < datetime.now(UTC) or invite.uses >= invite.max_uses:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Invite not found or expired")
    member = await session.get(TripMember, (invite.trip_id, user.id))
    if member is None:
        session.add(TripMember(trip_id=invite.trip_id, user_id=user.id, role=invite.role))
        session.add(Traveler(trip_id=invite.trip_id, user_id=user.id, name=user.display_name, field_versions={}))
        invite.uses += 1
        audit(session, invite.trip_id, user.id, "member", user.id, "join", {"role": invite.role.value})
    await session.commit()
    return {"trip_id": str(invite.trip_id), "role": (member.role if member else invite.role).value}


class RoleBody(BaseModel):
    role: Literal["owner", "editor", "viewer"]


@router.patch("/trips/{trip_id}/members/{member_id}")
async def change_role(trip_id: uuid.UUID, member_id: uuid.UUID, body: RoleBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    trip, _ = await require_trip(session, trip_id, user, MemberRole.owner)
    member = await session.get(TripMember, (trip_id, member_id))
    if member is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Member not found")
    if body.role == "owner":
        me = await session.get(TripMember, (trip_id, user.id))
        assert me is not None
        me.role = MemberRole.editor
        trip.owner_id = member_id
    member.role = MemberRole(body.role)
    audit(session, trip_id, user.id, "member", member_id, "role", {"role": body.role})
    await session.commit()
    return {"user_id": str(member_id), "role": member.role.value}


@router.delete("/trips/{trip_id}/members/{member_id}", status_code=204)
async def remove_member(trip_id: uuid.UUID, member_id: uuid.UUID, user: CurrentUser, session: DBSession) -> None:
    _, role = await require_trip(session, trip_id, user)
    if member_id != user.id and role != MemberRole.owner:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Only the owner can remove others")
    member = await session.get(TripMember, (trip_id, member_id))
    if member is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Member not found")
    if member.role == MemberRole.owner:
        raise HTTPException(status.HTTP_409_CONFLICT, "Transfer ownership before leaving")
    await session.delete(member)
    audit(session, trip_id, user.id, "member", member_id, "leave")
    await session.commit()


# --- Polls ----------------------------------------------------------------------------------------------------------------


class PollOption(BaseModel):
    id: str | None = None
    label: str = Field(min_length=1, max_length=200)
    offer_id: str | None = None
    event_id: str | None = None
    image_url: str | None = None
    detail: str | None = Field(default=None, max_length=300)


class PollBody(BaseModel):
    question: str = Field(min_length=1, max_length=300)
    kind: Literal["destination", "stay", "activity", "date", "generic"] = "generic"
    options: list[PollOption] = Field(min_length=2, max_length=12)
    multiple: bool = False
    closes_at: datetime | None = None


class VoteBody(BaseModel):
    option_ids: list[str] = Field(min_length=0, max_length=12)


async def _poll_view(session: DBSession, poll: Poll, user_id: uuid.UUID) -> dict[str, Any]:
    votes = (await session.execute(select(Vote).where(Vote.poll_id == poll.id))).scalars().all()
    counts: dict[str, int] = {o["id"]: 0 for o in poll.options}
    voters: dict[str, list[str]] = {o["id"]: [] for o in poll.options}
    names = {u.id: u.display_name for u in (await session.execute(select(User).where(User.id.in_([v.user_id for v in votes])))).scalars()}
    mine: list[str] = []
    for v in votes:
        for oid in v.option_ids:
            if oid in counts:
                counts[oid] += 1
                voters[oid].append(names.get(v.user_id, "?"))
        if v.user_id == user_id:
            mine = list(v.option_ids)
    leader = max(counts, key=lambda k: counts[k]) if votes else None
    return {**row_to_dict(poll), "counts": counts, "voters": voters, "my_vote": mine, "total_votes": len(votes),
            "leader": leader, "closed": poll.closed or bool(poll.closes_at and poll.closes_at < datetime.now(UTC))}


@router.get("/trips/{trip_id}/polls")
async def list_polls(trip_id: uuid.UUID, user: CurrentUser, session: DBSession) -> list[dict[str, Any]]:
    await require_trip(session, trip_id, user)
    polls = (await session.execute(select(Poll).where(Poll.trip_id == trip_id).order_by(Poll.created_at.desc()))).scalars().all()
    return [await _poll_view(session, p, user.id) for p in polls]


@router.post("/trips/{trip_id}/polls", status_code=201)
async def create_poll(trip_id: uuid.UUID, body: PollBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    await require_trip(session, trip_id, user, MemberRole.editor)
    options = [{**o.model_dump(), "id": o.id or uuid.uuid4().hex[:8]} for o in body.options]
    poll = Poll(trip_id=trip_id, question=body.question, kind=body.kind, options=options, multiple=body.multiple,
                closes_at=body.closes_at, created_by=user.id)
    session.add(poll)
    await session.flush()
    audit(session, trip_id, user.id, "poll", poll.id, "create", {"question": body.question})
    await session.commit()
    return await _poll_view(session, poll, user.id)


@router.post("/trips/{trip_id}/polls/{poll_id}/vote")
async def vote(trip_id: uuid.UUID, poll_id: uuid.UUID, body: VoteBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    await require_trip(session, trip_id, user)  # viewers may vote
    poll = await session.get(Poll, poll_id)
    if poll is None or poll.trip_id != trip_id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Poll not found")
    if poll.closed or (poll.closes_at and poll.closes_at < datetime.now(UTC)):
        raise HTTPException(status.HTTP_409_CONFLICT, "Poll is closed")
    valid = {o["id"] for o in poll.options}
    if not set(body.option_ids) <= valid:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "Unknown option")
    if not poll.multiple and len(body.option_ids) > 1:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "Only one option allowed")
    existing = await session.get(Vote, (poll_id, user.id))
    if not body.option_ids:
        if existing:
            await session.delete(existing)
    elif existing:
        existing.option_ids = body.option_ids
        existing.at = datetime.now(UTC)
    else:
        session.add(Vote(poll_id=poll_id, user_id=user.id, option_ids=body.option_ids))
    await session.commit()
    return await _poll_view(session, poll, user.id)


@router.post("/trips/{trip_id}/polls/{poll_id}/close")
async def close_poll(trip_id: uuid.UUID, poll_id: uuid.UUID, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    await require_trip(session, trip_id, user, MemberRole.editor)
    poll = await session.get(Poll, poll_id)
    if poll is None or poll.trip_id != trip_id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Poll not found")
    poll.closed = True
    await session.commit()
    return await _poll_view(session, poll, user.id)


# --- Comments ---------------------------------------------------------------------------------------------------------------


class CommentBody(BaseModel):
    body: str = Field(min_length=1, max_length=2000)
    target_type: Literal["trip", "event", "stop", "poll", "booking"] = "trip"
    target_id: uuid.UUID | None = None


@router.get("/trips/{trip_id}/comments")
async def list_comments(trip_id: uuid.UUID, user: CurrentUser, session: DBSession, target_id: uuid.UUID | None = None) -> list[dict[str, Any]]:
    await require_trip(session, trip_id, user)
    q = select(Comment).where(Comment.trip_id == trip_id).order_by(Comment.created_at)
    if target_id:
        q = q.where(Comment.target_id == target_id)
    rows = (await session.execute(q)).scalars().all()
    names = {u.id: (u.display_name, u.avatar_emoji) for u in (await session.execute(select(User).where(User.id.in_({c.author_id for c in rows})))).scalars()}
    return [{**row_to_dict(c), "author_name": names.get(c.author_id, ("?", None))[0],
             "author_emoji": names.get(c.author_id, ("?", None))[1]} for c in rows]


@router.post("/trips/{trip_id}/comments", status_code=201)
async def add_comment(trip_id: uuid.UUID, body: CommentBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    await require_trip(session, trip_id, user)
    comment = Comment(trip_id=trip_id, target_type=body.target_type, target_id=body.target_id, author_id=user.id, body=body.body)
    session.add(comment)
    await session.commit()
    return {**row_to_dict(comment), "author_name": user.display_name, "author_emoji": user.avatar_emoji}


@router.delete("/trips/{trip_id}/comments/{comment_id}", status_code=204)
async def delete_comment(trip_id: uuid.UUID, comment_id: uuid.UUID, user: CurrentUser, session: DBSession) -> None:
    _, role = await require_trip(session, trip_id, user)
    c = await session.get(Comment, comment_id)
    if c is None or c.trip_id != trip_id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Comment not found")
    if c.author_id != user.id and RANK[role] < RANK[MemberRole.owner]:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Not your comment")
    await session.delete(c)
    await session.commit()


# --- Share links ------------------------------------------------------------------------------------------------------------


class ShareBody(BaseModel):
    expires_in_days: int | None = Field(default=30, ge=1, le=365)
    hide_stays: bool = True
    hide_bookings: bool = True
    hide_prices: bool = True
    hide_travelers: bool = True
    location_precision: Literal["exact", "city"] = "city"
    show_photos: bool = False


@router.post("/trips/{trip_id}/share-links", status_code=201)
async def create_share_link(trip_id: uuid.UUID, body: ShareBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    await require_trip(session, trip_id, user, MemberRole.editor)
    token = new_token(18)
    link = ShareLink(trip_id=trip_id, token_hash=token_hash(token), options=body.model_dump(), created_by=user.id,
                     expires_at=datetime.now(UTC) + timedelta(days=body.expires_in_days) if body.expires_in_days else None)
    session.add(link)
    await session.commit()
    return {"id": str(link.id), "token": token, "url": f"{get_settings().api_base_url}/v1/shared/{token}",
            "options": link.options, "expires_at": link.expires_at.isoformat() if link.expires_at else None}


@router.get("/trips/{trip_id}/share-links")
async def list_share_links(trip_id: uuid.UUID, user: CurrentUser, session: DBSession) -> list[dict[str, Any]]:
    await require_trip(session, trip_id, user, MemberRole.editor)
    rows = (await session.execute(select(ShareLink).where(ShareLink.trip_id == trip_id))).scalars().all()
    return [row_to_dict(r, exclude={"token_hash"}) for r in rows]


@router.delete("/trips/{trip_id}/share-links/{link_id}", status_code=204)
async def revoke_share_link(trip_id: uuid.UUID, link_id: uuid.UUID, user: CurrentUser, session: DBSession) -> None:
    await require_trip(session, trip_id, user, MemberRole.editor)
    await session.execute(delete(ShareLink).where(ShareLink.id == link_id, ShareLink.trip_id == trip_id))
    await session.commit()


def _blur(lat: float | None, lon: float | None, precision: str) -> tuple[float | None, float | None]:
    if lat is None or lon is None or precision == "exact":
        return lat, lon
    return round(lat, 1), round(lon, 1)  # ~10 km: city-level only


@router.get("/shared/{token}", tags=["public"])
async def view_shared(token: str, session: DBSession, request: Request) -> Any:
    data = await shared_data(token, session)
    if "text/html" in request.headers.get("accept", ""):
        from app.api.v1.share_page import render

        return HTMLResponse(render(data), headers={"Cache-Control": "private, no-store", "X-Robots-Tag": "noindex"})
    return data


async def shared_data(token: str, session: DBSession) -> dict[str, Any]:
    link = (await session.execute(select(ShareLink).where(ShareLink.token_hash == token_hash(token)))).scalar_one_or_none()
    if link is None or link.revoked or (link.expires_at and link.expires_at < datetime.now(UTC)):
        raise HTTPException(status.HTTP_404_NOT_FOUND, "This link has expired or was revoked")
    trip = await session.get(Trip, link.trip_id)
    if trip is None or trip.deleted:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Trip not available")
    opts = link.options
    stops = (await session.execute(select(Stop).where(Stop.trip_id == trip.id, Stop.deleted.is_(False)).order_by(Stop.position))).scalars().all()
    events = (await session.execute(select(TripEvent).where(TripEvent.trip_id == trip.id, TripEvent.deleted.is_(False))
                                    .order_by(TripEvent.start_at))).scalars().all()
    out_events = []
    for e in events:
        if opts.get("hide_stays") and e.kind.value == "stay":
            continue
        if opts.get("hide_bookings") and e.booking_id:
            continue
        loc = e.location or {}
        lat, lon = _blur(loc.get("lat"), loc.get("lon"), opts.get("location_precision", "city"))
        out_events.append({
            "kind": e.kind.value, "title": e.title, "start_at": e.start_at.isoformat() if e.start_at else None,
            "end_at": e.end_at.isoformat() if e.end_at else None,
            "place": loc.get("name") if opts.get("location_precision") == "exact" else None, "lat": lat, "lon": lon,
            **({} if opts.get("hide_prices") else {"price": float(e.price_amount) if e.price_amount else None,
                                                   "currency": e.price_currency}),
        })
    travelers = [] if opts.get("hide_travelers") else [
        t.name for t in (await session.execute(select(Traveler).where(Traveler.trip_id == trip.id, Traveler.deleted.is_(False)))).scalars()]
    return {
        "title": trip.title, "start_date": str(trip.start_date) if trip.start_date else None,
        "end_date": str(trip.end_date) if trip.end_date else None,
        "cover": trip.cover if opts.get("show_photos") or (trip.cover or {}).get("license") else None,
        "stops": [{"name": s.name, "country_code": s.country_code, "lat": _blur(s.lat, s.lon, "city")[0],
                   "lon": _blur(s.lat, s.lon, "city")[1], "arrive": str(s.arrive_date) if s.arrive_date else None,
                   "depart": str(s.depart_date) if s.depart_date else None} for s in stops],
        "events": out_events, "travelers": travelers,
        "privacy": {k: v for k, v in opts.items() if k.startswith("hide") or k == "location_precision"},
    }
