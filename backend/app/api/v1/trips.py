"""Trips and their itinerary entities, field-level merge sync, versions (A/B variants, snapshots), validation and money."""

from __future__ import annotations

import uuid
from datetime import UTC, datetime, timedelta
from decimal import Decimal
from typing import Any, Literal

from fastapi import APIRouter, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy import select

from app.models import (
    AuditEntry,
    Booking,
    Expense,
    MemberRole,
    Stop,
    Traveler,
    Trip,
    TripEvent,
    TripMember,
    TripSnapshot,
)
from app.providers import fx
from app.providers.base import ProviderError
from app.security.auth import CurrentUser, DBSession
from app.services import itinerary, money
from app.services.access import require_trip, trip_ids_for
from app.services.serialize import jsonable, row_to_dict
from app.services.sync import ENTITY_TYPES, PatchError, audit, create_entity, drop_invalid_refs, merge_patch

router = APIRouter(tags=["trips"])
# Generic /trips/{id}/{entity} routes live on their own router, included last so specific paths win.
child_router = APIRouter(tags=["trips"])

CHILDREN = {"stop": Stop, "traveler": Traveler, "event": TripEvent, "booking": Booking, "expense": Expense}


class TripCreate(BaseModel):
    id: uuid.UUID | None = None
    title: str = Field(min_length=1, max_length=200)
    fields: dict[str, Any] = {}


class Patch(BaseModel):
    base_version: int | None = None
    fields: dict[str, Any]


class EntityCreate(BaseModel):
    id: uuid.UUID | None = None
    fields: dict[str, Any]


class SyncChange(BaseModel):
    entity: Literal["trip", "stop", "traveler", "event", "booking", "expense"]
    id: uuid.UUID
    trip_id: uuid.UUID
    op: Literal["upsert", "delete"]
    base_version: int | None = None
    fields: dict[str, Any] = {}


class SyncBody(BaseModel):
    since: datetime | None = None
    changes: list[SyncChange] = Field(default=[], max_length=500)


async def trip_bundle(session: DBSession, trip: Trip, role: MemberRole | None = None) -> dict[str, Any]:
    async def rows(model: type) -> list[dict[str, Any]]:
        q = select(model).where(model.trip_id == trip.id, model.deleted.is_(False))  # type: ignore[attr-defined]
        return [row_to_dict(r) for r in (await session.execute(q)).scalars()]

    members = (await session.execute(select(TripMember).where(TripMember.trip_id == trip.id))).scalars().all()
    from app.models import User

    users = {u.id: u for u in (await session.execute(select(User).where(User.id.in_([m.user_id for m in members])))).scalars()}
    return {
        "trip": {**row_to_dict(trip), "role": role.value if role else None},
        "stops": sorted(await rows(Stop), key=lambda s: s["position"]),
        "travelers": await rows(Traveler),
        "events": sorted(await rows(TripEvent), key=lambda e: e["start_at"] or "9999"),
        "bookings": await rows(Booking),
        "expenses": await rows(Expense),
        "members": [{"user_id": str(m.user_id), "role": m.role.value, "display_name": users[m.user_id].display_name
                     if m.user_id in users else "?", "avatar_emoji": users[m.user_id].avatar_emoji if m.user_id in users else None}
                    for m in members],
    }


@router.get("/trips")
async def list_trips(user: CurrentUser, session: DBSession) -> list[dict[str, Any]]:
    ids = await trip_ids_for(session, user.id)
    if not ids:
        return []
    trips = (await session.execute(select(Trip).where(Trip.id.in_(ids), Trip.deleted.is_(False))
                                   .order_by(Trip.start_date.nulls_last()))).scalars().all()
    return [{**row_to_dict(t), "stops": [s.name for s in t.stops if not s.deleted], "member_count": len(t.members)} for t in trips]


@router.post("/trips", status_code=201)
async def create_trip(body: TripCreate, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    if body.id and await session.get(Trip, body.id):
        raise HTTPException(status.HTTP_409_CONFLICT, "Trip id already exists")
    try:
        trip = create_entity(Trip, {**body.fields, "title": body.title, **({"id": str(body.id)} if body.id else {})},
                             owner_id=user.id, updated_by=user.id)
    except PatchError as exc:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, str(exc)) from exc
    session.add(trip)
    await session.flush()
    session.add(TripMember(trip_id=trip.id, user_id=user.id, role=MemberRole.owner))
    session.add(Traveler(trip_id=trip.id, user_id=user.id, name=user.display_name, field_versions={}))
    audit(session, trip.id, user.id, "trip", trip.id, "create", {"title": trip.title})
    await session.commit()
    await session.refresh(trip)
    return await trip_bundle(session, trip, MemberRole.owner)


@router.get("/trips/{trip_id}")
async def get_trip(trip_id: uuid.UUID, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    trip, role = await require_trip(session, trip_id, user)
    return await trip_bundle(session, trip, role)


@router.patch("/trips/{trip_id}")
async def patch_trip(trip_id: uuid.UUID, body: Patch, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    trip, _ = await require_trip(session, trip_id, user, MemberRole.editor)
    try:
        result = merge_patch(trip, body.fields, body.base_version, user.id)
    except PatchError as exc:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, str(exc)) from exc
    if result.changed:
        audit(session, trip.id, user.id, "trip", trip.id, "update", result.applied)
    await session.commit()
    return {"entity": row_to_dict(trip), "applied": result.applied, "conflicts": result.conflicts}


@router.delete("/trips/{trip_id}", status_code=204)
async def delete_trip(trip_id: uuid.UUID, user: CurrentUser, session: DBSession) -> None:
    trip, _ = await require_trip(session, trip_id, user, MemberRole.owner)
    trip.deleted = True
    trip.version += 1
    audit(session, trip.id, user.id, "trip", trip.id, "delete")
    await session.commit()


@child_router.post("/trips/{trip_id}/{entity}", status_code=201)
async def create_child(trip_id: uuid.UUID, entity: str, body: EntityCreate, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    model = CHILDREN.get(entity)
    if model is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Unknown entity")
    await require_trip(session, trip_id, user, MemberRole.editor)
    if body.id and await session.get(model, body.id):
        raise HTTPException(status.HTTP_409_CONFLICT, "Id already exists")
    extra: dict[str, Any] = {"trip_id": trip_id, "updated_by": user.id}
    if model is TripEvent:
        extra["created_by"] = user.id
    if model is Expense and "amount" not in body.fields:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "amount is required")
    if model is Expense and "currency" not in body.fields:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "currency is required")
    if model in (Stop, Traveler, Booking) and not (body.fields.get("name") or body.fields.get("title")):
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "name/title is required")
    await drop_invalid_refs(session, body.fields, trip_id)
    try:
        row = create_entity(model, {**body.fields, **({"id": str(body.id)} if body.id else {})}, **extra)
    except PatchError as exc:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, str(exc)) from exc
    session.add(row)
    await session.flush()
    audit(session, trip_id, user.id, entity, row.id, "create", body.fields)
    await session.commit()
    return row_to_dict(row)


@child_router.patch("/trips/{trip_id}/{entity}/{entity_id}")
async def patch_child(trip_id: uuid.UUID, entity: str, entity_id: uuid.UUID, body: Patch, user: CurrentUser,
                      session: DBSession) -> dict[str, Any]:
    model = CHILDREN.get(entity)
    if model is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Unknown entity")
    await require_trip(session, trip_id, user, MemberRole.editor)
    row = await session.get(model, entity_id)
    if row is None or row.trip_id != trip_id or row.deleted:
        raise HTTPException(status.HTTP_404_NOT_FOUND, f"{entity} not found")
    await drop_invalid_refs(session, body.fields, trip_id)
    try:
        result = merge_patch(row, body.fields, body.base_version, user.id)
    except PatchError as exc:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, str(exc)) from exc
    if result.changed:
        audit(session, trip_id, user.id, entity, row.id, "update", result.applied)
    await session.commit()
    return {"entity": row_to_dict(row), "applied": result.applied, "conflicts": result.conflicts}


@child_router.delete("/trips/{trip_id}/{entity}/{entity_id}", status_code=204)
async def delete_child(trip_id: uuid.UUID, entity: str, entity_id: uuid.UUID, user: CurrentUser, session: DBSession) -> None:
    model = CHILDREN.get(entity)
    if model is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Unknown entity")
    await require_trip(session, trip_id, user, MemberRole.editor)
    row = await session.get(model, entity_id)
    if row is None or row.trip_id != trip_id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, f"{entity} not found")
    row.deleted = True
    row.version += 1
    row.updated_by = user.id
    audit(session, trip_id, user.id, entity, row.id, "delete")
    await session.commit()


@router.post("/sync")
async def sync(body: SyncBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    """Push local changes (outbox) and pull everything changed on the server since ``since``.

    Per change: ``applied`` fields, ``conflicts`` (someone else changed the same field — server value kept), or an
    ``error``. The cursor overlaps by a few seconds so late commits are never missed; clients dedupe by version.
    """
    results = []
    allowed = set(await trip_ids_for(session, user.id))
    roles: dict[uuid.UUID, MemberRole] = {}
    for change in body.changes:
        model = ENTITY_TYPES[change.entity]
        try:
            if change.entity == "trip" and change.op == "upsert" and change.id not in allowed:
                if await session.get(Trip, change.id):
                    raise PatchError("Trip not accessible")
                trip = create_entity(Trip, {**change.fields, "id": str(change.id)}, owner_id=user.id, updated_by=user.id)
                session.add(trip)
                await session.flush()
                session.add(TripMember(trip_id=trip.id, user_id=user.id, role=MemberRole.owner))
                allowed.add(trip.id)
                roles[trip.id] = MemberRole.owner
                results.append({"id": str(change.id), "status": "created", "version": trip.version})
                continue
            if change.trip_id not in allowed:
                raise PatchError("Trip not accessible")
            if change.trip_id not in roles:
                _, roles[change.trip_id] = await require_trip(session, change.trip_id, user)
            if roles[change.trip_id] == MemberRole.viewer:
                raise PatchError("Viewers can't edit this trip")
            ignored = await drop_invalid_refs(session, change.fields, change.trip_id)
            row = await session.get(model, change.id)
            if change.op == "delete":
                if row is not None and not row.deleted:
                    if change.entity == "trip" and roles[change.trip_id] != MemberRole.owner:
                        raise PatchError("Only the owner can delete the trip")
                    row.deleted = True
                    row.version += 1
                    row.updated_by = user.id
                    audit(session, change.trip_id, user.id, change.entity, change.id, "delete")
                results.append({"id": str(change.id), "status": "deleted"})
                continue
            if row is None:
                extra: dict[str, Any] = {"updated_by": user.id}
                if model is not Trip:
                    extra["trip_id"] = change.trip_id
                row = create_entity(model, {**change.fields, "id": str(change.id)}, **extra)
                session.add(row)
                await session.flush()
                audit(session, change.trip_id, user.id, change.entity, row.id, "create", change.fields)
                results.append({"id": str(change.id), "status": "created", "version": row.version})
                continue
            if model is not Trip and row.trip_id != change.trip_id:
                raise PatchError("Entity belongs to another trip")
            merge = merge_patch(row, change.fields, change.base_version, user.id)
            if merge.changed:
                audit(session, change.trip_id, user.id, change.entity, row.id, "update", merge.applied)
            results.append({"id": str(change.id), "status": "conflict" if merge.conflicts else "applied",
                            "applied": merge.applied, "conflicts": merge.conflicts, "version": row.version,
                            "ignored_refs": ignored})
        except PatchError as exc:
            results.append({"id": str(change.id), "status": "error", "error": str(exc)})
    await session.commit()

    now = datetime.now(UTC)
    since = (body.since - timedelta(seconds=5)) if body.since else None
    pulled: dict[str, list[dict[str, Any]]] = {}
    if allowed:
        for name, model in ENTITY_TYPES.items():
            col = model.id if model is Trip else model.trip_id  # type: ignore[attr-defined]
            q = select(model).where(col.in_(allowed))
            if since:
                q = q.where(model.updated_at >= since)  # type: ignore[attr-defined]
            pulled[name] = [row_to_dict(r) | {"field_versions": r.field_versions} for r in (await session.execute(q)).scalars()]
    return {"results": results, "changes": pulled, "cursor": now.isoformat()}


# --- Versions ---------------------------------------------------------------------------------------------------------------


class SnapshotBody(BaseModel):
    label: str = Field(default="Saved version", max_length=120)


@router.get("/trips/{trip_id}/snapshots")
async def list_snapshots(trip_id: uuid.UUID, user: CurrentUser, session: DBSession) -> list[dict[str, Any]]:
    await require_trip(session, trip_id, user)
    rows = (await session.execute(select(TripSnapshot).where(TripSnapshot.trip_id == trip_id)
                                  .order_by(TripSnapshot.created_at.desc()))).scalars().all()
    return [row_to_dict(r, exclude={"data"}) for r in rows]


@router.post("/trips/{trip_id}/snapshots", status_code=201)
async def create_snapshot(trip_id: uuid.UUID, body: SnapshotBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    trip, role = await require_trip(session, trip_id, user, MemberRole.editor)
    bundle = await trip_bundle(session, trip, role)
    snap = TripSnapshot(trip_id=trip_id, label=body.label, data=jsonable(bundle), created_by=user.id)
    session.add(snap)
    await session.commit()
    return row_to_dict(snap, exclude={"data"})


@router.post("/trips/{trip_id}/snapshots/{snapshot_id}/restore")
async def restore_snapshot(trip_id: uuid.UUID, snapshot_id: uuid.UUID, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    trip, role = await require_trip(session, trip_id, user, MemberRole.editor)
    snap = await session.get(TripSnapshot, snapshot_id)
    if snap is None or snap.trip_id != trip_id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Version not found")
    # Save the current state first so a restore can itself be undone.
    session.add(TripSnapshot(trip_id=trip_id, label=f"Before restoring “{snap.label}”",
                             data=jsonable(await trip_bundle(session, trip, role)), created_by=user.id))
    data = snap.data
    merge_patch(trip, {k: data["trip"][k] for k in ("title", "start_date", "end_date", "pace", "budget_total", "currency", "notes")
                       if k in data["trip"]}, None, user.id)
    for key, model in (("stops", Stop), ("events", TripEvent)):
        keep = {d["id"] for d in data[key]}
        current = (await session.execute(select(model).where(model.trip_id == trip_id))).scalars().all()  # type: ignore[attr-defined]
        for row in current:
            if str(row.id) not in keep and not row.deleted:
                row.deleted = True
                row.version += 1
        for d in data[key]:
            row = await session.get(model, uuid.UUID(d["id"]))
            from app.services.sync import EDITABLE

            fields = {k: v for k, v in d.items() if k in EDITABLE[model]}
            if row is None:
                session.add(create_entity(model, {**fields, "id": d["id"]}, trip_id=trip_id, updated_by=user.id))
            else:
                row.deleted = False
                merge_patch(row, fields, None, user.id)
    audit(session, trip_id, user.id, "trip", trip_id, "restore", {"snapshot": str(snapshot_id)})
    await session.commit()
    return await trip_bundle(session, trip, role)


class VariantBody(BaseModel):
    label: str = Field(default="Plan B", max_length=40)


@router.post("/trips/{trip_id}/variants", status_code=201)
async def create_variant(trip_id: uuid.UUID, body: VariantBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    """Duplicate a trip as an A/B alternative that can be edited and compared independently."""
    trip, role = await require_trip(session, trip_id, user, MemberRole.editor)
    from app.services.sync import EDITABLE

    copy = create_entity(Trip, {k: jsonable(getattr(trip, k)) for k in EDITABLE[Trip] if getattr(trip, k) is not None},
                         owner_id=user.id, updated_by=user.id)
    copy.variant_of = trip.variant_of or trip.id
    copy.variant_label = body.label
    copy.title = f"{trip.title} · {body.label}"
    session.add(copy)
    await session.flush()
    session.add(TripMember(trip_id=copy.id, user_id=user.id, role=MemberRole.owner))
    stop_map: dict[uuid.UUID, uuid.UUID] = {}
    for model in (Stop, Traveler, TripEvent):
        rows = (await session.execute(select(model).where(model.trip_id == trip_id, model.deleted.is_(False)))).scalars().all()  # type: ignore[attr-defined]
        for r in rows:
            fields = {k: jsonable(getattr(r, k)) for k in EDITABLE[model] if getattr(r, k) is not None}
            if model is TripEvent:
                fields.pop("booking_id", None)
                if fields.get("stop_id"):
                    fields["stop_id"] = str(stop_map.get(uuid.UUID(fields["stop_id"]), fields["stop_id"]))
            new = create_entity(model, fields, trip_id=copy.id, updated_by=user.id)
            session.add(new)
            await session.flush()
            if model is Stop:
                stop_map[r.id] = new.id
    audit(session, copy.id, user.id, "trip", copy.id, "create", {"variant_of": str(trip.id)})
    await session.commit()
    await session.refresh(copy)
    return await trip_bundle(session, copy, MemberRole.owner)


# --- Validation, money, history -------------------------------------------------------------------------------------------


@router.get("/trips/{trip_id}/conflicts")
async def conflicts(trip_id: uuid.UUID, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    trip, _ = await require_trip(session, trip_id, user)
    events = (await session.execute(select(TripEvent).where(TripEvent.trip_id == trip_id, TripEvent.deleted.is_(False)))).scalars().all()
    return {"conflicts": itinerary.detect_conflicts([row_to_dict(e) for e in events], pace=trip.pace or "balanced")}


async def _to_trip_currency(rows: list[dict[str, Any]], amount_key: str, ccy_key: str, trip_ccy: str, out_key: str) -> None:
    rates: dict[str, Decimal] = {}
    for r in rows:
        if r.get(amount_key) is None:
            continue
        ccy = (r.get(ccy_key) or trip_ccy).upper()
        if ccy == trip_ccy:
            r[out_key] = r[amount_key]
            continue
        if r.get("fx_rate_to_trip"):
            r[out_key] = float(Decimal(str(r[amount_key])) * Decimal(str(r["fx_rate_to_trip"])))
            continue
        try:
            if ccy not in rates:
                rates[ccy] = (await fx.rates(ccy))["rates"].get(trip_ccy)
            if rates[ccy]:
                r[out_key] = float(Decimal(str(r[amount_key])) * rates[ccy])
        except ProviderError:
            pass


@router.get("/trips/{trip_id}/budget")
async def budget(trip_id: uuid.UUID, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    trip, _ = await require_trip(session, trip_id, user)
    events = [row_to_dict(e) for e in (await session.execute(select(TripEvent).where(TripEvent.trip_id == trip_id, TripEvent.deleted.is_(False)))).scalars()]
    expenses = [row_to_dict(e) for e in (await session.execute(select(Expense).where(Expense.trip_id == trip_id, Expense.deleted.is_(False)))).scalars()]
    await _to_trip_currency(events, "price_amount", "price_currency", trip.currency, "price_trip")
    await _to_trip_currency(expenses, "amount", "currency", trip.currency, "amount_trip")
    expenses = [e for e in expenses if e.get("amount_trip") is not None]
    return money.budget_summary(budget_total=trip.budget_total, budget_by_category=trip.budget_by_category,
                                events=events, expenses=expenses, currency=trip.currency)


@router.get("/trips/{trip_id}/balances")
async def balances(trip_id: uuid.UUID, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    trip, _ = await require_trip(session, trip_id, user)
    travelers = (await session.execute(select(Traveler).where(Traveler.trip_id == trip_id, Traveler.deleted.is_(False)))).scalars().all()
    expenses = [row_to_dict(e) for e in (await session.execute(select(Expense).where(Expense.trip_id == trip_id, Expense.deleted.is_(False)))).scalars()]
    await _to_trip_currency(expenses, "amount", "currency", trip.currency, "amount_trip")
    usable = [e for e in expenses if e.get("amount_trip") is not None]
    ids = [str(t.id) for t in travelers]
    bal = money.balances(usable, ids)
    names = {str(t.id): t.name for t in travelers}
    return {
        "currency": trip.currency,
        "balances": [{"traveler_id": k, "name": names.get(k), "balance": float(v)} for k, v in bal.items()],
        "settle_up": [{**s, "from_name": names.get(s["from"]), "to_name": names.get(s["to"])} for s in money.settle(bal)],
        "skipped_unconverted": len(expenses) - len(usable),
        "note": "Suggestions only — TripLune never transfers money.",
    }


@router.get("/trips/{trip_id}/audit")
async def audit_log(trip_id: uuid.UUID, user: CurrentUser, session: DBSession, limit: int = 100) -> list[dict[str, Any]]:
    await require_trip(session, trip_id, user)
    rows = (await session.execute(select(AuditEntry).where(AuditEntry.trip_id == trip_id)
                                  .order_by(AuditEntry.at.desc()).limit(min(limit, 500)))).scalars().all()
    from app.models import User

    users = {u.id: u.display_name for u in (await session.execute(select(User).where(User.id.in_({r.actor_id for r in rows if r.actor_id})))).scalars()}
    return [{**row_to_dict(r), "actor_name": users.get(r.actor_id) if r.actor_id else None} for r in rows]
