"""Durable, ordered job events. Clients stream them over SSE and can resume after reconnecting (``after=seq``)."""

from __future__ import annotations

import asyncio
import json
import uuid
from collections.abc import AsyncIterator
from typing import Any

from sqlalchemy import func, select

from app.db import sessionmaker
from app.models import AgentJob, AgentJobEvent, JobStatus
from app.services.serialize import jsonable

TERMINAL = {JobStatus.succeeded, JobStatus.partial, JobStatus.failed, JobStatus.cancelled}


class JobEmitter:
    def __init__(self, job_id: uuid.UUID, start_seq: int = 0):
        self.job_id = job_id
        self.seq = start_seq
        self._lock = asyncio.Lock()

    @classmethod
    async def for_job(cls, job_id: uuid.UUID) -> JobEmitter:
        async with sessionmaker()() as session:
            last = (await session.execute(select(func.max(AgentJobEvent.seq)).where(AgentJobEvent.job_id == job_id))).scalar()
        return cls(job_id, last or 0)

    async def __call__(self, type_: str, payload: dict[str, Any]) -> None:
        async with self._lock:
            self.seq += 1
            async with sessionmaker()() as session:
                session.add(AgentJobEvent(job_id=self.job_id, seq=self.seq, type=type_, payload=jsonable(payload)))
                if type_ == "progress" and "progress" in payload:
                    job = await session.get(AgentJob, self.job_id)
                    if job:
                        job.progress = float(payload["progress"])
                await session.commit()


async def stream(job_id: uuid.UUID, after: int = 0, *, poll: float = 0.35, heartbeat: float = 15.0) -> AsyncIterator[str]:
    """Server-Sent Events: replay stored events after ``after`` then follow live until the job ends."""
    last = after
    idle = 0.0
    delay = poll
    while True:
        async with sessionmaker()() as session:
            rows = (
                await session.execute(
                    select(AgentJobEvent).where(AgentJobEvent.job_id == job_id, AgentJobEvent.seq > last)
                    .order_by(AgentJobEvent.seq).limit(200)
                )
            ).scalars().all()
            job = await session.get(AgentJob, job_id)
        for row in rows:
            last = row.seq
            data = json.dumps({"seq": row.seq, "type": row.type, "payload": row.payload, "at": row.at.isoformat()},
                              ensure_ascii=False)
            yield f"id: {row.seq}\nevent: {row.type}\ndata: {data}\n\n"
        if rows:
            idle = 0.0
            delay = poll
            continue
        if job is None or job.status in TERMINAL:
            yield f"event: end\ndata: {json.dumps({'status': job.status.value if job else 'missing'})}\n\n"
            return
        await asyncio.sleep(delay)
        idle += delay
        delay = min(delay * 1.5, 2.0)  # quiet job (waiting on a slow provider): query the database less often
        if idle >= heartbeat:
            idle = 0.0
            yield ": keep-alive\n\n"
