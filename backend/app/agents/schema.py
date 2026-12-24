"""Helpers to write strict JSON schemas (OpenAI strict mode: every property required, optional ones nullable)."""

from __future__ import annotations

from typing import Any


def nullable(schema: dict[str, Any]) -> dict[str, Any]:
    schema = dict(schema)
    t = schema.get("type")
    if isinstance(t, str):
        schema["type"] = [t, "null"]
    elif isinstance(t, list) and "null" not in t:
        schema["type"] = [*t, "null"]
    if "enum" in schema and None not in schema["enum"]:
        schema["enum"] = [*schema["enum"], None]
    return schema


def obj(props: dict[str, dict[str, Any]], optional: set[str] | frozenset[str] = frozenset(), description: str | None = None) -> dict[str, Any]:
    out: dict[str, Any] = {
        "type": "object",
        "properties": {k: (nullable(v) if k in optional else v) for k, v in props.items()},
        "required": list(props),
        "additionalProperties": False,
    }
    if description:
        out["description"] = description
    return out


def string(description: str | None = None, **extra: Any) -> dict[str, Any]:
    out: dict[str, Any] = {"type": "string", **extra}
    if description:
        out["description"] = description
    return out


def integer(description: str | None = None, **extra: Any) -> dict[str, Any]:
    out: dict[str, Any] = {"type": "integer", **extra}
    if description:
        out["description"] = description
    return out


def number(description: str | None = None) -> dict[str, Any]:
    out: dict[str, Any] = {"type": "number"}
    if description:
        out["description"] = description
    return out


def boolean(description: str | None = None) -> dict[str, Any]:
    out: dict[str, Any] = {"type": "boolean"}
    if description:
        out["description"] = description
    return out


def enum(values: list[str], description: str | None = None) -> dict[str, Any]:
    out: dict[str, Any] = {"type": "string", "enum": values}
    if description:
        out["description"] = description
    return out


def array(items: dict[str, Any], description: str | None = None, **extra: Any) -> dict[str, Any]:
    out: dict[str, Any] = {"type": "array", "items": items, **extra}
    if description:
        out["description"] = description
    return out


DATE = string("ISO date YYYY-MM-DD")
DATETIME = string("ISO 8601 date-time with UTC offset")
