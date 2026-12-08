"""Choose the AI provider for a user: app-managed key, the user's own key (BYOK), or none (rule-based mode).

Sign in with ChatGPT plan tokens are *not* used here: OpenAI's token-sharing preview only covers open-source apps
running locally/self-hosted, so in "siwc" mode the iPhone talks to OpenAI directly and calls TripLune's tool API.
"""

from __future__ import annotations

import uuid
from datetime import UTC, datetime

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.agents.llm import LLMProvider, OpenAIResponses
from app.config import get_settings
from app.models import AIUsage, Credential, User
from app.security.crypto import CryptoUnavailable, decrypt


async def monthly_spend(session: AsyncSession, user_id: uuid.UUID) -> float:
    start = datetime.now(UTC).replace(day=1, hour=0, minute=0, second=0, microsecond=0)
    total = (
        await session.execute(
            select(func.coalesce(func.sum(AIUsage.cost_usd), 0.0)).where(AIUsage.user_id == user_id, AIUsage.at >= start)
        )
    ).scalar()
    return float(total or 0.0)


async def resolve(session: AsyncSession, user: User) -> tuple[LLMProvider | None, str, float]:
    """Return (provider or None, mode, remaining budget in USD for this job)."""
    settings = get_settings()
    if user.ai_mode == "byok":
        cred = (
            await session.execute(select(Credential).where(Credential.user_id == user.id, Credential.kind == "openai_api_key"))
        ).scalar_one_or_none()
        if cred:
            try:
                key = decrypt(cred.ciphertext)
            except CryptoUnavailable:
                return None, "rules", 0.0
            cred.last_used_at = datetime.now(UTC)
            return OpenAIResponses(key), "byok", 2.0  # user's own key: per-job cap only
    if user.ai_mode == "managed" and settings.openai_api_key is not None:
        spent = await monthly_spend(session, user.id)
        remaining = settings.ai_monthly_budget_usd_per_user - spent
        if remaining > 0.01:
            return OpenAIResponses(settings.openai_api_key.get_secret_value()), "managed", min(0.5, remaining)
        return None, "rules_budget_exhausted", 0.0
    return None, "rules", 0.0
