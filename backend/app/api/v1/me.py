from __future__ import annotations

import uuid
from datetime import UTC, datetime
from typing import Any, Literal

from fastapi import APIRouter, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy import delete, select, update

from app.agents.providers import monthly_spend
from app.config import get_settings
from app.models import (
    AgentJob,
    Conversation,
    Credential,
    Device,
    Document,
    Expense,
    MemberRole,
    Message,
    Notification,
    RefreshToken,
    TravelerProfile,
    Trip,
    TripEvent,
    TripMember,
)
from app.security.auth import CurrentUser, DBSession
from app.security.crypto import CryptoUnavailable, encrypt
from app.services.serialize import row_to_dict

router = APIRouter(prefix="/me", tags=["account"])


class MePatch(BaseModel):
    display_name: str | None = Field(default=None, max_length=120)
    avatar_emoji: str | None = Field(default=None, max_length=16)
    locale: str | None = Field(default=None, max_length=16)
    currency: str | None = Field(default=None, pattern=r"^[A-Z]{3}$")


class ProfileBody(BaseModel):
    """Traveller profile. All optional; the app fills it progressively."""

    home_city: str | None = None
    home_airports: list[str] = []
    language: str | None = None
    currency: str | None = None
    budget_style: Literal["shoestring", "moderate", "comfort", "luxury"] | None = None
    typical_budget_per_day: float | None = None
    accommodation: list[str] = []
    transport: list[str] = []
    trip_types: list[str] = []
    interests: list[str] = []
    avoid: list[str] = []
    pace: Literal["relaxed", "balanced", "intense"] | None = None
    flight_prefs: dict[str, Any] = {}
    dietary: list[str] = []
    accessibility: list[str] = []
    companions: list[dict[str, Any]] = []
    emergency_contact: dict[str, Any] | None = None


class AIMode(BaseModel):
    mode: Literal["none", "byok", "managed", "siwc"]


class APIKeyBody(BaseModel):
    api_key: str = Field(min_length=20, max_length=300)


class DeviceBody(BaseModel):
    apns_token: str = Field(min_length=32, max_length=200)
    environment: Literal["sandbox", "production"] = "sandbox"


def me_dict(user: Any) -> dict[str, Any]:
    return {
        "id": str(user.id), "display_name": user.display_name, "email": user.email, "avatar_emoji": user.avatar_emoji,
        "locale": user.locale, "currency": user.currency, "ai_mode": user.ai_mode,
        "profile": user.profile.data if user.profile else {},
    }


@router.get("")
async def get_me(user: CurrentUser) -> dict[str, Any]:
    return me_dict(user)


@router.patch("")
async def patch_me(body: MePatch, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    for k, v in body.model_dump(exclude_none=True).items():
        setattr(user, k, v)
    session.add(user)
    await session.commit()
    return me_dict(user)


@router.put("/profile")
async def put_profile(body: ProfileBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    profile = await session.get(TravelerProfile, user.id)
    if profile is None:
        profile = TravelerProfile(user_id=user.id, data={})
        session.add(profile)
    profile.data = body.model_dump()
    await session.commit()
    return profile.data


@router.get("/ai")
async def ai_status(user: CurrentUser, session: DBSession) -> dict[str, Any]:
    settings = get_settings()
    has_key = (await session.execute(select(Credential.id, Credential.hint).where(
        Credential.user_id == user.id, Credential.kind == "openai_api_key"))).first()
    return {
        "mode": user.ai_mode,
        "managed_available": settings.openai_api_key is not None,
        "byok_configured": has_key is not None,
        "byok_hint": has_key[1] if has_key else None,
        "siwc": {"available_on_device": True, "server_side": False,
                 "note": "Sign in with ChatGPT plan usage runs on the iPhone; tokens never reach TripLune's servers."},
        "monthly_spend_usd": round(await monthly_spend(session, user.id), 4),
        "monthly_budget_usd": settings.ai_monthly_budget_usd_per_user if user.ai_mode == "managed" else None,
        "models": {"fast": settings.openai_model_fast, "smart": settings.openai_model_smart},
    }


@router.put("/ai")
async def set_ai_mode(body: AIMode, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    if body.mode == "managed" and get_settings().openai_api_key is None:
        raise HTTPException(status.HTTP_409_CONFLICT, "TripLune-managed AI is not enabled on this server")
    user.ai_mode = body.mode
    await session.commit()
    return await ai_status(user, session)


@router.put("/ai/openai-key", status_code=204)
async def store_openai_key(body: APIKeyBody, user: CurrentUser, session: DBSession) -> None:
    if not body.api_key.startswith("sk-"):
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "That doesn't look like an OpenAI API key")
    try:
        ciphertext = encrypt(body.api_key)
    except CryptoUnavailable as exc:
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, str(exc)) from exc
    existing = (await session.execute(select(Credential).where(Credential.user_id == user.id,
                                                               Credential.kind == "openai_api_key"))).scalar_one_or_none()
    if existing:
        existing.ciphertext = ciphertext
        existing.hint = body.api_key[-4:]
    else:
        session.add(Credential(user_id=user.id, kind="openai_api_key", ciphertext=ciphertext, hint=body.api_key[-4:]))
    user.ai_mode = "byok"
    await session.commit()


@router.delete("/ai/openai-key", status_code=204)
async def delete_openai_key(user: CurrentUser, session: DBSession) -> None:
    await session.execute(delete(Credential).where(Credential.user_id == user.id, Credential.kind == "openai_api_key"))
    if user.ai_mode == "byok":
        user.ai_mode = "none"
    await session.commit()


@router.post("/devices", status_code=204)
async def register_device(body: DeviceBody, user: CurrentUser, session: DBSession) -> None:
    existing = (await session.execute(select(Device).where(Device.apns_token == body.apns_token))).scalar_one_or_none()
    if existing:
        existing.user_id = user.id
        existing.environment = body.environment
    else:
        session.add(Device(user_id=user.id, apns_token=body.apns_token, environment=body.environment))
    await session.commit()


@router.get("/notifications")
async def notifications(user: CurrentUser, session: DBSession, unread_only: bool = False) -> list[dict[str, Any]]:
    q = select(Notification).where(Notification.user_id == user.id).order_by(Notification.created_at.desc()).limit(100)
    if unread_only:
        q = q.where(Notification.read.is_(False))
    return [row_to_dict(n) for n in (await session.execute(q)).scalars()]


@router.post("/notifications/read", status_code=204)
async def mark_read(user: CurrentUser, session: DBSession) -> None:
    await session.execute(update(Notification).where(Notification.user_id == user.id).values(read=True))
    await session.commit()


@router.get("/export", summary="Download all personal data (GDPR Art. 15/20)")
async def export_data(user: CurrentUser, session: DBSession) -> dict[str, Any]:
    trip_ids = [t for (t,) in (await session.execute(select(TripMember.trip_id).where(TripMember.user_id == user.id))).all()]
    owned = (await session.execute(select(Trip).where(Trip.owner_id == user.id))).scalars().all()
    events = (await session.execute(select(TripEvent).where(TripEvent.trip_id.in_(trip_ids)))).scalars().all() if trip_ids else []
    expenses = (await session.execute(select(Expense).where(Expense.trip_id.in_(trip_ids)))).scalars().all() if trip_ids else []
    convs = (await session.execute(select(Conversation).where(Conversation.user_id == user.id))).scalars().all()
    msgs = (await session.execute(select(Message).where(Message.conversation_id.in_([c.id for c in convs])))).scalars().all() if convs else []
    docs = (await session.execute(select(Document).where(Document.owner_id == user.id))).scalars().all()
    return {
        "exported_at": datetime.now(UTC).isoformat(),
        "account": me_dict(user),
        "trips": [row_to_dict(t) for t in owned],
        "shared_trip_ids": [str(t) for t in trip_ids],
        "itinerary_items": [row_to_dict(e) for e in events],
        "expenses": [row_to_dict(e) for e in expenses],
        "conversations": [row_to_dict(c) for c in convs],
        "messages": [row_to_dict(m) for m in msgs],
        "documents": [row_to_dict(d, exclude={"storage_key"}) for d in docs],
        "note": "Stored secrets (API keys) are not exported; uploaded files can be downloaded from each trip.",
    }


@router.delete("", status_code=204, summary="Delete account and personal data (GDPR Art. 17)")
async def delete_account(user: CurrentUser, session: DBSession) -> None:
    from app.services.storage import delete_user_files

    # Trips the user owns are deleted; on shared trips they're removed as a member and ownership passes on.
    owned = (await session.execute(select(Trip).where(Trip.owner_id == user.id))).scalars().all()
    for trip in owned:
        others = [m for m in trip.members if m.user_id != user.id]
        if others:
            heir = sorted(others, key=lambda m: (m.role != MemberRole.editor, m.joined_at))[0]
            heir.role = MemberRole.owner
            trip.owner_id = heir.user_id
        else:
            await session.delete(trip)
    await session.execute(delete(TripMember).where(TripMember.user_id == user.id))
    await session.execute(delete(Credential).where(Credential.user_id == user.id))
    await session.execute(delete(RefreshToken).where(RefreshToken.user_id == user.id))
    await session.execute(delete(Device).where(Device.user_id == user.id))
    await session.execute(delete(AgentJob).where(AgentJob.user_id == user.id))
    await session.execute(delete(Conversation).where(Conversation.user_id == user.id))
    await delete_user_files(session, user.id)
    user.deleted_at = datetime.now(UTC)
    user.email = None
    user.display_name = "Deleted user"
    user.apple_sub = None
    user.dev_handle = f"deleted-{uuid.uuid4().hex[:8]}"
    await session.commit()
