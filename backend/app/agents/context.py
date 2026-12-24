"""Per-job execution context shared by tools: identity, trip, artifact store and progress events.

Artifacts are the only things the model may reference in its final answer. Every tool result that should be shown to
the user (offers, places, itineraries, forecasts…) is stored under a short ref such as ``offer:3`` or ``place:12``;
the renderer hydrates components from these refs, so the UI never displays numbers the model typed itself.
"""

from __future__ import annotations

import uuid
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field
from typing import Any

from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

Emit = Callable[[str, dict[str, Any]], Awaitable[None]]


async def _noop_emit(_: str, __: dict[str, Any]) -> None:
    return None


@dataclass
class JobContext:
    sessionmaker: async_sessionmaker[AsyncSession]
    user_id: uuid.UUID
    job_id: uuid.UUID | None = None
    trip_id: uuid.UUID | None = None
    currency: str = "EUR"
    language: str = "en"
    profile: dict[str, Any] = field(default_factory=dict)
    emit: Emit = _noop_emit
    artifacts: dict[str, dict[str, Any]] = field(default_factory=dict)
    counters: dict[str, int] = field(default_factory=dict)
    cancelled: Callable[[], Awaitable[bool]] | None = None

    def put(self, kind: str, data: dict[str, Any]) -> str:
        n = self.counters.get(kind, 0) + 1
        self.counters[kind] = n
        ref = f"{kind}:{n}"
        self.artifacts[ref] = {**data, "kind": kind}  # artifact kind always wins over a data field
        return ref

    def get(self, ref: str) -> dict[str, Any] | None:
        return self.artifacts.get(ref)

    def refs(self, kind: str) -> list[str]:
        return [r for r, a in self.artifacts.items() if a["kind"] == kind]
