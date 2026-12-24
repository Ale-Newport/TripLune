from __future__ import annotations

import asyncio
import logging
from contextlib import asynccontextmanager
from typing import Any

from fastapi import APIRouter, FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from sqlalchemy import text

from app.api.v1 import assistant, auth, bookings, captures, collab, data, me, studio, trips
from app.config import get_settings
from app.db import engine, reset_engine
from app.providers.http import cache

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")


_background: set[asyncio.Task[Any]] = set()


@asynccontextmanager
async def lifespan(_: FastAPI):  # type: ignore[no-untyped-def]
    engine()
    if get_settings().job_runner == "inline" and get_settings().env != "test":
        # In-process jobs die with the server; resume the ones a restart interrupted (the arq worker does its own).
        from app.jobs.runner import recover_stale_jobs

        def _report(t: asyncio.Task[Any]) -> None:
            _background.discard(t)
            if not t.cancelled() and t.exception():
                logging.getLogger(__name__).error("Job recovery failed: %s", t.exception())

        recovery = asyncio.create_task(recover_stale_jobs())
        _background.add(recovery)  # the event loop only keeps weak references to tasks
        recovery.add_done_callback(_report)
    yield
    await reset_engine()


def create_app() -> FastAPI:
    settings = get_settings()
    settings.assert_production_safe()
    app = FastAPI(
        title="TripLune API",
        version="1.0.0",
        description="Trips, sync, collaboration, autonomous travel research and AI orchestration for the TripLune app.",
        lifespan=lifespan,
        docs_url="/docs" if settings.env != "production" else None,
    )
    if settings.cors_origins:
        app.add_middleware(CORSMiddleware, allow_origins=settings.cors_origins, allow_methods=["*"], allow_headers=["*"])

    @app.middleware("http")
    async def security_headers(request: Request, call_next):  # type: ignore[no-untyped-def]
        response = await call_next(request)
        response.headers.setdefault("X-Content-Type-Options", "nosniff")
        response.headers.setdefault("Referrer-Policy", "no-referrer")
        response.headers.setdefault("X-Frame-Options", "DENY")
        return response

    v1 = APIRouter(prefix="/v1")
    for module in (auth, me, assistant, collab, bookings, captures, data, studio):
        v1.include_router(module.router)
    v1.include_router(trips.router)
    v1.include_router(trips.child_router)  # generic /trips/{id}/{entity} last
    app.include_router(v1)

    @app.get("/health", tags=["ops"])
    async def health() -> dict[str, Any]:
        db_ok = redis_ok = False
        try:
            async with engine().connect() as conn:
                await conn.execute(text("select 1"))
            db_ok = True
        except Exception:  # noqa: BLE001, S110 - health reports the failure as database=false
            pass
        client = await cache._client()
        redis_ok = client is not None
        return {"status": "ok" if db_ok else "degraded", "database": db_ok, "redis": redis_ok, "env": settings.env,
                "job_runner": settings.job_runner}

    @app.exception_handler(ValueError)
    async def value_error(_: Request, exc: ValueError) -> JSONResponse:
        return JSONResponse(status_code=422, content={"detail": str(exc)})

    return app


app = create_app()
