"""POST /v1/captures — prices the user saw on a provider's page in the in-app browser → comparable, saved offers.

See ``app.services.capture`` for what is (and isn't) done with the page content.
"""

from __future__ import annotations

import uuid
from datetime import UTC, date, datetime, timedelta
from typing import Any, Literal

from fastapi import APIRouter, HTTPException, status
from pydantic import BaseModel, Field, field_validator

from app.i18n import t
from app.models import Offer
from app.security import ratelimit
from app.security.auth import CurrentUser, DBSession
from app.services import capture, evidence, scoring
from app.services import offers as offer_svc
from app.services.access import require_trip
from app.services.serialize import jsonable

router = APIRouter(tags=["captures"])


class CaptureItem(BaseModel):
    text: str = Field(default="", max_length=4000)
    aria: str | None = Field(default=None, max_length=2000)
    href: str | None = Field(default=None, max_length=2000)
    image: str | None = Field(default=None, max_length=2000)
    struck: list[str] = Field(default_factory=list, max_length=6)


class CaptureQuery(BaseModel):
    origin: str | None = Field(default=None, max_length=60)
    destination: str | None = Field(default=None, max_length=60)
    depart: date | None = None
    return_date: date | None = None
    checkin: date | None = None
    checkout: date | None = None
    adults: int | None = Field(default=None, ge=1, le=20)
    city: str | None = Field(default=None, max_length=120)


class CaptureBody(BaseModel):
    url: str = Field(max_length=4000)
    category: Literal["flight", "stay", "experience", "transport"]
    trip_id: uuid.UUID | None = None
    page_title: str | None = Field(default=None, max_length=300)
    currency: str | None = Field(default=None, pattern=r"^[A-Z]{3}$")
    language: str = Field(default="en", max_length=8)
    captured_at: datetime | None = None
    query: CaptureQuery = Field(default_factory=CaptureQuery)
    items: list[CaptureItem] = Field(max_length=150)

    @field_validator("url")
    @classmethod
    def https_only(cls, value: str) -> str:
        if not value.startswith("https://"):
            raise ValueError("Only https pages can be read")
        return value


def _code(value: str | None) -> str | None:
    return value.upper() if value and len(value) == 3 and value.isalpha() else None


@router.post("/captures")
async def create_capture(body: CaptureBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    await ratelimit.enforce(str(user.id), "captures", limit=60, window_s=3600)
    if body.trip_id:
        await require_trip(session, body.trip_id, user)
    now = datetime.now(UTC)
    seen_at = body.captured_at if body.captured_at and abs((body.captured_at - now).total_seconds()) < 300 else now
    provider, label = capture.site_for(body.url)
    q = body.query
    nights = (q.checkout - q.checkin).days if q.checkin and q.checkout and q.checkout > q.checkin else None
    ctx = capture.Context(
        category=body.category, provider=provider, label=label, page_url=body.url,
        currency=body.currency or user.currency, checked_at=seen_at, adults=q.adults, nights=nights,
        origin=_code(q.origin), destination=_code(q.destination),
        depart=q.depart or q.checkin, return_date=q.return_date, checkin=q.checkin, checkout=q.checkout, city=q.city,
    )
    parsed = capture.parse([i.model_dump() for i in body.items], ctx)
    lang = body.language[:2]
    notes = [t(lang, "capture_note", site=label, time=seen_at.strftime("%H:%M"))]
    if body.category in scoring.PROFILES and parsed:
        ranked = scoring.rank(offer_svc.dedupe(parsed), body.category, "best_value")
    else:
        ranked = [{"offer": o, "score": None, "criteria": {}, "badges": [], "pros": [], "cons": []}
                  for o in sorted(parsed, key=lambda o: o.price_total or 0)]
    artifacts: dict[str, Any] = {}
    refs: list[str] = []
    for i, item in enumerate(ranked):
        offer = item["offer"]
        row = Offer(
            trip_id=body.trip_id, category=offer.category, provider=offer.provider, external_id=offer.external_id,
            title=offer.title, url=offer.url, price_total=offer.price_total, currency=offer.currency,
            price_breakdown=offer.price_breakdown, taxes_included=offer.taxes_included, party_size=offer.party_size,
            checked_at=offer.checked_at, valid_until=offer.checked_at + timedelta(minutes=60),
            availability=offer.availability, verification=offer.verification, cancellation=offer.cancellation,
            inclusions=offer.inclusions, data=jsonable(offer.data), images=[img.model_dump() for img in offer.images],
            score={k: item[k] for k in ("score", "criteria", "badges", "pros", "cons")},
        )
        offer.valid_until = row.valid_until
        row.evidence = evidence.stored(offer, search_parameters=q.model_dump(mode="json", exclude_none=True))
        session.add(row)
        await session.flush()
        data = offer.model_dump(mode="json")
        data.update(kind="offer", offer_id=str(row.id), score=item["score"], badges=item["badges"], pros=item["pros"],
                    cons=item["cons"], criteria=item["criteria"], freshness=offer_svc.freshness(offer),
                    provider_label=label, valid_until=row.valid_until.isoformat(),
                    evidence=evidence.from_stored(row.evidence).public())
        ref = f"offer:{i + 1}"
        artifacts[ref] = data
        refs.append(ref)
    await session.commit()
    if not parsed:
        if not body.items:
            raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "No result cards were read from the page")
        notes = [t(lang, "capture_none", site=label)]
    return {"provider": provider, "label": label, "checked_at": seen_at.isoformat(), "read": len(body.items),
            "refs": refs, "artifacts": artifacts, "notes": notes}
