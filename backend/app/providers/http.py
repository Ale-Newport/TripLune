"""Shared HTTP plumbing for adapters: one pooled client, polite per-host pacing, bounded retries and a TTL cache."""

from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import time
from collections.abc import Mapping
from datetime import UTC, datetime
from typing import Any

import httpx

from app.config import get_settings
from app.providers import control
from app.providers.base import ProviderError, ProviderErrorKind

log = logging.getLogger(__name__)

# Minimum seconds between requests per host, honouring public usage policies (e.g. Nominatim: max 1 req/s).
HOST_MIN_INTERVAL: dict[str, float] = {
    "nominatim.openstreetmap.org": 1.1,
    "overpass-api.de": 1.0,
    "overpass.private.coffee": 1.0,
    "overpass.kumi.systems": 1.0,
    "router.project-osrm.org": 1.0,
    "api.transitous.org": 0.5,
    "photon.komoot.io": 0.3,
}


class TTLCache:
    """Redis-backed JSON cache with an in-process fallback so the API still works when Redis is down."""

    def __init__(self) -> None:
        self._memory: dict[str, tuple[float, Any]] = {}
        self._redis: Any = None
        self._redis_failed_at: float = 0.0

    async def _client(self) -> Any:
        if self._redis is not None:
            return self._redis
        if time.monotonic() - self._redis_failed_at < 30:
            return None
        try:
            from redis import asyncio as aioredis

            client = aioredis.from_url(get_settings().redis_url, decode_responses=True)
            await client.ping()
            self._redis = client
        except Exception:  # noqa: BLE001 - cache is best effort
            self._redis_failed_at = time.monotonic()
            return None
        return self._redis

    def use_client(self, client: Any) -> None:
        self._redis = client

    async def redis(self) -> Any:
        """The shared Redis client, or None when Redis is unavailable (callers fall back to process memory)."""
        return await self._client()

    async def get(self, key: str) -> Any | None:
        entry = await self.get_entry(key)
        return entry[0] if entry else None

    async def get_entry(self, key: str) -> tuple[Any, datetime | None] | None:
        """(value, when it was fetched) — so a cached price is never presented as checked just now."""
        client = await self._client()
        raw: Any = None
        if client is not None:
            try:
                text = await client.get(f"cache:{key}")
                raw = json.loads(text) if text else None
            except Exception:  # noqa: BLE001 - cache is best effort
                raw = None
            if raw is None:
                return None
        else:
            hit = self._memory.get(key)
            raw = hit[1] if hit and hit[0] > time.monotonic() else None
            if raw is None:
                return None
        if isinstance(raw, dict) and "__cached_at" in raw and "value" in raw:
            return raw["value"], datetime.fromisoformat(raw["__cached_at"])
        return raw, None

    async def set(self, key: str, value: Any, ttl: int) -> None:
        envelope = {"__cached_at": datetime.now(UTC).isoformat(), "value": value}
        client = await self._client()
        if client is not None:
            try:
                await client.set(f"cache:{key}", json.dumps(envelope, default=str), ex=ttl)
                return
            except Exception:  # noqa: BLE001, S110 - cache is best effort
                pass
        if len(self._memory) > 5000:
            self._memory.clear()
        self._memory[key] = (time.monotonic() + ttl, envelope)


cache = TTLCache()


def cache_key(*parts: Any) -> str:
    raw = json.dumps(parts, sort_keys=True, default=str)
    return hashlib.sha256(raw.encode()).hexdigest()[:40]


class Http:
    def __init__(self, client: httpx.AsyncClient | None = None) -> None:
        self._client = client
        self._host_locks: dict[str, asyncio.Lock] = {}
        self._host_last: dict[str, float] = {}

    @property
    def client(self) -> httpx.AsyncClient:
        if self._client is None:
            self._client = httpx.AsyncClient(
                timeout=httpx.Timeout(20.0, connect=8.0),
                headers={"User-Agent": get_settings().user_agent},
                follow_redirects=True,
                http2=True,
            )
        return self._client

    def use_client(self, client: httpx.AsyncClient) -> None:
        self._client = client

    async def _pace(self, host: str) -> None:
        interval = HOST_MIN_INTERVAL.get(host)
        if not interval:
            return
        lock = self._host_locks.setdefault(host, asyncio.Lock())
        async with lock:
            wait = self._host_last.get(host, 0) + interval - time.monotonic()
            if wait > 0:
                await asyncio.sleep(wait)
            self._host_last[host] = time.monotonic()

    async def request(
        self,
        provider: str,
        method: str,
        url: str,
        *,
        params: Mapping[str, Any] | None = None,
        json_body: Any = None,
        data: Any = None,
        headers: Mapping[str, str] | None = None,
        retries: int = 2,
        timeout: float | None = None,
    ) -> httpx.Response:
        host = httpx.URL(url).host
        try:
            resp = await self._request(provider, host, method, url, params=params, json_body=json_body, data=data,
                                       headers=headers, retries=retries, timeout=timeout)
        except ProviderError as exc:
            if exc.provider == provider and not str(exc.message).startswith(("Paused for", "Switched off", "This search used",
                                                                              "Request quota")):
                await control.failure(provider, exc.kind, exc.message, getattr(exc, "retry_after", None))
            raise
        return resp

    async def _request(
        self, provider: str, host: str, method: str, url: str, *, params: Mapping[str, Any] | None, json_body: Any,
        data: Any, headers: Mapping[str, str] | None, retries: int, timeout: float | None,
    ) -> httpx.Response:
        attempt = 0
        while True:
            await control.before(provider)  # flags, breaker, per-job budget and quota — per attempt
            await self._pace(host)
            started = time.monotonic()
            try:
                resp = await self.client.request(
                    method,
                    url,
                    params=params,
                    json=json_body,
                    data=data,
                    headers=headers,
                    timeout=timeout if timeout is not None else httpx.USE_CLIENT_DEFAULT,
                )
            except httpx.TimeoutException as exc:
                if attempt < retries:
                    attempt += 1
                    await asyncio.sleep(0.6 * attempt)
                    continue
                raise ProviderError(provider, ProviderErrorKind.timeout, "Request timed out", retryable=True) from exc
            except httpx.HTTPError as exc:
                if attempt < retries:
                    attempt += 1
                    await asyncio.sleep(0.6 * attempt)
                    continue
                raise ProviderError(provider, ProviderErrorKind.http, f"Network error: {exc}", retryable=True) from exc

            if resp.status_code in (429, 502, 503, 504) and attempt < retries:
                attempt += 1
                retry_after = resp.headers.get("retry-after")
                delay = float(retry_after) if retry_after and retry_after.isdigit() else 1.0 * attempt
                await asyncio.sleep(min(delay, 8.0))
                continue
            if resp.status_code == 429:
                err = ProviderError(provider, ProviderErrorKind.rate_limited, "Rate limited by provider", retryable=True)
                retry_after = resp.headers.get("retry-after")
                err.retry_after = float(retry_after) if retry_after and retry_after.isdigit() else None  # type: ignore[attr-defined]
                raise err
            if resp.status_code in (401, 403):
                raise ProviderError(provider, ProviderErrorKind.unauthorized, f"Provider refused access ({resp.status_code})")
            if resp.status_code >= 400:
                snippet = resp.text[:300].replace("\n", " ")
                raise ProviderError(
                    provider, ProviderErrorKind.http, f"HTTP {resp.status_code}: {snippet}", retryable=resp.status_code >= 500
                )
            await control.success(provider, (time.monotonic() - started) * 1000)
            return resp

    async def get_json(
        self,
        provider: str,
        url: str,
        *,
        params: Mapping[str, Any] | None = None,
        headers: Mapping[str, str] | None = None,
        ttl: int = 0,
        timeout: float | None = None,
    ) -> Any:
        payload, _ = await self.get_json_timed(provider, url, params=params, headers=headers, ttl=ttl, timeout=timeout)
        return payload

    async def get_json_timed(
        self,
        provider: str,
        url: str,
        *,
        params: Mapping[str, Any] | None = None,
        headers: Mapping[str, str] | None = None,
        ttl: int = 0,
        timeout: float | None = None,
        fresh: bool = False,
    ) -> tuple[Any, datetime]:
        """JSON plus the time it was actually fetched (the cache time on a hit). ``fresh`` skips the cache read."""
        key = cache_key(provider, url, dict(params or {})) if ttl else None
        if key and not fresh:
            entry = await cache.get_entry(key)
            if entry is not None:
                return entry[0], entry[1] or datetime.now(UTC)
        resp = await self.request(provider, "GET", url, params=params, headers=headers, timeout=timeout)
        try:
            payload = resp.json()
        except ValueError as exc:
            raise ProviderError(provider, ProviderErrorKind.invalid_response, "Response was not JSON") from exc
        if key:
            await cache.set(key, payload, ttl)
        return payload, datetime.now(UTC)


http = Http()
