"""Jobs left behind by a worker or server that stopped mid-run are put back in the queue, not lost."""

from __future__ import annotations

from datetime import UTC, datetime, timedelta

import pytest

from app.db import sessionmaker
from app.jobs import runner
from app.models import AgentJob, JobStatus, User


@pytest.mark.asyncio
async def test_stale_running_and_orphaned_queued_jobs_are_requeued(monkeypatch, uid):
    queued: list[str] = []

    async def fake_enqueue(job_id, *, attempt=None):
        queued.append(str(job_id))

    monkeypatch.setattr(runner, "enqueue", fake_enqueue)
    now = datetime.now(UTC)
    async with sessionmaker()() as session:
        user = User(apple_sub=None, dev_handle=f"rec{uid()}", display_name="Recovery")
        session.add(user)
        await session.flush()
        stale = AgentJob(user_id=user.id, kind="trip_search", status=JobStatus.running, request={})
        busy = AgentJob(user_id=user.id, kind="trip_search", status=JobStatus.running, request={})
        orphan = AgentJob(user_id=user.id, kind="assistant", status=JobStatus.queued, request={})
        fresh = AgentJob(user_id=user.id, kind="assistant", status=JobStatus.queued, request={})
        done = AgentJob(user_id=user.id, kind="assistant", status=JobStatus.succeeded, request={})
        session.add_all([stale, busy, orphan, fresh, done])
        await session.flush()
        stale.updated_at = now - timedelta(minutes=30)
        busy.updated_at = now - timedelta(minutes=2)
        orphan.updated_at = now - timedelta(minutes=10)
        fresh.updated_at = now
        done.updated_at = now - timedelta(hours=2)
        await session.commit()
        ids = {k: v.id for k, v in {"stale": stale, "busy": busy, "orphan": orphan, "fresh": fresh, "done": done}.items()}

    recovered = await runner.recover_stale_jobs(now=now)

    assert set(map(str, recovered)) == {str(ids["stale"]), str(ids["orphan"])}
    assert set(queued) == {str(ids["stale"]), str(ids["orphan"])}
    async with sessionmaker()() as session:
        assert (await session.get(AgentJob, ids["stale"])).status == JobStatus.queued
        assert (await session.get(AgentJob, ids["busy"])).status == JobStatus.running
        assert (await session.get(AgentJob, ids["done"])).status == JobStatus.succeeded
