"""Local file storage for uploaded documents (confirmations, tickets, receipts). Swap for S3-compatible storage in
production; keys are opaque and files are only served through the authorised API."""

from __future__ import annotations

import hashlib
import uuid
from pathlib import Path

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import get_settings
from app.models import Document


def root() -> Path:
    path = Path(get_settings().storage_dir)
    path.mkdir(parents=True, exist_ok=True)
    return path


def save(data: bytes) -> tuple[str, str]:
    digest = hashlib.sha256(data).hexdigest()
    key = f"{uuid.uuid4().hex}"
    (root() / key).write_bytes(data)
    return key, digest


def read(key: str) -> bytes:
    path = (root() / key).resolve()
    if root().resolve() not in path.parents:
        raise FileNotFoundError(key)
    return path.read_bytes()


def remove(key: str) -> None:
    path = (root() / key).resolve()
    if root().resolve() in path.parents and path.exists():
        path.unlink()


async def delete_user_files(session: AsyncSession, user_id: uuid.UUID) -> None:
    docs = (await session.execute(select(Document).where(Document.owner_id == user_id))).scalars().all()
    for d in docs:
        remove(d.storage_key)
        await session.delete(d)
