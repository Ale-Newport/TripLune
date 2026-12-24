"""Offers, checkout, reservation import, documents and price watches.

Booking safety rules enforced here:
* Prices are re-checked with the provider immediately before any booking (``prepare``); the user sees the refreshed
  price and conditions and must send ``confirm: true`` with the exact amount they saw (``confirm``).
* Only providers with an authorised booking API book in-app (Duffel test mode today). Everything else opens the
  provider's page and the item is marked ``in_progress`` — never ``confirmed`` — until the user imports or enters the
  confirmation.
"""

from __future__ import annotations

import asyncio
import hmac
import re
import uuid
from datetime import UTC, date, datetime, time, timedelta
from decimal import Decimal
from typing import Any
from zoneinfo import ZoneInfo

from fastapi import APIRouter, File, Form, Header, HTTPException, Response, UploadFile, status
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field
from sqlalchemy import select

from app.config import get_settings
from app.models import (
    Booking,
    BookingStatus,
    CheckoutSession,
    Document,
    MemberRole,
    Offer,
    PriceWatch,
    Stop,
    TripEvent,
    User,
    Verification,
)
from app.providers import control, duffel, ignav, stays, viator, xotelo
from app.providers.base import ProviderError
from app.security import ratelimit
from app.security.auth import CurrentUser, DBSession
from app.services import booking_engine, evidence, importer, notify, storage
from app.services.access import require_trip
from app.services.serialize import jsonable, row_to_dict
from app.services.sync import audit, create_entity

router = APIRouter(tags=["bookings"])


@router.get("/offers/{offer_id}")
async def get_offer(offer_id: uuid.UUID, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    offer = await session.get(Offer, offer_id)
    if offer is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Offer not found")
    if offer.trip_id:
        await require_trip(session, offer.trip_id, user)
    return {**row_to_dict(offer), "evidence": evidence.for_row(offer).public()}


def _copy_offer(old: Offer, **changes: Any) -> Offer:
    fields = {c: getattr(old, c) for c in ("job_id", "trip_id", "category", "provider", "external_id", "title", "url",
                                            "price_total", "currency", "price_breakdown", "taxes_included", "party_size",
                                            "availability", "verification", "cancellation", "inclusions", "data", "images",
                                            "score", "valid_until")}
    fields.update(changes)
    new = Offer(supersedes=old.id, checked_at=datetime.now(UTC), **fields)
    new.evidence = evidence.for_row(new).model_dump(mode="json")  # rebuilt from the re-checked values
    return new


async def refresh(session: DBSession, offer: Offer) -> tuple[Offer, str]:
    """Re-check an offer with its provider, bypassing caches. Returns (new offer row, checkout mode)."""
    with control.purpose("recheck"):
        return await _refresh(session, offer)


async def _refresh(session: DBSession, offer: Offer) -> tuple[Offer, str]:
    if offer.provider == "duffel" and offer.external_id:
        fresh = await duffel.refresh_offer(offer.external_id, offer.party_size or 1)
        new = _copy_offer(offer, price_total=fresh.price_total, currency=fresh.currency, valid_until=fresh.valid_until,
                          verification=Verification.live, availability="available", cancellation=fresh.cancellation,
                          inclusions=fresh.inclusions, data={**jsonable(fresh.data), "quote_confirmed": True})
        return new, "in_app" if duffel.is_test_mode() else "provider_unavailable"
    if offer.provider == "liteapi" and offer.external_id:
        held = await stays.liteapi_prebook(offer.external_id)
        new = _copy_offer(offer, price_total=held["price_total"], currency=held["currency"] or offer.currency,
                          verification=Verification.live, availability="available",
                          valid_until=datetime.now(UTC) + timedelta(minutes=15),
                          data={**(offer.data or {}), "quote_confirmed": True, "prebook_id": held["prebook_id"],
                                "sandbox": held["sandbox"], "cancellation_changed": held["cancellation_changed"],
                                "board_changed": held["board_changed"]})
        # The key decides what may be booked: only a sandbox key books (and LiteAPI then only simulates it).
        return new, "in_app" if stays.liteapi_is_sandbox() else "provider_unavailable"
    if offer.provider == "viator" and offer.external_id:
        travel_date = (offer.data or {}).get("travel_date")
        if travel_date:
            check = await viator.check_availability(offer.external_id, date.fromisoformat(travel_date), offer.party_size or 1,
                                                    offer.currency or "EUR")
            avail = [i for i in check["items"] if i.get("available")]
            if avail:
                new = _copy_offer(offer, price_total=Decimal(str(avail[0]["total_price"])), verification=Verification.live,
                                  availability="available", valid_until=datetime.now(UTC) + timedelta(minutes=30),
                                  data={**(offer.data or {}), "availability_checked": True})
                return new, "provider_link"
        return _copy_offer(offer), "provider_link"
    if offer.provider == "xotelo" and (offer.data or {}).get("hotel_key"):
        fresh = await xotelo.refresh(offer.title, dict(offer.data), offer.currency or "EUR")
        new = _copy_offer(offer, price_total=fresh.price_total, currency=fresh.currency or offer.currency, url=fresh.url,
                          price_breakdown=jsonable(fresh.price_breakdown), availability=fresh.availability,
                          verification=Verification(fresh.verification), data=jsonable(fresh.data),
                          valid_until=datetime.now(UTC) + timedelta(minutes=30))
        return new, "provider_link"
    if offer.provider == "ignav" and offer.external_id:
        sellers = await ignav.booking_links(offer.external_id)
        priced = [r for r in sellers if r.get("amount") is not None and r.get("url")]
        best = priced[0] if priced else next((r for r in sellers if r.get("url")), None)
        changes: dict[str, Any] = {"data": {**(offer.data or {}), "sellers": sellers}}
        if best:
            changes["url"] = best["url"]
        if best and best.get("amount") is not None:
            changes.update(price_total=Decimal(str(best["amount"])), currency=best.get("currency") or offer.currency,
                           verification=Verification.live if best.get("price_status") == "verified" else Verification.cached,
                           valid_until=datetime.now(UTC) + timedelta(minutes=15))
        return _copy_offer(offer, **changes), "provider_link"
    return _copy_offer(offer), "provider_link"


class PrepareBody(BaseModel):
    trip_id: uuid.UUID
    event_id: uuid.UUID | None = None


class PassengerBody(BaseModel):
    id: str | None = None  # provider passenger id (Duffel)
    given_name: str = Field(min_length=1, max_length=60)
    family_name: str = Field(min_length=1, max_length=60)
    # Required for flights (airline booking systems need them); a hotel's lead guest only needs name and contact.
    born_on: date | None = None
    gender: str | None = Field(default=None, pattern=r"^[mf]$")
    title: str | None = Field(default=None, pattern=r"^(mr|ms|mrs|miss|dr)$")
    email: str = Field(max_length=200)
    phone_number: str = Field(pattern=r"^\+\d{6,15}$")


class ConfirmBody(BaseModel):
    trip_id: uuid.UUID
    event_id: uuid.UUID | None = None
    confirm: bool
    expected_total: Decimal
    expected_currency: str
    passengers: list[PassengerBody] = []
    # Client-generated, reused on retries of the same confirmation. Without one, one attempt per quote and user.
    idempotency_key: str | None = Field(default=None, min_length=8, max_length=80)


@router.post("/offers/{offer_id}/checkout/prepare")
async def prepare_checkout(offer_id: uuid.UUID, body: PrepareBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    await require_trip(session, body.trip_id, user, MemberRole.editor)
    offer = await session.get(Offer, offer_id)
    if offer is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Offer not found")
    if offer.verification == Verification.unverified:
        return {"mode": "provider_link", "url": offer.url, "quote_id": str(offer.id), "price_changed": False,
                "message": "This is a search link: prices and availability are shown on the provider's site."}
    try:
        new, mode = await refresh(session, offer)
    except ProviderError as exc:
        raise HTTPException(status.HTTP_502_BAD_GATEWAY, {"message": "Couldn't re-check the price with the provider",
                                                          **exc.as_dict()}) from exc
    new.trip_id = body.trip_id
    session.add(new)
    await session.commit()
    changed = offer.price_total is not None and new.price_total is not None and new.price_total != offer.price_total
    return {
        "quote_id": str(new.id), "mode": mode, "url": new.url,
        "price_changed": changed, "old_price": float(offer.price_total) if offer.price_total is not None else None,
        "price_total": float(new.price_total) if new.price_total is not None else None, "currency": new.currency,
        "checked_at": new.checked_at.isoformat(), "valid_until": new.valid_until.isoformat() if new.valid_until else None,
        "cancellation": new.cancellation, "inclusions": new.inclusions,
        "test_mode": bool((new.data or {}).get("test_mode") or (new.data or {}).get("sandbox")),
        "provider": new.provider,
        # Flights need every passenger as on the passport; a hotel needs the lead guest's name and contact only.
        "requires_passengers": mode == "in_app",
        "passenger_kind": "guest" if new.category == "stay" else "passenger",
        # Every seller we could read for this exact item, cheapest first (flights: Ignav booking links; hotels: Xotelo).
        "sellers": (new.data or {}).get("sellers") or (new.price_breakdown or {}).get("sites") or [],
        "passenger_ids": [p.get("id") for p in (new.data or {}).get("passengers", [])],
    }


@router.post("/offers/{quote_id}/checkout/confirm")
async def confirm_checkout(quote_id: uuid.UUID, body: ConfirmBody, user: CurrentUser, session: DBSession,
                           idempotency_key: str | None = Header(default=None, alias="Idempotency-Key")) -> dict[str, Any]:
    return await confirm_quote(session, user, quote_id, body, key=body.idempotency_key or idempotency_key)


async def confirm_quote(session: DBSession, user: User, quote_id: uuid.UUID, body: ConfirmBody, *, key: str | None,
                        checkout_id: uuid.UUID | None = None) -> dict[str, Any]:
    """Book one re-checked quote after explicit confirmation of its exact price (see docs/BOOKING_ENGINE.md)."""
    await require_trip(session, body.trip_id, user, MemberRole.editor)
    if not body.confirm:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Explicit confirmation is required")
    quote = await session.get(Offer, quote_id)
    if quote is None or quote.trip_id != body.trip_id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Quote not found")
    direct = (quote.provider == "duffel" and duffel.is_test_mode()) or (
        quote.provider == "liteapi" and stays.liteapi_is_sandbox() and bool((quote.data or {}).get("prebook_id")))
    if direct:
        replay = await booking_engine.existing_outcome(session, user, quote, body, key)
        if replay is not None:
            return replay
    if quote.valid_until and quote.valid_until < datetime.now(UTC):
        raise HTTPException(status.HTTP_409_CONFLICT, "This price has expired; check it again")
    if datetime.now(UTC) - quote.checked_at > timedelta(minutes=20):
        raise HTTPException(status.HTTP_409_CONFLICT, "The price check is older than 20 minutes; check it again")
    if quote.price_total is not None and (quote.price_total != body.expected_total or quote.currency != body.expected_currency):
        raise HTTPException(status.HTTP_409_CONFLICT, {"message": "The price differs from the one you confirmed",
                                                       "price_total": float(quote.price_total), "currency": quote.currency})
    event = await session.get(TripEvent, body.event_id) if body.event_id else None
    if event is not None and event.trip_id != body.trip_id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Event not found")

    if direct:
        if not body.passengers:
            raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "Passenger details are required")
        if quote.category == "flight" and any(p.born_on is None or p.gender is None or p.title is None for p in body.passengers):
            raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "Flights need each passenger's date of birth, gender and title")
        attempt = await booking_engine.start(session, user, quote, body, key, checkout_id=checkout_id)
        if quote.provider == "liteapi":
            return await _book_stay_sandbox(session, user, quote, body, attempt, event)
        try:
            order = await duffel.create_order(quote.external_id or "", [p.model_dump(mode="json") for p in body.passengers],
                                              quote.price_total or Decimal(0), quote.currency or "")
        except ProviderError as exc:
            return await booking_engine.fail(session, attempt, exc)
        await booking_engine.provider_booked(session, attempt, order["order_id"])
        slices = (quote.data or {}).get("slices") or [{}]
        booking = create_entity(Booking, {
            "category": "flight", "provider": "Duffel (test mode)" if not order.get("live_mode") else "Duffel",
            "title": quote.title, "confirmation_code": order.get("booking_reference"), "status": "confirmed",
            "start_at": slices[0].get("departing_at_offset"), "end_at": slices[-1].get("arriving_at_offset"),
            "price_amount": order.get("total_amount"), "price_currency": order.get("total_currency"),
            "details": {"order_id": order["order_id"], "slices": slices},
            "traveler_names": [f"{p.given_name} {p.family_name}" for p in body.passengers],
        }, trip_id=body.trip_id, updated_by=user.id)
        booking.source = "api"
        booking.offer_id = quote.id
        session.add(booking)
        await session.flush()
        if event:
            event.status = BookingStatus.confirmed
            event.booking_id = booking.id
            event.version += 1
        audit(session, body.trip_id, user.id, "booking", booking.id, "create", {"provider": "duffel", "order": order["order_id"]})
        result = {"status": "confirmed", "booking": row_to_dict(booking), "test_mode": not order.get("live_mode"),
                  "attempt_id": str(attempt.id)}
        await booking_engine.succeed(session, attempt, booking, order["order_id"], result)
        return result

    # Link-out checkout: the purchase happens on the provider's site; we only track that it's in progress.
    if event:
        event.status = BookingStatus.in_progress
        event.offer_id = quote.id
        event.version += 1
        audit(session, body.trip_id, user.id, "event", event.id, "status", {"status": "in_progress"})
    await session.commit()
    return {"status": "in_progress", "url": quote.url,
            "message": "Complete the purchase on the provider's site, then import the confirmation email to mark it confirmed."}


async def _stay_dates(session: DBSession, trip_id: uuid.UUID, event: TripEvent | None, lat: Any, lon: Any,
                      checkin: str | None, checkout: str | None) -> tuple[str | None, str | None]:
    """Check-in/out as the start of each day in the hotel's time zone (the linked item's, else the nearest stop's).
    Only the dates are known: no check-in hour is made up."""
    tz = event.timezone if event is not None and event.timezone else None
    if tz is None:
        stops = (await session.execute(select(Stop).where(Stop.trip_id == trip_id, Stop.deleted.is_(False)))).scalars().all()
        located = [s for s in stops if s.timezone and s.lat is not None and s.lon is not None]
        if located and lat is not None and lon is not None:
            tz = min(located, key=lambda s: (s.lat - float(lat)) ** 2 + (s.lon - float(lon)) ** 2).timezone
        elif any(s.timezone for s in stops):
            tz = next(s.timezone for s in stops if s.timezone)
    zone = ZoneInfo(tz) if tz else UTC
    return tuple(datetime.combine(date.fromisoformat(d[:10]), time(0), zone).isoformat() if d else None
                 for d in (checkin, checkout))  # type: ignore[return-value]


async def _book_stay_sandbox(session: DBSession, user: User, quote: Offer, body: ConfirmBody, attempt: Any,
                             event: TripEvent | None) -> dict[str, Any]:
    """LiteAPI sandbox booking of a held rate: simulated by LiteAPI, nothing is charged."""
    lead = body.passengers[0]
    holder = {"firstName": lead.given_name, "lastName": lead.family_name, "email": lead.email, "phone": lead.phone_number}
    guests = [{"occupancyNumber": 1, "firstName": lead.given_name, "lastName": lead.family_name, "email": lead.email}]
    try:
        order = await stays.liteapi_book(str((quote.data or {})["prebook_id"]), holder, guests, client_reference=str(attempt.id))
    except ProviderError as exc:
        return await booking_engine.fail(session, attempt, exc)
    await booking_engine.provider_booked(session, attempt, order["booking_id"])
    d = quote.data or {}
    start_at, end_at = await _stay_dates(session, body.trip_id, event, d.get("lat"), d.get("lon"),
                                         order.get("checkin") or d.get("check_in"), order.get("checkout") or d.get("check_out"))
    booking = create_entity(Booking, {
        "category": "stay", "provider": "LiteAPI (sandbox)", "title": quote.title,
        # The hotel's own code usually comes later; until then the LiteAPI booking id is the reference.
        "confirmation_code": order.get("hotel_confirmation_code") or order["booking_id"],
        "status": "confirmed" if order.get("status") == "CONFIRMED" else "pending",
        "start_at": start_at, "end_at": end_at,
        "price_amount": order.get("price"), "price_currency": order.get("currency"),
        "details": {"booking_id": order["booking_id"], "hotel_id": d.get("hotel_id"), "room": d.get("room"),
                    "address": d.get("address"), "sandbox": True, "dates_only": True},
        "traveler_names": [f"{lead.given_name} {lead.family_name}"],
    }, trip_id=body.trip_id, updated_by=user.id)
    booking.source = "api"
    booking.offer_id = quote.id
    session.add(booking)
    await session.flush()
    if event:
        event.status = BookingStatus.confirmed
        event.booking_id = booking.id
        event.version += 1
    audit(session, body.trip_id, user.id, "booking", booking.id, "create", {"provider": "liteapi", "order": order["booking_id"]})
    result = {"status": "confirmed", "booking": row_to_dict(booking), "test_mode": True, "attempt_id": str(attempt.id)}
    await booking_engine.succeed(session, attempt, booking, order["booking_id"], result)
    return result


# --- Multi-item checkout -------------------------------------------------------------------------------------------------

# Booked first: items whose price or seats move fastest, so a failure there costs nothing already paid.
CHECKOUT_ORDER = {"flight": 0, "train": 1, "bus": 2, "ferry": 2, "car": 3, "stay": 4, "activity": 5}


class CheckoutItem(BaseModel):
    offer_id: uuid.UUID
    event_id: uuid.UUID | None = None


class CheckoutSessionBody(BaseModel):
    trip_id: uuid.UUID
    items: list[CheckoutItem] = Field(min_length=1, max_length=12)


class CheckoutItemConfirm(BaseModel):
    confirm: bool
    expected_total: Decimal
    expected_currency: str
    passengers: list[PassengerBody] = []
    idempotency_key: str | None = Field(default=None, min_length=8, max_length=80)


def _session_view(cs: CheckoutSession) -> dict[str, Any]:
    states = [i["state"] for i in cs.items]
    confirmed = [i for i in cs.items if i["state"] == "confirmed"]
    failed = [i for i in cs.items if i["state"] in {"failed", "uncertain", "unavailable"}]
    totals: dict[str, float] = {}
    for i in cs.items:
        if i.get("price_total") is not None and i["state"] not in {"unavailable"}:
            totals[i.get("currency") or "?"] = round(totals.get(i.get("currency") or "?", 0) + i["price_total"], 2)
    view = {"id": str(cs.id), "trip_id": str(cs.trip_id), "status": cs.status, "items": cs.items, "totals": totals,
            "next": next((n for n, st in enumerate(states) if st in {"quoted", "price_changed"}), None),
            "atomic": False}
    if confirmed and failed:
        view["partial_failure"] = {
            "confirmed": [i["title"] for i in confirmed], "failed": [i["title"] for i in failed],
            "options": ["check_again", "choose_alternative", "keep_confirmed", "cancel_confirmed_with_provider"],
            "message": "Some items are booked and some aren't. Booked items stay booked: TripLune never cancels them "
                       "for you. Check the failed item again, pick an alternative, or cancel the booked ones under "
                       "each provider's terms.",
        }
    return view


@router.post("/checkout-sessions", status_code=201)
async def create_checkout_session(body: CheckoutSessionBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    """Re-check every item now, order them riskiest first and return one review with per-item prices and modes.
    Nothing is booked here; each item is then confirmed on its own (``/checkout-sessions/{id}/items/{n}/confirm``)."""
    await require_trip(session, body.trip_id, user, MemberRole.editor)
    items: list[dict[str, Any]] = []
    for it in body.items:
        offer = await session.get(Offer, it.offer_id)
        if offer is None:
            raise HTTPException(status.HTTP_404_NOT_FOUND, f"Offer {it.offer_id} not found")
        item: dict[str, Any] = {"offer_id": str(offer.id), "event_id": str(it.event_id) if it.event_id else None,
                                "title": offer.title, "category": offer.category, "provider": offer.provider,
                                "old_price": float(offer.price_total) if offer.price_total is not None else None}
        if offer.verification == Verification.unverified:
            item.update(state="quoted", mode="provider_link", quote_id=str(offer.id), url=offer.url, price_total=None,
                        currency=offer.currency)
        else:
            try:
                new, mode = await refresh(session, offer)
            except ProviderError as exc:
                item.update(state="unavailable", error=exc.message, mode=None, quote_id=None, price_total=None,
                            currency=offer.currency)
            else:
                new.trip_id = body.trip_id
                session.add(new)
                await session.flush()
                changed = offer.price_total is not None and new.price_total is not None and new.price_total != offer.price_total
                item.update(state="price_changed" if changed else "quoted", mode=mode, quote_id=str(new.id), url=new.url,
                            price_total=float(new.price_total) if new.price_total is not None else None,
                            currency=new.currency, valid_until=new.valid_until.isoformat() if new.valid_until else None,
                            requires_passengers=mode == "in_app" and new.category == "flight",
                            passenger_ids=[p.get("id") for p in (new.data or {}).get("passengers", [])])
        items.append(item)
    items.sort(key=lambda i: (CHECKOUT_ORDER.get(i["category"], 6), i.get("mode") != "in_app"))
    cs = CheckoutSession(trip_id=body.trip_id, user_id=user.id, items=items, status="open")
    session.add(cs)
    await session.commit()
    return _session_view(cs)


@router.get("/checkout-sessions/{session_id}")
async def get_checkout_session(session_id: uuid.UUID, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    cs = await session.get(CheckoutSession, session_id)
    if cs is None or cs.user_id != user.id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Checkout not found")
    return _session_view(cs)


@router.post("/checkout-sessions/{session_id}/items/{index}/confirm")
async def confirm_checkout_item(session_id: uuid.UUID, index: int, body: CheckoutItemConfirm, user: CurrentUser,
                                session: DBSession) -> dict[str, Any]:
    """Confirm one item of a checkout at the exact price shown. Failures are recorded on the item; confirmed items
    are never rolled back automatically."""
    cs = await session.get(CheckoutSession, session_id)
    if cs is None or cs.user_id != user.id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Checkout not found")
    if not 0 <= index < len(cs.items):
        raise HTTPException(status.HTTP_404_NOT_FOUND, "No such item")
    item = dict(cs.items[index])
    if item["state"] == "confirmed":
        return {"item": item, "checkout": _session_view(cs), "replayed": True}
    if not item.get("quote_id"):
        raise HTTPException(status.HTTP_409_CONFLICT, "This item is unavailable; check it again or choose an alternative")
    confirm = ConfirmBody(trip_id=cs.trip_id, event_id=item.get("event_id"), confirm=body.confirm,
                          expected_total=body.expected_total, expected_currency=body.expected_currency,
                          passengers=body.passengers, idempotency_key=body.idempotency_key)
    try:
        result = await confirm_quote(session, user, uuid.UUID(item["quote_id"]), confirm,
                                     key=body.idempotency_key or f"cs:{session_id}:{index}", checkout_id=session_id)
    except HTTPException as exc:
        detail = exc.detail if isinstance(exc.detail, dict) else {"message": exc.detail}
        if exc.status_code in {400, 422}:
            raise
        await session.rollback()
        cs = await session.get(CheckoutSession, session_id)
        state = detail.get("status") if detail.get("status") in {"uncertain", "processing"} else "failed"
        if exc.status_code == 409 and "price" in str(detail.get("message", "")).lower():
            state = "price_changed"
        item = {**cs.items[index], "state": state, "error": detail.get("message")}
        _store_item(cs, index, item)
        await session.commit()
        return JSONResponse(status_code=exc.status_code, content={"item": item, "checkout": _session_view(cs)})
    cs = await session.get(CheckoutSession, session_id)
    item = {**cs.items[index], "state": "confirmed" if result["status"] == "confirmed" else "in_progress",
            "booking_id": (result.get("booking") or {}).get("id"), "url": result.get("url") or item.get("url")}
    _store_item(cs, index, item)
    await session.commit()
    return {"item": item, "result": result, "checkout": _session_view(cs)}


def _store_item(cs: CheckoutSession, index: int, item: dict[str, Any]) -> None:
    items = list(cs.items)
    items[index] = jsonable(item)
    cs.items = items
    states = {i["state"] for i in items}
    if states <= {"confirmed", "in_progress"}:
        cs.status = "completed"
    elif "confirmed" in states and states & {"failed", "uncertain", "unavailable"}:
        cs.status = "partial"
    else:
        cs.status = "open"


# --- Import ----------------------------------------------------------------------------------------------------------------


class ImportText(BaseModel):
    text: str = Field(min_length=5, max_length=200_000)
    html: str | None = Field(default=None, max_length=2_000_000)
    trip_id: uuid.UUID | None = None


async def _duplicates(session: DBSession, trip_id: uuid.UUID | None, items: list[dict[str, Any]]) -> None:
    if not trip_id:
        return
    keys = [i["dedupe_key"] for i in items]
    existing = (await session.execute(select(Booking).where(Booking.trip_id == trip_id, Booking.dedupe_key.in_(keys),
                                                            Booking.deleted.is_(False)))).scalars().all()
    found = {b.dedupe_key: str(b.id) for b in existing}
    for item in items:
        item["duplicate_of"] = found.get(item["dedupe_key"])


@router.post("/imports/text")
async def import_text(body: ImportText, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    await ratelimit.enforce(str(user.id), "imports", limit=60, window_s=600)
    if body.trip_id:
        await require_trip(session, body.trip_id, user, MemberRole.editor)
    items = importer.extract(body.text, body.html)
    await _duplicates(session, body.trip_id, items)
    return {"items": items, "document_id": None}


@router.post("/imports/file")
async def import_file(user: CurrentUser, session: DBSession, file: UploadFile = File(...),
                      trip_id: uuid.UUID | None = Form(None), ocr_text: str | None = Form(None)) -> dict[str, Any]:
    await ratelimit.enforce(str(user.id), "imports", limit=60, window_s=600)
    if trip_id:
        await require_trip(session, trip_id, user, MemberRole.editor)
    data = await file.read()
    if len(data) > get_settings().max_upload_mb * 1024 * 1024:
        raise HTTPException(status.HTTP_413_REQUEST_ENTITY_TOO_LARGE, "File too large")
    ctype = file.content_type or "application/octet-stream"
    allowed = ("application/pdf", "message/rfc822", "text/plain", "text/html", "image/jpeg", "image/png", "image/heic")
    if ctype not in allowed and not (file.filename or "").lower().endswith((".eml", ".pdf", ".txt", ".html")):
        raise HTTPException(status.HTTP_415_UNSUPPORTED_MEDIA_TYPE, "Unsupported file type")
    if ctype.startswith("image/"):
        if not ocr_text:
            raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY,
                                "Images are read on the device (Live Text/Vision); send the recognised text as ocr_text")
        text, raw_html = ocr_text, None
    else:
        try:
            text, raw_html = importer.read_source(data, ctype, file.filename or "")
        except Exception as exc:  # noqa: BLE001 - malformed PDFs/emails
            raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, f"Couldn't read the file: {type(exc).__name__}") from exc
    key, digest = await asyncio.to_thread(storage.save, data)
    doc = Document(owner_id=user.id, trip_id=trip_id, kind="confirmation", filename=(file.filename or "upload")[:255],
                   content_type=ctype, size_bytes=len(data), sha256=digest, storage_key=key)
    session.add(doc)
    items = importer.extract(text, raw_html)
    doc.extracted = jsonable({"items": items})
    await session.flush()
    await _duplicates(session, trip_id, items)
    await session.commit()
    return {"items": items, "document_id": str(doc.id), "text_preview": text[:500]}


class ConfirmImport(BaseModel):
    trip_id: uuid.UUID
    document_id: uuid.UUID | None = None
    items: list[dict[str, Any]] = Field(min_length=1, max_length=20)


KIND_FOR = {"flight": "flight", "stay": "stay", "train": "train", "bus": "bus", "activity": "activity", "tour": "tour",
            "restaurant": "restaurant", "car_rental": "car_rental", "transfer": "transfer", "ferry": "ferry"}


@router.post("/imports/confirm", status_code=201)
async def confirm_import(body: ConfirmImport, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    """Create bookings + itinerary items from reviewed import results (values possibly corrected by the user)."""
    await require_trip(session, body.trip_id, user, MemberRole.editor)
    created = []
    for item in body.items:
        fields = {k: (v.get("value") if isinstance(v, dict) else v) for k, v in (item.get("fields") or {}).items()}
        category = item.get("category", "other")
        key = item.get("dedupe_key") or importer.dedupe_key({"category": category, "fields": {k: {"value": v} for k, v in fields.items()}})
        dup = (await session.execute(select(Booking).where(Booking.trip_id == body.trip_id, Booking.dedupe_key == key,
                                                           Booking.deleted.is_(False)))).scalar_one_or_none()
        if dup:
            created.append({"status": "duplicate", "booking_id": str(dup.id)})
            continue
        title = fields.get("title") or category.title()
        booking = create_entity(Booking, {
            "category": category, "provider": fields.get("provider"), "title": title[:300],
            "confirmation_code": fields.get("confirmation_code"), "status": "confirmed",
            "start_at": _with_tz(fields.get("start_at")), "end_at": _with_tz(fields.get("end_at")),
            "price_amount": fields.get("price_amount"), "price_currency": fields.get("price_currency"),
            "details": {k: v for k, v in fields.items() if k in {"flight_number", "origin", "destination", "address", "status"}},
            "traveler_names": fields.get("traveler_names") or [], "manage_url": fields.get("manage_url"),
        }, trip_id=body.trip_id, updated_by=user.id)
        booking.source = "import"
        booking.source_document_id = body.document_id
        booking.dedupe_key = key
        session.add(booking)
        await session.flush()
        event = create_entity(TripEvent, {
            "kind": KIND_FOR.get(category, "other"), "title": title[:300], "start_at": _with_tz(fields.get("start_at")),
            "end_at": _with_tz(fields.get("end_at")), "status": "confirmed", "flexibility": "fixed",
            "price_amount": fields.get("price_amount"), "price_currency": fields.get("price_currency"),
            "location": {"name": fields.get("address") or fields.get("origin")} if (fields.get("address") or fields.get("origin")) else None,
            "end_location": {"name": fields.get("destination")} if fields.get("destination") else None,
            "notes": f"Confirmation {fields.get('confirmation_code')}" if fields.get("confirmation_code") else None,
        }, trip_id=body.trip_id, created_by=user.id, updated_by=user.id)
        event.booking_id = booking.id
        session.add(event)
        await session.flush()
        audit(session, body.trip_id, user.id, "booking", booking.id, "import", {"title": title}, actor_kind="import")
        created.append({"status": "created", "booking_id": str(booking.id), "event_id": str(event.id)})
    if body.document_id:
        doc = await session.get(Document, body.document_id)
        if doc and doc.owner_id == user.id:
            doc.trip_id = body.trip_id
    await session.commit()
    return {"results": created}


def _with_tz(value: Any) -> str | None:
    """Imported times without an offset are kept as wall-clock times in UTC notation and flagged in the UI."""
    if not value:
        return None
    text = str(value)
    if re.fullmatch(r"\d{4}-\d{2}-\d{2}", text):
        return f"{text}T12:00:00+00:00"
    parsed = datetime.fromisoformat(text)
    return (parsed if parsed.tzinfo else parsed.replace(tzinfo=UTC)).isoformat()


@router.post("/inbound-email", include_in_schema=False)
async def inbound_email(payload: dict[str, Any], session: DBSession, x_triplune_signature: str | None = Header(None)) -> dict[str, Any]:
    """Webhook for forwarded confirmations (e.g. trips+<token>@in.triplune.app via a mail provider)."""
    secret = get_settings().inbound_webhook_secret
    if secret is None or not x_triplune_signature or not hmac.compare_digest(x_triplune_signature, secret.get_secret_value()):
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Bad signature")
    recipient = str(payload.get("to", ""))
    m = re.search(r"trips\+([a-f0-9-]{36})@", recipient)
    user = await session.get(User, uuid.UUID(m.group(1))) if m else None
    if user is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Unknown recipient")
    text = payload.get("text") or importer.html_to_text(payload.get("html") or "")
    items = importer.extract(text, payload.get("html"))
    data = (payload.get("html") or text).encode()
    key, digest = await asyncio.to_thread(storage.save, data)
    doc = Document(owner_id=user.id, kind="email", filename=(payload.get("subject") or "email")[:255], content_type="text/html",
                   size_bytes=len(data), sha256=digest, storage_key=key, extracted=jsonable({"items": items}))
    session.add(doc)
    await notify.notify(session, user.id, "import_ready", "Confirmation received",
                        f"{len(items)} reservation(s) found in “{payload.get('subject', 'your email')}”. Review to add them.",
                        data={"document_id": str(doc.id)})
    await session.commit()
    return {"items": len(items)}


# --- Documents -------------------------------------------------------------------------------------------------------------


@router.get("/trips/{trip_id}/documents")
async def list_documents(trip_id: uuid.UUID, user: CurrentUser, session: DBSession) -> list[dict[str, Any]]:
    await require_trip(session, trip_id, user)
    rows = (await session.execute(select(Document).where(Document.trip_id == trip_id))).scalars().all()
    return [row_to_dict(d, exclude={"storage_key"}) for d in rows]


@router.post("/trips/{trip_id}/documents", status_code=201)
async def upload_document(trip_id: uuid.UUID, user: CurrentUser, session: DBSession, file: UploadFile = File(...),
                          kind: str = Form("other")) -> dict[str, Any]:
    await require_trip(session, trip_id, user, MemberRole.editor)
    data = await file.read()
    if len(data) > get_settings().max_upload_mb * 1024 * 1024:
        raise HTTPException(status.HTTP_413_REQUEST_ENTITY_TOO_LARGE, "File too large")
    key, digest = await asyncio.to_thread(storage.save, data)
    doc = Document(owner_id=user.id, trip_id=trip_id, kind=kind[:32], filename=(file.filename or "document")[:255],
                   content_type=file.content_type or "application/octet-stream", size_bytes=len(data), sha256=digest,
                   storage_key=key)
    session.add(doc)
    await session.commit()
    return row_to_dict(doc, exclude={"storage_key"})


@router.get("/documents/{document_id}/content")
async def download_document(document_id: uuid.UUID, user: CurrentUser, session: DBSession) -> Response:
    doc = await session.get(Document, document_id)
    if doc is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Document not found")
    if doc.owner_id != user.id:
        if not doc.trip_id:
            raise HTTPException(status.HTTP_404_NOT_FOUND, "Document not found")
        await require_trip(session, doc.trip_id, user)
    return Response(await asyncio.to_thread(storage.read, doc.storage_key), media_type=doc.content_type,
                    headers={"Content-Disposition": f'attachment; filename="{doc.filename}"', "Cache-Control": "private, no-store"})


@router.delete("/documents/{document_id}", status_code=204)
async def delete_document(document_id: uuid.UUID, user: CurrentUser, session: DBSession) -> None:
    doc = await session.get(Document, document_id)
    if doc is None or doc.owner_id != user.id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Document not found")
    await asyncio.to_thread(storage.remove, doc.storage_key)
    await session.delete(doc)
    await session.commit()


# --- Price watches ------------------------------------------------------------------------------------------------------


class WatchBody(BaseModel):
    trip_id: uuid.UUID | None = None
    origin: str = Field(min_length=3, max_length=3)
    destination: str = Field(min_length=3, max_length=3)
    depart_date: date
    return_date: date | None = None
    adults: int = Field(default=1, ge=1, le=9)
    target_price: Decimal | None = None


@router.post("/price-watches", status_code=201)
async def create_watch(body: WatchBody, user: CurrentUser, session: DBSession) -> dict[str, Any]:
    if not duffel.configured():
        raise HTTPException(status.HTTP_409_CONFLICT,
                            "Price watching needs a live flight price source (Duffel). It's not configured on this server.")
    if body.trip_id:
        await require_trip(session, body.trip_id, user)
    watch = PriceWatch(user_id=user.id, trip_id=body.trip_id, category="flight", provider="duffel",
                       query=jsonable(body.model_dump(exclude={"trip_id", "target_price"})), target_price=body.target_price)
    session.add(watch)
    await session.commit()
    return row_to_dict(watch)


@router.get("/price-watches")
async def list_watches(user: CurrentUser, session: DBSession) -> list[dict[str, Any]]:
    rows = (await session.execute(select(PriceWatch).where(PriceWatch.user_id == user.id, PriceWatch.active.is_(True)))).scalars().all()
    return [row_to_dict(r) for r in rows]


@router.delete("/price-watches/{watch_id}", status_code=204)
async def delete_watch(watch_id: uuid.UUID, user: CurrentUser, session: DBSession) -> None:
    w = await session.get(PriceWatch, watch_id)
    if w is None or w.user_id != user.id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Watch not found")
    w.active = False
    await session.commit()


@router.post("/price-watches/check")
async def check_watches(user: CurrentUser, session: DBSession) -> list[dict[str, Any]]:
    """Re-price the user's watches now (a scheduled worker calls the same logic in production)."""
    rows = (await session.execute(select(PriceWatch).where(PriceWatch.user_id == user.id, PriceWatch.active.is_(True)))).scalars().all()
    out = []
    for w in rows:
        q = w.query
        try:
            offers = await duffel.search(origin=q["origin"], destination=q["destination"], depart=date.fromisoformat(q["depart_date"]),
                                         return_date=date.fromisoformat(q["return_date"]) if q.get("return_date") else None,
                                         adults=q.get("adults", 1), limit=5)
        except ProviderError as exc:
            out.append({"id": str(w.id), "error": exc.as_dict()})
            continue
        if not offers:
            continue
        best = min(offers, key=lambda o: o.price_total or Decimal("1e9"))
        previous = w.last_price
        w.last_price = best.price_total
        w.currency = best.currency
        w.last_checked_at = datetime.now(UTC)
        w.history = [*(w.history or []), {"at": w.last_checked_at.isoformat(), "price": float(best.price_total or 0)}][-60:]
        dropped = previous is not None and best.price_total is not None and best.price_total < previous
        hit = w.target_price is not None and best.price_total is not None and best.price_total <= w.target_price
        if dropped or hit:
            await notify.notify(session, user.id, "price_drop", "Price drop",
                                f"{q['origin']}→{q['destination']} now {best.price_total} {best.currency}"
                                + (f" (was {previous})" if previous else ""), trip_id=w.trip_id, data={"watch_id": str(w.id)})
        out.append({"id": str(w.id), "price": float(best.price_total or 0), "currency": best.currency, "dropped": dropped,
                    "target_hit": hit})
    await session.commit()
    return out
