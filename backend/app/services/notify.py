"""Notifications: stored in-app inbox + Apple Push Notification service (token-based auth) when configured.

Without APNs credentials the notification is still stored (the app shows it on next launch and schedules local
notifications itself), and ``delivered`` says why it wasn't pushed.
"""

from __future__ import annotations

import time
import uuid
from typing import Any

import httpx
import jwt
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import get_settings
from app.models import Device, Notification

_token_cache: dict[str, Any] = {"token": None, "at": 0.0}


def pem_from_env(value: str) -> str:
    """Accept the .p8 key either as the original multi-line PEM or on one line with literal \\n (as .env files and
    hosting dashboards store it)."""
    return value.replace("\\n", "\n") if "\\n" in value and "\n" not in value.strip() else value


def _apns_jwt() -> str | None:
    s = get_settings()
    if not (s.apns_key_id and s.apns_team_id and s.apns_private_key):
        return None
    if _token_cache["token"] and time.time() - _token_cache["at"] < 50 * 60:
        return _token_cache["token"]
    token = jwt.encode({"iss": s.apns_team_id, "iat": int(time.time())}, pem_from_env(s.apns_private_key.get_secret_value()),
                       algorithm="ES256", headers={"kid": s.apns_key_id})
    _token_cache.update(token=token, at=time.time())
    return token


async def send_push(device_token: str, title: str, body: str, data: dict[str, Any], *, sandbox: bool) -> str:
    token = _apns_jwt()
    if token is None:
        return "not_configured"
    host = "https://api.sandbox.push.apple.com" if sandbox else "https://api.push.apple.com"
    topic = get_settings().apple_bundle_ids[0]
    payload = {"aps": {"alert": {"title": title, "body": body}, "sound": "default", "thread-id": data.get("trip_id", "triplune")},
               **{k: v for k, v in data.items() if isinstance(v, str | int | float | bool)}}
    async with httpx.AsyncClient(http2=True, timeout=10) as client:
        resp = await client.post(f"{host}/3/device/{device_token}", json=payload,
                                 headers={"authorization": f"bearer {token}", "apns-topic": topic, "apns-push-type": "alert"})
    return "sent" if resp.status_code == 200 else f"failed:{resp.status_code}"


async def notify(
    session: AsyncSession, user_id: uuid.UUID, kind: str, title: str, body: str, *, trip_id: uuid.UUID | None = None,
    data: dict[str, Any] | None = None,
) -> Notification:
    note = Notification(user_id=user_id, trip_id=trip_id, kind=kind, title=title, body=body, data=data or {})
    session.add(note)
    devices = (await session.execute(select(Device).where(Device.user_id == user_id))).scalars().all()
    if not devices:
        note.delivered = "no_device"
        return note
    results = []
    for d in devices:
        try:
            results.append(await send_push(d.apns_token, title, body, {**(data or {}), "kind": kind},
                                           sandbox=d.environment != "production"))
        except httpx.HTTPError:
            results.append("failed:network")
    note.delivered = "sent" if "sent" in results else results[0]
    return note
