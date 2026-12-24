"""Storage for uploaded documents (confirmations, tickets, receipts).

Local disk in development; any S3-compatible bucket in production (Cloudflare R2) when ``TRIPLUNE_STORAGE_BUCKET`` is
set. Keys are opaque random ids and files are only served through the authorised API — the bucket stays private.
Requests are signed with AWS Signature V4 (no SDK dependency); see ``sign_v4``.
"""

from __future__ import annotations

import hashlib
import hmac
import uuid
from datetime import UTC, datetime
from pathlib import Path
from urllib.parse import quote

import httpx
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import get_settings
from app.models import Document

EMPTY_SHA256 = hashlib.sha256(b"").hexdigest()


def root() -> Path:
    path = Path(get_settings().storage_dir)
    path.mkdir(parents=True, exist_ok=True)
    return path


def _remote() -> bool:
    return bool(get_settings().storage_bucket)


def save(data: bytes) -> tuple[str, str]:
    digest = hashlib.sha256(data).hexdigest()
    key = f"{uuid.uuid4().hex}"
    if _remote():
        _s3("PUT", key, data).raise_for_status()
    else:
        (root() / key).write_bytes(data)
    return key, digest


def read(key: str) -> bytes:
    if _remote():
        resp = _s3("GET", key)
        if resp.status_code == 404:
            raise FileNotFoundError(key)
        resp.raise_for_status()
        return resp.content
    path = (root() / key).resolve()
    if root().resolve() not in path.parents:
        raise FileNotFoundError(key)
    return path.read_bytes()


def remove(key: str) -> None:
    if _remote():
        resp = _s3("DELETE", key)
        if resp.status_code not in (200, 204, 404):
            resp.raise_for_status()
        return
    path = (root() / key).resolve()
    if root().resolve() in path.parents and path.exists():
        path.unlink()


def _s3(method: str, key: str, body: bytes = b"") -> httpx.Response:
    s = get_settings()
    if not key.isalnum():
        raise FileNotFoundError(key)
    endpoint = s.storage_endpoint.rstrip("/")
    host = httpx.URL(endpoint).host
    path = f"/{s.storage_bucket}/{key}"  # path-style addressing (R2, MinIO, AWS)
    payload_hash = hashlib.sha256(body).hexdigest()
    headers = {"host": host, "x-amz-content-sha256": payload_hash,
               "x-amz-date": datetime.now(UTC).strftime("%Y%m%dT%H%M%SZ")}
    if method == "PUT":
        headers["content-type"] = "application/octet-stream"
    assert s.storage_access_key_id and s.storage_secret_access_key, "storage credentials missing"
    headers["authorization"] = sign_v4(method, path, "", headers, payload_hash,
                                       s.storage_access_key_id.get_secret_value(),
                                       s.storage_secret_access_key.get_secret_value(), s.storage_region, "s3")
    with httpx.Client(timeout=30) as client:
        return client.request(method, f"{endpoint}{path}", content=body or None, headers=headers)


def sign_v4(method: str, path: str, query: str, headers: dict[str, str], payload_hash: str, access_key: str,
            secret_key: str, region: str, service: str) -> str:
    """Authorization header value for AWS Signature Version 4 (headers must include host and x-amz-date)."""
    amz_date = headers["x-amz-date"]
    day = amz_date[:8]
    names = sorted(k.lower() for k in headers)
    canonical_headers = "".join(f"{n}:{' '.join(headers[next(k for k in headers if k.lower() == n)].split())}\n" for n in names)
    signed = ";".join(names)
    canonical = "\n".join([method, quote(path, safe="/~"), query, canonical_headers, signed, payload_hash])
    scope = f"{day}/{region}/{service}/aws4_request"
    to_sign = "\n".join(["AWS4-HMAC-SHA256", amz_date, scope, hashlib.sha256(canonical.encode()).hexdigest()])

    def h(key: bytes, msg: str) -> bytes:
        return hmac.new(key, msg.encode(), hashlib.sha256).digest()

    k = h(h(h(h(f"AWS4{secret_key}".encode(), day), region), service), "aws4_request")
    signature = hmac.new(k, to_sign.encode(), hashlib.sha256).hexdigest()
    return f"AWS4-HMAC-SHA256 Credential={access_key}/{scope}, SignedHeaders={signed}, Signature={signature}"


async def delete_user_files(session: AsyncSession, user_id: uuid.UUID) -> None:
    docs = (await session.execute(select(Document).where(Document.owner_id == user_id))).scalars().all()
    for d in docs:
        remove(d.storage_key)
        await session.delete(d)
