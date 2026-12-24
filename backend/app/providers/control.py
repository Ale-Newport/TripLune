"""Provider control plane: feature flags, quotas, per-job query budgets, circuit breakers and health.

Every outbound provider request goes through ``Http.request``, which calls ``before()`` and then ``success()`` or
``failure()`` here, so the rules hold for every adapter without each one re-implementing them. Cache hits never reach
this layer and spend no quota.

- **Feature flags** — ``TRIPLUNE_DISABLED_PROVIDERS=xotelo,overpass`` switches providers off without a deploy.
- **Quotas** — counted in Redis per provider and period (``lifetime``, ``month`` or ``day``). A slice of the quota is
  kept back for user-initiated re-checks before booking, so background research can never spend the last requests.
- **Per-job budgets** — a research job may spend at most ``job_limit`` requests per provider; a flexible-date or
  multi-airport search plans its queries inside that budget instead of fanning out without limit.
- **Circuit breakers** — after ``failure_threshold`` consecutive failures a provider is paused for ``cooldown_s``;
  a 429 or exhausted quota pauses it for the provider's Retry-After (or 5 minutes); a refused key for an hour. We never
  retry around a block.
- **Health** — last success/failure, latency and state per provider, for the Developer Studio and the provider matrix.
"""

from __future__ import annotations

import contextlib
import json
import time
from collections.abc import Iterator
from contextvars import ContextVar
from dataclasses import dataclass, field
from datetime import UTC, datetime
from typing import Any

from app.config import get_settings
from app.providers.base import ProviderError, ProviderErrorKind


@dataclass(frozen=True)
class Policy:
    quota_limit: int | None = None  # requests allowed per period; None = no quota tracked
    quota_period: str = "month"  # "lifetime" | "month" | "day"
    reserve: int = 0  # kept for user-initiated re-checks (purpose "recheck")
    job_limit: int | None = None  # max requests a single research job may spend
    failure_threshold: int = 3
    cooldown_s: int = 60


def policies() -> dict[str, Policy]:
    s = get_settings()
    return {
        "ignav": Policy(quota_limit=s.ignav_quota_limit, quota_period=s.ignav_quota_period, reserve=s.ignav_quota_reserve,
                        job_limit=s.ignav_job_limit, failure_threshold=2, cooldown_s=120),
        "xotelo": Policy(job_limit=80, failure_threshold=4, cooldown_s=120),
        "duffel": Policy(job_limit=20),
        "liteapi": Policy(job_limit=30),
        "viator": Policy(job_limit=20),
        "overpass": Policy(failure_threshold=2, cooldown_s=180),
        "transitous": Policy(job_limit=40, failure_threshold=3, cooldown_s=120),
        "openai": Policy(failure_threshold=3, cooldown_s=60),
    }


def policy(provider: str) -> Policy:
    return policies().get(provider, Policy())


# --- context: per-job budgets and request purpose -----------------------------------------------------------------

_job_budget: ContextVar[dict[str, int] | None] = ContextVar("provider_job_budget", default=None)
_purpose: ContextVar[str] = ContextVar("provider_purpose", default="search")


@contextlib.contextmanager
def job_budget(overrides: dict[str, int] | None = None) -> Iterator[dict[str, int]]:
    """Limit what one job may spend. Child asyncio tasks share the same (mutable) budget."""
    budget = {name: p.job_limit for name, p in policies().items() if p.job_limit is not None}
    budget.update(overrides or {})
    token = _job_budget.set(budget)
    try:
        yield budget
    finally:
        _job_budget.reset(token)


def remaining_job_budget(provider: str) -> int | None:
    budget = _job_budget.get()
    return None if budget is None else budget.get(provider)


def current_purpose() -> str:
    return _purpose.get()


@contextlib.contextmanager
def purpose(name: str) -> Iterator[None]:
    """``recheck``: a user-initiated re-check before booking — may use the reserved part of a quota."""
    token = _purpose.set(name)
    try:
        yield
    finally:
        _purpose.reset(token)


# --- state ---------------------------------------------------------------------------------------------------------


@dataclass
class Health:
    calls: int = 0
    failures: int = 0
    consecutive_failures: int = 0
    last_success_at: str | None = None
    last_failure_at: str | None = None
    last_error: str | None = None
    last_error_kind: str | None = None
    avg_latency_ms: float | None = None
    open_until: float = 0.0  # monotonic deadline while the breaker is open
    open_reason: str | None = None
    blocked_by_budget: int = 0
    extra: dict[str, Any] = field(default_factory=dict)


_health: dict[str, Health] = {}
_memory_quota: dict[str, int] = {}


def reset() -> None:
    """Forget breaker/health state (tests)."""
    _health.clear()
    _memory_quota.clear()


def _h(provider: str) -> Health:
    return _health.setdefault(provider, Health())


def disabled() -> set[str]:
    raw = get_settings().disabled_providers or ""
    return {p.strip() for p in raw.split(",") if p.strip()}


def _period_key(period: str) -> str:
    now = datetime.now(UTC)
    return {"day": now.strftime("%Y-%m-%d"), "month": now.strftime("%Y-%m")}.get(period, "all")


async def _redis() -> Any:
    from app.providers.http import cache

    return await cache.redis()


async def quota_used(provider: str) -> int:
    p = policy(provider)
    key = f"quota:{provider}:{_period_key(p.quota_period)}"
    client = await _redis()
    if client is not None:
        try:
            return int(await client.get(key) or 0)
        except Exception:  # noqa: BLE001, S110 - fall back to the in-process count
            pass
    return _memory_quota.get(key, 0)


async def _spend_quota(provider: str) -> None:
    p = policy(provider)
    key = f"quota:{provider}:{_period_key(p.quota_period)}"
    client = await _redis()
    if client is not None:
        try:
            await client.incr(key)
            return
        except Exception:  # noqa: BLE001, S110
            pass
    _memory_quota[key] = _memory_quota.get(key, 0) + 1


async def before(provider: str) -> None:
    """Called before each attempt. Raises ``ProviderError`` instead of calling a provider we must not call."""
    if provider in disabled():
        raise ProviderError(provider, ProviderErrorKind.not_configured, "Switched off by configuration")
    h = _h(provider)
    if h.open_until > time.monotonic():
        wait = round(h.open_until - time.monotonic())
        raise ProviderError(provider, ProviderErrorKind.rate_limited if h.open_reason == "rate_limited" else ProviderErrorKind.http,
                            f"Paused for {wait}s after {h.open_reason or 'repeated failures'}", retryable=True)
    budget = _job_budget.get()
    if budget is not None and provider in budget:
        if budget[provider] <= 0:
            h.blocked_by_budget += 1
            raise ProviderError(provider, ProviderErrorKind.rate_limited, "This search used its query budget for this source")
        budget[provider] -= 1
    p = policy(provider)
    if p.quota_limit is not None:
        allowance = p.quota_limit - (0 if _purpose.get() == "recheck" else p.reserve)
        if await quota_used(provider) >= allowance:
            what = "quota" if _purpose.get() == "recheck" else "quota (the rest is kept for re-checks before booking)"
            raise ProviderError(provider, ProviderErrorKind.rate_limited, f"Request {what} used up")
        await _spend_quota(provider)


async def success(provider: str, latency_ms: float) -> None:
    h = _h(provider)
    h.calls += 1
    h.consecutive_failures = 0
    h.last_success_at = datetime.now(UTC).isoformat()
    h.avg_latency_ms = latency_ms if h.avg_latency_ms is None else round(h.avg_latency_ms * 0.8 + latency_ms * 0.2, 1)
    await _publish(provider, h)


async def failure(provider: str, kind: ProviderErrorKind, message: str, retry_after: float | None = None) -> None:
    h = _h(provider)
    p = policy(provider)
    h.calls += 1
    h.failures += 1
    h.consecutive_failures += 1
    h.last_failure_at = datetime.now(UTC).isoformat()
    h.last_error, h.last_error_kind = message[:200], kind.value
    if kind is ProviderErrorKind.rate_limited:
        h.open_until, h.open_reason = time.monotonic() + (retry_after or 300), "rate_limited"
    elif kind is ProviderErrorKind.unauthorized:
        h.open_until, h.open_reason = time.monotonic() + 3600, "access refused"
    elif kind is ProviderErrorKind.blocked:
        h.open_until, h.open_reason = time.monotonic() + 6 * 3600, "blocked by the site"
    elif h.consecutive_failures >= p.failure_threshold:
        h.open_until, h.open_reason = time.monotonic() + p.cooldown_s, f"{h.consecutive_failures} failures in a row"
    await _publish(provider, h)


async def _publish(provider: str, h: Health) -> None:
    client = await _redis()
    if client is None:
        return
    try:
        await client.set(f"health:{provider}", json.dumps(_snapshot(provider, h)), ex=7 * 86400)
    except Exception:  # noqa: BLE001, S110 - health is best effort
        pass


def _state(provider: str, h: Health | None) -> str:
    if provider in disabled():
        return "disabled"
    if h is None or h.calls == 0:
        return "unknown"
    if h.open_until > time.monotonic():
        return {"rate_limited": "rate_limited", "access refused": "access_denied", "blocked by the site": "blocked"}.get(
            h.open_reason or "", "down")
    if h.consecutive_failures:
        return "degraded"
    return "healthy"


def _snapshot(provider: str, h: Health) -> dict[str, Any]:
    return {
        "state": _state(provider, h), "calls": h.calls, "failures": h.failures,
        "consecutive_failures": h.consecutive_failures, "last_success_at": h.last_success_at,
        "last_failure_at": h.last_failure_at, "last_error": h.last_error, "last_error_kind": h.last_error_kind,
        "avg_latency_ms": h.avg_latency_ms, "paused_for_s": max(0, round(h.open_until - time.monotonic())),
        "blocked_by_budget": h.blocked_by_budget,
    }


async def health(provider: str) -> dict[str, Any]:
    """Health as seen by this process, or the last state any process published."""
    h = _health.get(provider)
    if h is not None:
        snap = _snapshot(provider, h)
    else:
        snap = {"state": "disabled" if provider in disabled() else "unknown"}
        client = await _redis()
        if client is not None:
            try:
                raw = await client.get(f"health:{provider}")
                if raw:
                    snap = json.loads(raw)
            except Exception:  # noqa: BLE001, S110
                pass
    p = policy(provider)
    if p.quota_limit is not None:
        used = await quota_used(provider)
        snap["quota"] = {"limit": p.quota_limit, "period": p.quota_period, "used": used, "reserve": p.reserve,
                         "remaining": max(0, p.quota_limit - used), "counted_by": "TripLune (requests sent since tracking began)"}
    if p.job_limit is not None:
        snap["job_limit"] = p.job_limit
    return snap
