"""Run agent jobs in the background so research continues after the phone closes the screen.

``inline`` runs jobs as asyncio tasks inside the API process (dev/tests); ``arq`` enqueues to Redis for the worker
process (`uv run arq app.jobs.runner.WorkerSettings`). Either way, state and events are persisted in Postgres.
"""

from __future__ import annotations

import asyncio
import logging
import traceback
import uuid
from datetime import UTC, datetime, timedelta
from typing import Any

from sqlalchemy import select

from app.agents import orchestrator, providers, research
from app.agents.context import JobContext
from app.agents.llm import LLMError
from app.config import get_settings
from app.db import sessionmaker
from app.jobs.events import JobEmitter
from app.models import AgentJob, AIUsage, JobStatus, Message, Trip, TripEvent, User
from app.providers import control
from app.services import notify
from app.services.serialize import jsonable

log = logging.getLogger(__name__)
_tasks: set[asyncio.Task[Any]] = set()

# A running job reports progress as it goes; one that has been silent longer than the worker's job timeout (10 min)
# lost its worker (crash, deploy, laptop asleep). A queued job this old lost its in-process task on restart.
STALE_RUNNING_AFTER = timedelta(minutes=15)
ORPHAN_QUEUED_AFTER = timedelta(minutes=5)


async def enqueue(job_id: uuid.UUID, *, attempt: str | None = None) -> None:
    settings = get_settings()
    if settings.job_runner == "arq":
        from arq import create_pool
        from arq.connections import RedisSettings

        pool = await create_pool(RedisSettings.from_dsn(settings.redis_url))
        # arq de-duplicates by id, so a resumed job needs a new one
        await pool.enqueue_job("run_job_task", str(job_id), _job_id=f"{job_id}:{attempt}" if attempt else str(job_id))
        await pool.aclose()
        return
    task = asyncio.create_task(run_job(job_id))
    _tasks.add(task)
    task.add_done_callback(_tasks.discard)


async def wait_all() -> None:
    """Testing helper: wait for inline jobs."""
    while _tasks:
        await asyncio.gather(*list(_tasks), return_exceptions=True)


async def _trip_summary(trip_id: uuid.UUID | None) -> str | None:
    if trip_id is None:
        return None
    async with sessionmaker()() as session:
        trip = await session.get(Trip, trip_id)
        if trip is None:
            return None
        count = len((await session.execute(select(TripEvent.id).where(TripEvent.trip_id == trip_id,
                                                                     TripEvent.deleted.is_(False)))).all())
        stops = ", ".join(s.name for s in trip.stops if not s.deleted)
        return (f"“{trip.title}” ({trip.start_date} → {trip.end_date}), stops: {stops or 'none yet'}, {count} itinerary "
                f"items, pace {trip.pace or 'balanced'}, budget {trip.budget_total or 'not set'} {trip.currency}; use get_trip for details")


async def run_job(job_id: uuid.UUID) -> None:
    Session = sessionmaker()
    async with Session() as session:
        job = await session.get(AgentJob, job_id)
        if job is None or not (job.status == JobStatus.queued or _stale(job, datetime.now(UTC))):
            return
        user = await session.get(User, job.user_id)
        assert user is not None
        job.status = JobStatus.running
        provider, mode, budget = await providers.resolve(session, user)
        await session.commit()
        request = dict(job.request)
        conversation_id = job.conversation_id
        trip_id = job.trip_id
        profile = dict(user.profile.data) if user.profile else {}
        language = request.get("language") or user.locale or "en"
        currency = user.currency

    emit = await JobEmitter.for_job(job_id)

    async def cancelled() -> bool:
        async with Session() as s:
            j = await s.get(AgentJob, job_id)
            return bool(j and j.cancel_requested)

    ctx = JobContext(sessionmaker=Session, user_id=user.id, job_id=job_id, trip_id=trip_id, currency=currency,
                     language=language[:2], profile=profile, emit=emit, cancelled=cancelled)
    await emit("started", {"mode": mode, "kind": job.kind})
    status = JobStatus.succeeded
    result: dict[str, Any]
    error = None
    budget_scope = control.job_budget()  # bounded provider spend per job (e.g. at most 12 Ignav requests)
    spend = budget_scope.__enter__()
    try:
        if job.kind == "assistant":
            history = await _history(conversation_id)
            text = request.get("text", "")
            if provider is not None:
                try:
                    result = await orchestrator.answer_with_model(
                        ctx, provider, history, text, trip_summary=await _trip_summary(trip_id), cost_limit_usd=budget,
                    )
                    mode_used = mode
                except LLMError as exc:
                    await emit("notice", {"message": f"AI provider unavailable ({exc}); using built-in planner."})
                    result = await orchestrator.answer_with_rules(ctx, text, has_trip=trip_id is not None,
                                                                  origin=profile.get("home_city"))
                    mode_used = "rules_fallback"
            else:
                result = await orchestrator.answer_with_rules(ctx, text, has_trip=trip_id is not None,
                                                              origin=profile.get("home_city"))
                mode_used = mode
            result["mode"] = mode_used
        elif job.kind == "trip_search":
            req = research.TripRequest(**request["trip_request"])
            plan = await research.run(ctx, req)
            ref = ctx.put("plan", plan.model_dump(mode="json"))
            result = orchestrator.finalize(ctx, {"message": "", "components": [{"type": "trip_plan", "refs": [ref]}]},
                                           mode="pipeline")
        else:
            raise ValueError(f"Unknown job kind {job.kind}")
        if any(c.get("items") and any(i.get("errors") for i in c["items"]) for c in result.get("components", [])):
            status = JobStatus.partial
    except orchestrator.Cancelled:
        status, result, error = JobStatus.cancelled, {"message": "Cancelled"}, None
    except Exception as exc:  # noqa: BLE001 - a job must always end in a terminal state
        log.error("job %s failed: %s\n%s", job_id, exc, traceback.format_exc())
        status, result, error = JobStatus.failed, {"message": "Something went wrong while researching."}, repr(exc)[:500]
    finally:
        budget_scope.__exit__(None, None, None)
    result["provider_budget_left"] = dict(spend)

    async with Session() as session:
        job = await session.get(AgentJob, job_id)
        assert job is not None
        job.status = status
        job.error = error
        job.finished_at = datetime.now(UTC)
        job.progress = 1.0
        job.result = jsonable({**result, "_artifacts": ctx.artifacts})
        if conversation_id and status in {JobStatus.succeeded, JobStatus.partial}:
            session.add(Message(conversation_id=conversation_id, role="assistant", text=result.get("message"),
                                components=jsonable(result.get("components", [])), job_id=job_id,
                                actions=jsonable(result.get("suggestions", []))))
        usage = result.get("usage")
        if usage and usage.get("cost_usd"):
            session.add(AIUsage(user_id=job.user_id, provider=mode, model=get_settings().openai_model_fast,
                                input_tokens=usage["input_tokens"], output_tokens=usage["output_tokens"],
                                cost_usd=usage["cost_usd"]))
        if status in {JobStatus.succeeded, JobStatus.partial} and job.kind == "trip_search":
            await notify.notify(session, job.user_id, "research_ready", "Your trip research is ready",
                                "Open TripLune to compare the options we found.", trip_id=job.trip_id,
                                data={"job_id": str(job_id)})
        await session.commit()
    await emit("completed" if status != JobStatus.failed else "failed",
               {"status": status.value, "result": jsonable(result), "error": error})


async def _history(conversation_id: uuid.UUID | None) -> list[dict[str, Any]]:
    if conversation_id is None:
        return []
    async with sessionmaker()() as session:
        rows = (await session.execute(select(Message).where(Message.conversation_id == conversation_id)
                                      .order_by(Message.created_at))).scalars().all()
    items = []
    for m in rows[:-1] if rows and rows[-1].role == "user" else rows:
        if m.role in {"user", "assistant"} and m.text:
            items.append({"role": m.role, "content": m.text})
    return items[-12:]


async def run_job_task(_ctx: dict[str, Any], job_id: str) -> None:
    await run_job(uuid.UUID(job_id))


def _stale(job: AgentJob, now: datetime) -> bool:
    return job.status == JobStatus.running and job.updated_at is not None and job.updated_at < now - STALE_RUNNING_AFTER


async def recover_stale_jobs(now: datetime | None = None) -> list[uuid.UUID]:
    """Put jobs a stopped worker or server left behind back in the queue, so research resumes instead of hanging.

    Research is read-only (searches and plans; bookings never run inside jobs), so running a job again is safe;
    repeated searches within 15 minutes are served from the cache and do not spend provider quota twice.
    """
    now = now or datetime.now(UTC)
    async with sessionmaker()() as session:
        rows = (await session.execute(select(AgentJob).where(
            ((AgentJob.status == JobStatus.running) & (AgentJob.updated_at < now - STALE_RUNNING_AFTER))
            | ((AgentJob.status == JobStatus.queued) & (AgentJob.updated_at < now - ORPHAN_QUEUED_AFTER))
        ))).scalars().all()
        ids = [job.id for job in rows]
        for job in rows:
            job.status = JobStatus.queued
            job.updated_at = now
        await session.commit()
    for job_id in ids:
        log.warning("Resuming job %s left behind by a stopped worker", job_id)
        await enqueue(job_id, attempt=f"resume-{int(now.timestamp())}")
    return ids


async def recover_stale_jobs_task(_ctx: dict[str, Any]) -> int:
    return len(await recover_stale_jobs())


async def check_price_watches(_ctx: dict[str, Any]) -> int:
    """Daily re-pricing of every active watch (only providers with live prices; today: Duffel)."""
    from datetime import date as date_

    from app.models import PriceWatch
    from app.providers import duffel

    if not duffel.configured():
        return 0
    checked = 0
    async with sessionmaker()() as session:
        watches = (await session.execute(select(PriceWatch).where(PriceWatch.active.is_(True)))).scalars().all()
        for w in watches:
            q = w.query
            try:
                offers = await duffel.search(origin=q["origin"], destination=q["destination"],
                                             depart=date_.fromisoformat(q["depart_date"]),
                                             return_date=date_.fromisoformat(q["return_date"]) if q.get("return_date") else None,
                                             adults=q.get("adults", 1), limit=5)
            except Exception as exc:  # noqa: BLE001 - one failing watch must not stop the others
                log.warning("price watch %s failed: %s", w.id, exc)
                continue
            priced = [o for o in offers if o.price_total is not None]
            if not priced:
                continue
            best = min(priced, key=lambda o: o.price_total)  # type: ignore[arg-type,return-value]
            previous = w.last_price
            w.last_price, w.currency, w.last_checked_at = best.price_total, best.currency, datetime.now(UTC)
            w.history = [*(w.history or []), {"at": w.last_checked_at.isoformat(), "price": float(best.price_total or 0)}][-60:]
            if (previous is not None and best.price_total < previous) or (w.target_price and best.price_total <= w.target_price):
                await notify.notify(session, w.user_id, "price_drop", "Price drop",
                                    f"{q['origin']}→{q['destination']} now {best.price_total} {best.currency}", trip_id=w.trip_id,
                                    data={"watch_id": str(w.id)})
            checked += 1
        await session.commit()
    return checked


class WorkerSettings:
    from arq import cron
    from arq.connections import RedisSettings

    functions = [run_job_task]
    cron_jobs = [cron(check_price_watches, hour={7}, minute={30}),
                 cron(recover_stale_jobs_task, minute={0, 15, 30, 45})]
    on_startup = recover_stale_jobs_task
    redis_settings = RedisSettings.from_dsn(get_settings().redis_url)
    max_jobs = 20
    job_timeout = 600
    poll_delay = get_settings().worker_poll_seconds  # default 0.5 s would spend ~170k Redis commands a day idle
