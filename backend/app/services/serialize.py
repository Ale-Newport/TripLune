"""Turn ORM rows into JSON-safe dicts (UUIDs/decimals/dates as strings) for API responses and snapshots."""

from __future__ import annotations

import enum
import uuid
from datetime import date, datetime
from decimal import Decimal
from typing import Any

from sqlalchemy import inspect

HIDDEN = {"field_versions"}


def jsonable(value: Any) -> Any:
    if isinstance(value, uuid.UUID):
        return str(value)
    if isinstance(value, Decimal):
        return float(value) if value == value.to_integral_value() or abs(value) < 10**12 else str(value)
    if isinstance(value, datetime):
        return value.isoformat()
    if isinstance(value, date):
        return value.isoformat()
    if isinstance(value, enum.Enum):
        return value.value
    if isinstance(value, dict):
        return {k: jsonable(v) for k, v in value.items()}
    if isinstance(value, list | tuple):
        return [jsonable(v) for v in value]
    return value


def row_to_dict(row: Any, *, include: set[str] | None = None, exclude: set[str] = HIDDEN) -> dict[str, Any]:
    mapper = inspect(row).mapper
    out: dict[str, Any] = {}
    for column in mapper.column_attrs:
        key = column.key
        if key in exclude or (include is not None and key not in include):
            continue
        out[key] = jsonable(getattr(row, key))
    return out
