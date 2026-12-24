"""Fixed-window per-user rate limits for expensive endpoints (AI turns, autonomous searches, imports)."""

from __future__ import annotations

import time
from collections import defaultdict

from fastapi import HTTPException, status

from app.providers.http import cache

_memory: dict[str, list[float]] = defaultdict(list)


async def enforce(user_id: str, bucket: str, *, limit: int, window_s: int) -> None:
    key = f"rl:{bucket}:{user_id}:{int(time.time() // window_s)}"
    client = await cache._client()
    if client is not None:
        try:
            count = await client.incr(key)
            if count == 1:
                await client.expire(key, window_s)
            if count > limit:
                raise HTTPException(status.HTTP_429_TOO_MANY_REQUESTS,
                                    f"Too many requests; try again in a few minutes (limit {limit} per {window_s // 60} min)")
            return
        except HTTPException:
            raise
        except Exception:  # noqa: BLE001, S110 - fall back to memory if Redis misbehaves
            pass
    now = time.monotonic()
    hits = [t for t in _memory[key] if now - t < window_s]
    hits.append(now)
    _memory[key] = hits
    if len(hits) > limit:
        raise HTTPException(status.HTTP_429_TOO_MANY_REQUESTS, "Too many requests; try again in a few minutes")
