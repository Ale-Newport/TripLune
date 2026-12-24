"""Field-level optimistic merge.

Every versioned row has ``version`` and ``field_versions`` ({field: version at which it last changed}). A client sends
a patch with the ``base_version`` it last saw. Each field is applied unless someone else changed that same field after
``base_version`` *and* to a different value; those fields are returned as conflicts with the server's value, so the
client can show "Ana changed this to … — keep theirs / use mine". Edits to different fields of the same item merge
cleanly, which is what makes simultaneous group editing pleasant.
"""

from __future__ import annotations

import uuid
from dataclasses import dataclass, field
from datetime import date, datetime
from decimal import Decimal, InvalidOperation
from typing import Any

from sqlalchemy import Date, DateTime, Numeric, inspect
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import AuditEntry, Booking, Document, EventKind, Expense, Offer, Stop, Traveler, Trip, TripEvent, User
from app.services.serialize import jsonable

EDITABLE: dict[type, set[str]] = {
    Trip: {
        "title", "status", "kind", "start_date", "end_date", "flexible_dates", "origin", "return_to", "budget_total",
        "budget_by_category", "currency", "pace", "cover", "notes", "variant_label", "variant_of",
    },
    Stop: {"position", "name", "country_code", "lat", "lon", "timezone", "arrive_date", "depart_date", "image"},
    Traveler: {"name", "emoji", "is_child", "origin", "arrive_date", "depart_date", "user_id"},
    TripEvent: {
        "stop_id", "kind", "title", "description", "start_at", "end_at", "timezone", "all_day", "duration_minutes",
        "location", "end_location", "price_amount", "price_currency", "status", "priority", "flexibility", "indoor",
        "links", "notes", "participant_ids", "alternatives", "transport_to_next", "images", "offer_id", "booking_id",
        "confirmation_code",
    },
    Booking: {
        "category", "provider", "title", "confirmation_code", "status", "start_at", "end_at", "price_amount",
        "price_currency", "details", "traveler_names", "manage_url",
    },
    Expense: {
        "title", "category", "amount", "currency", "fx_rate_to_trip", "paid_by", "split", "spent_on", "event_id",
        "receipt_document_id", "is_settlement",
    },
}

ENTITY_TYPES: dict[str, type] = {
    "trip": Trip,
    "stop": Stop,
    "traveler": Traveler,
    "event": TripEvent,
    "booking": Booking,
    "expense": Expense,
}


class PatchError(ValueError):
    pass


@dataclass
class MergeResult:
    applied: dict[str, Any] = field(default_factory=dict)
    conflicts: list[dict[str, Any]] = field(default_factory=list)

    @property
    def changed(self) -> bool:
        return bool(self.applied)


def _coerce(model: type, name: str, value: Any) -> Any:
    """Parse JSON values into the column's Python type, rejecting nonsense early."""
    if value is None:
        return None
    column = inspect(model).columns.get(name)
    if column is None:
        raise PatchError(f"Unknown field {name}")
    ctype = column.type
    try:
        if isinstance(ctype, DateTime):
            parsed = datetime.fromisoformat(value) if isinstance(value, str) else value
            if parsed.tzinfo is None:
                raise PatchError(f"{name} must include a UTC offset")
            return parsed
        if isinstance(ctype, Date):
            return date.fromisoformat(value) if isinstance(value, str) else value
        if isinstance(ctype, Numeric):
            return Decimal(str(value))
        if name.endswith("_id") or name in {"paid_by", "user_id", "variant_of"}:
            return uuid.UUID(str(value))
        if name == "kind" and model is TripEvent:
            return EventKind(value)
        python_type = getattr(ctype, "python_type", None) if not hasattr(ctype, "enums") else None
        if python_type in (int, float, bool, str) and not isinstance(value, python_type):
            if python_type is float and isinstance(value, int):
                return float(value)
            raise PatchError(f"{name} must be {python_type.__name__}")
    except (ValueError, TypeError, InvalidOperation) as exc:
        raise PatchError(f"Invalid value for {name}: {exc}") from exc
    if hasattr(ctype, "enums") and ctype.enums and value not in ctype.enums:  # type: ignore[attr-defined]
        raise PatchError(f"{name} must be one of {sorted(ctype.enums)}")  # type: ignore[attr-defined]
    if isinstance(value, str) and getattr(ctype, "length", None) and len(value) > ctype.length:  # type: ignore[attr-defined]
        raise PatchError(f"{name} is longer than {ctype.length} characters")  # type: ignore[attr-defined]
    return value


def _same(a: Any, b: Any) -> bool:
    return jsonable(a) == jsonable(b)


def merge_patch(entity: Any, patch: dict[str, Any], base_version: int | None, actor_id: uuid.UUID | None) -> MergeResult:
    model = type(entity)
    allowed = EDITABLE[model]
    unknown = set(patch) - allowed
    if unknown:
        raise PatchError(f"Fields not editable: {sorted(unknown)}")
    result = MergeResult()
    versions = dict(entity.field_versions or {})
    next_version = (entity.version or 1) + 1
    for name, raw in patch.items():
        value = _coerce(model, name, raw)
        current = getattr(entity, name)
        if _same(current, value):
            continue
        if base_version is not None and versions.get(name, 0) > base_version:
            result.conflicts.append({"field": name, "server_value": jsonable(current), "your_value": jsonable(value)})
            continue
        setattr(entity, name, value)
        versions[name] = next_version
        result.applied[name] = jsonable(value)
    if result.changed:
        entity.version = next_version
        entity.field_versions = versions
        entity.updated_by = actor_id
    return result


def audit(
    session: AsyncSession,
    trip_id: uuid.UUID,
    actor_id: uuid.UUID | None,
    entity: str,
    entity_id: uuid.UUID | None,
    action: str,
    changes: dict[str, Any] | None = None,
    actor_kind: str = "user",
) -> None:
    session.add(
        AuditEntry(
            trip_id=trip_id,
            actor_id=actor_id,
            actor_kind=actor_kind,
            entity=entity,
            entity_id=entity_id,
            action=action,
            changes=jsonable(changes or {}),
        )
    )


def create_entity(model: type, values: dict[str, Any], **fixed: Any) -> Any:
    allowed = EDITABLE[model]
    unknown = set(values) - allowed - {"id"}
    if unknown:
        raise PatchError(f"Fields not editable: {sorted(unknown)}")
    kwargs = {k: _coerce(model, k, v) for k, v in values.items() if k != "id"}
    if "id" in values and values["id"]:
        kwargs["id"] = uuid.UUID(str(values["id"]))
    kwargs.update(fixed)
    kwargs.setdefault("version", 1)
    kwargs["field_versions"] = {k: 1 for k in values if k != "id"}
    return model(**kwargs)


FK_FIELDS: dict[str, type] = {
    "offer_id": Offer, "booking_id": Booking, "stop_id": Stop, "paid_by": Traveler, "event_id": TripEvent,
    "receipt_document_id": Document, "user_id": User, "variant_of": Trip,
}


async def drop_invalid_refs(session: AsyncSession, fields: dict[str, Any], trip_id: uuid.UUID | None = None) -> list[str]:
    """Remove references to rows that don't exist (or belong to another trip) so one stale id can't fail a batch."""
    dropped = []
    for name, model in FK_FIELDS.items():
        raw = fields.get(name)
        if raw is None:
            continue
        try:
            row = await session.get(model, uuid.UUID(str(raw)))
        except ValueError:
            row = None
        owner_trip = getattr(row, "trip_id", None) if row is not None else None
        if row is None or (trip_id is not None and owner_trip is not None and owner_trip != trip_id and model is not Offer):
            fields.pop(name)
            dropped.append(name)
    return dropped
