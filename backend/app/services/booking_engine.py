"""Booking engine: idempotent, auditable booking attempts (docs/BOOKING_ENGINE.md).

- Each confirmation carries an idempotency key (client-generated, or one per quote and user by default). Retrying with
  the same key returns the first outcome; nothing is booked or charged twice.
- An attempt is ``started`` before the provider is called and committed first, so a concurrent duplicate sees it.
- A provider refusal (4xx, invalid offer) is ``rejected``: safe to try again with a fresh price and a new key.
- No answer (timeout, network) is ``uncertain``: the booking may exist at the provider. It is never replayed
  automatically; the user is told to check before trying again.
- Attempts store a fingerprint of what was confirmed (quote, amount, currency, passenger count and hashed names),
  never passenger or payment details.
"""

from __future__ import annotations

import hashlib
from typing import Any

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import AttemptState, Booking, BookingAttempt, Offer, User
from app.providers.base import ProviderError, ProviderErrorKind
from app.services.serialize import row_to_dict

UNCERTAIN_KINDS = {ProviderErrorKind.timeout, ProviderErrorKind.http}


def fingerprint(quote: Offer, body: Any) -> str:
    names = sorted(hashlib.sha256(f"{p.given_name}|{p.family_name}|{p.born_on}".lower().encode()).hexdigest()[:12]
                   for p in body.passengers)
    raw = f"{quote.id}|{body.expected_total}|{body.expected_currency}|{len(body.passengers)}|{','.join(names)}"
    return hashlib.sha256(raw.encode()).hexdigest()


def _key(user: User, quote: Offer, key: str | None) -> str:
    return key or f"auto:{user.id}:{quote.id}"


async def existing_outcome(session: AsyncSession, user: User, quote: Offer, body: Any, key: str | None) -> dict[str, Any] | None:
    """The stored outcome for this key (or a booking already made for this quote), else None."""
    k = _key(user, quote, key)
    attempt = (await session.execute(select(BookingAttempt).where(BookingAttempt.idempotency_key == k))).scalar_one_or_none()
    if attempt is not None:
        if attempt.user_id != user.id or attempt.quote_id != quote.id or attempt.fingerprint != fingerprint(quote, body):
            raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY,
                                "This idempotency key was already used for a different confirmation")
        return replay(attempt)
    done = (await session.execute(select(BookingAttempt).where(
        BookingAttempt.quote_id == quote.id, BookingAttempt.state.in_([AttemptState.succeeded, AttemptState.started,
                                                                        AttemptState.uncertain])))).scalars().first()
    if done is not None:
        return replay(done)
    return None


def replay(attempt: BookingAttempt) -> dict[str, Any]:
    if attempt.state is AttemptState.succeeded:
        return {**(attempt.response or {}), "replayed": True}
    if attempt.state is AttemptState.started:
        raise HTTPException(status.HTTP_409_CONFLICT, {"status": "processing", "attempt_id": str(attempt.id),
                                                       "message": "This booking is already being processed."})
    if attempt.state is AttemptState.uncertain:
        raise HTTPException(status.HTTP_409_CONFLICT, {
            "status": "uncertain", "attempt_id": str(attempt.id),
            "message": "The provider didn't answer, so this booking may or may not exist. Check the provider or your "
                       "email before trying again — TripLune won't retry it automatically."})
    raise HTTPException(status.HTTP_502_BAD_GATEWAY, {**(attempt.response or {}).get("error", {}), "status": "rejected",
                                                      "attempt_id": str(attempt.id), "replayed": True,
                                                      "message": "The provider refused this booking. Check the price again "
                                                                 "and confirm with a new attempt."})


async def start(session: AsyncSession, user: User, quote: Offer, body: Any, key: str | None,
                checkout_id: Any = None) -> BookingAttempt:
    attempt = BookingAttempt(idempotency_key=_key(user, quote, key), user_id=user.id, trip_id=body.trip_id,
                             quote_id=quote.id, checkout_id=checkout_id, provider=quote.provider,
                             fingerprint=fingerprint(quote, body), state=AttemptState.started)
    session.add(attempt)
    try:
        await session.commit()  # visible to concurrent duplicates before the provider is called
    except IntegrityError as exc:
        await session.rollback()
        raise HTTPException(status.HTTP_409_CONFLICT, {"status": "processing",
                                                       "message": "This booking is already being processed."}) from exc
    return attempt


async def fail(session: AsyncSession, attempt: BookingAttempt, exc: ProviderError) -> dict[str, Any]:
    uncertain = exc.kind in UNCERTAIN_KINDS and exc.retryable
    attempt.state = AttemptState.uncertain if uncertain else AttemptState.rejected
    attempt.error = f"{exc.kind.value}: {exc.message}"[:300]
    attempt.response = {"status": attempt.state.value, "attempt_id": str(attempt.id), "error": exc.as_dict()}
    await session.commit()
    if uncertain:
        replay(attempt)  # raises 409 uncertain
    raise HTTPException(status.HTTP_502_BAD_GATEWAY, {**exc.as_dict(), "status": "rejected", "attempt_id": str(attempt.id),
                                                      "message": f"The provider refused the booking: {exc.message}"})


async def provider_booked(session: AsyncSession, attempt: BookingAttempt, reference: str) -> None:
    """Save the provider's reference the moment it answers, before anything else can fail: if storing the booking
    then fails, the attempt still shows a provider booking exists (it stays "started", so it is never re-sent)."""
    attempt.provider_reference = reference
    await session.commit()


async def succeed(session: AsyncSession, attempt: BookingAttempt, booking: Booking, reference: str,
                  result: dict[str, Any]) -> None:
    attempt.state = AttemptState.succeeded
    attempt.booking_id = booking.id
    attempt.provider_reference = reference
    attempt.response = result
    await session.commit()


async def attempt_view(session: AsyncSession, attempt_id: Any) -> dict[str, Any] | None:
    attempt = await session.get(BookingAttempt, attempt_id)
    return row_to_dict(attempt, exclude={"fingerprint"}) if attempt else None
