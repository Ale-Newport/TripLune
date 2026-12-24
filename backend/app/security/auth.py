"""Session tokens (short-lived JWT access + rotating opaque refresh tokens) and Sign in with Apple verification."""

from __future__ import annotations

import uuid
from datetime import UTC, datetime, timedelta
from typing import Annotated, Any

import httpx
import jwt
from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import get_settings
from app.db import get_session
from app.models import RefreshToken, User
from app.security.crypto import new_token, token_hash

ALGORITHM = "HS256"
APPLE_ISSUER = "https://appleid.apple.com"
APPLE_KEYS_URL = "https://appleid.apple.com/auth/keys"

bearer = HTTPBearer(auto_error=False)


def issue_access_token(user_id: uuid.UUID) -> str:
    settings = get_settings()
    now = datetime.now(UTC)
    payload = {
        "sub": str(user_id),
        "iat": int(now.timestamp()),
        "exp": int((now + timedelta(minutes=settings.jwt_access_ttl_minutes)).timestamp()),
        "typ": "access",
    }
    return jwt.encode(payload, settings.jwt_secret.get_secret_value(), algorithm=ALGORITHM)


async def issue_refresh_token(session: AsyncSession, user_id: uuid.UUID) -> str:
    token = new_token(32)
    session.add(
        RefreshToken(
            user_id=user_id,
            token_hash=token_hash(token),
            expires_at=datetime.now(UTC) + timedelta(days=get_settings().jwt_refresh_ttl_days),
        )
    )
    return token


async def rotate_refresh_token(session: AsyncSession, token: str) -> tuple[uuid.UUID, str]:
    row = (
        await session.execute(select(RefreshToken).where(RefreshToken.token_hash == token_hash(token)))
    ).scalar_one_or_none()
    if row is None or row.revoked or row.expires_at < datetime.now(UTC):
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Refresh token invalid or expired")
    row.revoked = True
    fresh = await issue_refresh_token(session, row.user_id)
    return row.user_id, fresh


def decode_access_token(token: str) -> uuid.UUID:
    try:
        payload = jwt.decode(token, get_settings().jwt_secret.get_secret_value(), algorithms=[ALGORITHM])
    except jwt.PyJWTError as exc:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid or expired token") from exc
    if payload.get("typ") != "access":
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Wrong token type")
    return uuid.UUID(payload["sub"])


async def current_user(
    creds: Annotated[HTTPAuthorizationCredentials | None, Depends(bearer)],
    session: Annotated[AsyncSession, Depends(get_session)],
) -> User:
    if creds is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Missing bearer token")
    user_id = decode_access_token(creds.credentials)
    user = await session.get(User, user_id)
    if user is None or user.deleted_at is not None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Account not found")
    return user


CurrentUser = Annotated[User, Depends(current_user)]
DBSession = Annotated[AsyncSession, Depends(get_session)]


# --- Sign in with Apple ------------------------------------------------------------------------------------------------

_apple_keys: dict[str, Any] = {"fetched": None, "keys": []}


async def _apple_jwks(client: httpx.AsyncClient | None = None) -> list[dict[str, Any]]:
    fetched = _apple_keys["fetched"]
    if fetched and datetime.now(UTC) - fetched < timedelta(hours=12):
        return _apple_keys["keys"]
    own = client is None
    client = client or httpx.AsyncClient(timeout=10)
    try:
        resp = await client.get(APPLE_KEYS_URL)
        resp.raise_for_status()
        keys = resp.json()["keys"]
    finally:
        if own:
            await client.aclose()
    _apple_keys.update(fetched=datetime.now(UTC), keys=keys)
    return keys


async def verify_apple_identity_token(identity_token: str, client: httpx.AsyncClient | None = None) -> dict[str, Any]:
    """Validate an identity token from ASAuthorizationAppleIDCredential against Apple's JWKS."""
    try:
        header = jwt.get_unverified_header(identity_token)
    except jwt.PyJWTError as exc:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Malformed Apple identity token") from exc
    keys = await _apple_jwks(client)
    jwk = next((k for k in keys if k.get("kid") == header.get("kid")), None)
    if jwk is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Unknown Apple signing key")
    public_key = jwt.algorithms.RSAAlgorithm.from_jwk(jwk)
    try:
        claims = jwt.decode(
            identity_token,
            key=public_key,  # type: ignore[arg-type]
            algorithms=["RS256"],
            audience=get_settings().apple_bundle_ids,
            issuer=APPLE_ISSUER,
        )
    except jwt.PyJWTError as exc:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, f"Apple token rejected: {exc}") from exc
    return claims
