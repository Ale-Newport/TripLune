from __future__ import annotations

from fastapi import APIRouter, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy import select

from app.config import get_settings
from app.models import RefreshToken, TravelerProfile, User
from app.security.auth import (
    DBSession,
    issue_access_token,
    issue_refresh_token,
    rotate_refresh_token,
    verify_apple_identity_token,
)
from app.security.crypto import token_hash

router = APIRouter(prefix="/auth", tags=["auth"])


class TokenPair(BaseModel):
    access_token: str
    refresh_token: str
    token_type: str = "bearer"  # noqa: S105 - OAuth token type, not a secret
    expires_in: int
    user_id: str
    is_new: bool = False


class DevLogin(BaseModel):
    handle: str = Field(min_length=2, max_length=60, pattern=r"^[a-zA-Z0-9_.-]+$")
    display_name: str | None = None


class AppleLogin(BaseModel):
    identity_token: str
    full_name: str | None = None
    email: str | None = None


class RefreshBody(BaseModel):
    refresh_token: str


async def _pair(session: DBSession, user: User, is_new: bool) -> TokenPair:
    refresh = await issue_refresh_token(session, user.id)
    await session.commit()
    return TokenPair(
        access_token=issue_access_token(user.id), refresh_token=refresh,
        expires_in=get_settings().jwt_access_ttl_minutes * 60, user_id=str(user.id), is_new=is_new,
    )


@router.post("/dev", response_model=TokenPair, summary="Development sign-in (disabled in production)")
async def dev_login(body: DevLogin, session: DBSession) -> TokenPair:
    if not get_settings().effective_allow_dev_login:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Not available")
    user = (await session.execute(select(User).where(User.dev_handle == body.handle.lower()))).scalar_one_or_none()
    is_new = user is None
    if user is None:
        user = User(dev_handle=body.handle.lower(), display_name=body.display_name or body.handle)
        session.add(user)
        await session.flush()
        session.add(TravelerProfile(user_id=user.id, data={}))
    return await _pair(session, user, is_new)


@router.post("/apple", response_model=TokenPair, summary="Sign in with Apple")
async def apple_login(body: AppleLogin, session: DBSession) -> TokenPair:
    claims = await verify_apple_identity_token(body.identity_token)
    sub = claims["sub"]
    user = (await session.execute(select(User).where(User.apple_sub == sub))).scalar_one_or_none()
    is_new = user is None
    if user is None:
        user = User(apple_sub=sub, email=claims.get("email") or body.email,
                    display_name=(body.full_name or "Traveller")[:120])
        session.add(user)
        await session.flush()
        session.add(TravelerProfile(user_id=user.id, data={}))
    elif user.deleted_at is not None:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "This account was deleted")
    return await _pair(session, user, is_new)


@router.post("/refresh", response_model=TokenPair)
async def refresh(body: RefreshBody, session: DBSession) -> TokenPair:
    user_id, fresh = await rotate_refresh_token(session, body.refresh_token)
    user = await session.get(User, user_id)
    if user is None or user.deleted_at is not None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Account not found")
    await session.commit()
    return TokenPair(access_token=issue_access_token(user_id), refresh_token=fresh,
                     expires_in=get_settings().jwt_access_ttl_minutes * 60, user_id=str(user_id))


@router.post("/logout", status_code=204)
async def logout(body: RefreshBody, session: DBSession) -> None:
    row = (await session.execute(select(RefreshToken).where(RefreshToken.token_hash == token_hash(body.refresh_token)))).scalar_one_or_none()
    if row:
        row.revoked = True
        await session.commit()
