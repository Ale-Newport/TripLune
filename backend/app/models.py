"""Relational model.

Three kinds of travel data are kept strictly apart:

* Itinerary data (``Trip``, ``Stop``, ``TripEvent``…) — freely editable by the trip's members.
* Commercial data (``Offer``) — written only by provider adapters, immutable once stored, always carrying its source,
  check time, validity and verification level. The model can reference an offer but never edit its price.
* Reservations (``Booking``) — confirmed (or in-progress) bookings, from an API, an imported confirmation or manual entry.
"""

from __future__ import annotations

import enum
import uuid
from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import (
    JSON,
    Boolean,
    Date,
    DateTime,
    Enum,
    Float,
    ForeignKey,
    Index,
    Integer,
    Numeric,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.db import Base, Timestamped, utcnow

JSONType = JSON().with_variant(JSONB(), "postgresql")


def new_id() -> uuid.UUID:
    return uuid.uuid4()


class TripStatus(enum.StrEnum):
    idea = "idea"
    planning = "planning"
    booked = "booked"
    active = "active"
    completed = "completed"
    archived = "archived"


class MemberRole(enum.StrEnum):
    owner = "owner"
    editor = "editor"
    viewer = "viewer"


class EventKind(enum.StrEnum):
    flight = "flight"
    stay = "stay"
    train = "train"
    bus = "bus"
    ferry = "ferry"
    cruise = "cruise"
    car_rental = "car_rental"
    transfer = "transfer"
    drive = "drive"
    activity = "activity"
    tour = "tour"
    restaurant = "restaurant"
    nightlife = "nightlife"
    shopping = "shopping"
    rest = "rest"
    insurance = "insurance"
    note = "note"
    other = "other"


class BookingStatus(enum.StrEnum):
    """Lifecycle shared by itinerary items and bookings. An opened checkout is ``in_progress``, never ``confirmed``."""

    proposal = "proposal"
    selected = "selected"
    pending = "pending"
    in_progress = "in_progress"
    confirmed = "confirmed"
    cancelled = "cancelled"


class Verification(enum.StrEnum):
    live = "live"  # fetched from the provider's availability/pricing API within its validity window
    cached = "cached"  # provider data, but served from cache or a cached-price API
    observed = "observed"  # read from the provider's page the user had open in the app, at checked_at (no API)
    estimate = "estimate"  # computed by TripLune (e.g. distance-based fare/time estimate)
    unverified = "unverified"  # no price/availability; link-out only


class JobStatus(enum.StrEnum):
    queued = "queued"
    running = "running"
    succeeded = "succeeded"
    partial = "partial"  # finished, but some providers failed
    failed = "failed"
    cancelled = "cancelled"


# --- Users -------------------------------------------------------------------------------------------------------------


class User(Timestamped, Base):
    __tablename__ = "users"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    email: Mapped[str | None] = mapped_column(String(320), index=True)
    display_name: Mapped[str] = mapped_column(String(120), default="Traveller")
    avatar_emoji: Mapped[str | None] = mapped_column(String(16))
    apple_sub: Mapped[str | None] = mapped_column(String(255), unique=True)
    dev_handle: Mapped[str | None] = mapped_column(String(120), unique=True)
    locale: Mapped[str] = mapped_column(String(16), default="en")
    currency: Mapped[str] = mapped_column(String(3), default="EUR")
    ai_mode: Mapped[str] = mapped_column(String(24), default="none")  # none | byok | managed | siwc
    deleted_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    profile: Mapped[TravelerProfile | None] = relationship(back_populates="user", uselist=False, lazy="selectin")


class TravelerProfile(Timestamped, Base):
    """Reusable traveller preferences; every field optional and collected progressively."""

    __tablename__ = "traveler_profiles"

    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    data: Mapped[dict] = mapped_column(JSONType, default=dict)
    user: Mapped[User] = relationship(back_populates="profile")


class Credential(Timestamped, Base):
    """Encrypted third-party secret owned by a user (BYOK OpenAI key, SIWC tokens). Never returned by the API."""

    __tablename__ = "credentials"
    __table_args__ = (UniqueConstraint("user_id", "kind"),)

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    kind: Mapped[str] = mapped_column(String(40))
    ciphertext: Mapped[str] = mapped_column(Text)
    hint: Mapped[str | None] = mapped_column(String(16))  # e.g. last 4 chars, for display
    expires_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    last_used_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class RefreshToken(Base):
    __tablename__ = "refresh_tokens"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    revoked: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Device(Timestamped, Base):
    __tablename__ = "devices"
    __table_args__ = (UniqueConstraint("apns_token"),)

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    apns_token: Mapped[str] = mapped_column(String(200))
    environment: Mapped[str] = mapped_column(String(16), default="sandbox")


class AIUsage(Base):
    __tablename__ = "ai_usage"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    provider: Mapped[str] = mapped_column(String(24))
    model: Mapped[str] = mapped_column(String(64))
    input_tokens: Mapped[int] = mapped_column(Integer, default=0)
    output_tokens: Mapped[int] = mapped_column(Integer, default=0)
    cost_usd: Mapped[float] = mapped_column(Float, default=0.0)
    at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, index=True)


# --- Trips -------------------------------------------------------------------------------------------------------------


class Versioned:
    """Optimistic concurrency with field-level merge (see app.services.sync)."""

    version: Mapped[int] = mapped_column(Integer, default=1)
    field_versions: Mapped[dict] = mapped_column(JSONType, default=dict)
    deleted: Mapped[bool] = mapped_column(Boolean, default=False)
    updated_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))


class Trip(Versioned, Timestamped, Base):
    __tablename__ = "trips"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    owner_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    title: Mapped[str] = mapped_column(String(200))
    status: Mapped[TripStatus] = mapped_column(Enum(TripStatus, native_enum=False), default=TripStatus.planning)
    kind: Mapped[str | None] = mapped_column(String(40))  # romantic, family, business, interrail, road_trip, ski…
    start_date: Mapped[date | None] = mapped_column(Date)
    end_date: Mapped[date | None] = mapped_column(Date)
    flexible_dates: Mapped[dict | None] = mapped_column(JSONType)  # {"month": "2027-03", "nights": [3, 4]}
    origin: Mapped[dict | None] = mapped_column(JSONType)  # {"name", "lat", "lon", "airports": [...]}
    return_to: Mapped[dict | None] = mapped_column(JSONType)
    budget_total: Mapped[Decimal | None] = mapped_column(Numeric(12, 2))
    budget_by_category: Mapped[dict | None] = mapped_column(JSONType)
    currency: Mapped[str] = mapped_column(String(3), default="EUR")
    pace: Mapped[str | None] = mapped_column(String(16))  # relaxed | balanced | intense
    cover: Mapped[dict | None] = mapped_column(JSONType)  # {"url", "attribution", "license", "kind": "photo|illustration"}
    notes: Mapped[str | None] = mapped_column(Text)
    variant_of: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("trips.id", ondelete="SET NULL"))
    variant_label: Mapped[str | None] = mapped_column(String(40))

    stops: Mapped[list[Stop]] = relationship(back_populates="trip", lazy="selectin", order_by="Stop.position")
    members: Mapped[list[TripMember]] = relationship(back_populates="trip", lazy="selectin")


class TripMember(Base):
    __tablename__ = "trip_members"

    trip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    role: Mapped[MemberRole] = mapped_column(Enum(MemberRole, native_enum=False), default=MemberRole.editor)
    joined_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    trip: Mapped[Trip] = relationship(back_populates="members")


class TripInvite(Base):
    __tablename__ = "trip_invites"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    trip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"), index=True)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)
    role: Mapped[MemberRole] = mapped_column(Enum(MemberRole, native_enum=False), default=MemberRole.editor)
    created_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    max_uses: Mapped[int] = mapped_column(Integer, default=10)
    uses: Mapped[int] = mapped_column(Integer, default=0)
    revoked: Mapped[bool] = mapped_column(Boolean, default=False)


class ShareLink(Base):
    """Read-only public link with privacy filters (hide stays, blur exact locations, expiry)."""

    __tablename__ = "share_links"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    trip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"), index=True)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)
    options: Mapped[dict] = mapped_column(JSONType, default=dict)
    created_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    expires_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    revoked: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Stop(Versioned, Timestamped, Base):
    """A destination within a trip (city, region, national park…)."""

    __tablename__ = "stops"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    trip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"), index=True)
    position: Mapped[int] = mapped_column(Integer, default=0)
    name: Mapped[str] = mapped_column(String(200))
    country_code: Mapped[str | None] = mapped_column(String(2))
    lat: Mapped[float | None] = mapped_column(Float)
    lon: Mapped[float | None] = mapped_column(Float)
    timezone: Mapped[str | None] = mapped_column(String(64))
    arrive_date: Mapped[date | None] = mapped_column(Date)
    depart_date: Mapped[date | None] = mapped_column(Date)
    image: Mapped[dict | None] = mapped_column(JSONType)

    trip: Mapped[Trip] = relationship(back_populates="stops")


class Traveler(Versioned, Timestamped, Base):
    """A person on the trip. May or may not be an app user; may join/leave on different dates."""

    __tablename__ = "travelers"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    trip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"), index=True)
    user_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    name: Mapped[str] = mapped_column(String(120))
    emoji: Mapped[str | None] = mapped_column(String(16))
    is_child: Mapped[bool] = mapped_column(Boolean, default=False)
    origin: Mapped[str | None] = mapped_column(String(120))
    arrive_date: Mapped[date | None] = mapped_column(Date)
    depart_date: Mapped[date | None] = mapped_column(Date)


class TripEvent(Versioned, Timestamped, Base):
    __tablename__ = "trip_events"
    __table_args__ = (Index("ix_trip_events_trip_start", "trip_id", "start_at"),)

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    trip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"))
    stop_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("stops.id", ondelete="SET NULL"))
    kind: Mapped[EventKind] = mapped_column(Enum(EventKind, native_enum=False), default=EventKind.activity)
    title: Mapped[str] = mapped_column(String(300))
    description: Mapped[str | None] = mapped_column(Text)
    start_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    end_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    timezone: Mapped[str | None] = mapped_column(String(64))
    all_day: Mapped[bool] = mapped_column(Boolean, default=False)
    duration_minutes: Mapped[int | None] = mapped_column(Integer)
    location: Mapped[dict | None] = mapped_column(JSONType)  # {"name","address","lat","lon","source","source_id"}
    end_location: Mapped[dict | None] = mapped_column(JSONType)  # for transport legs
    price_amount: Mapped[Decimal | None] = mapped_column(Numeric(12, 2))
    price_currency: Mapped[str | None] = mapped_column(String(3))
    status: Mapped[BookingStatus] = mapped_column(Enum(BookingStatus, native_enum=False), default=BookingStatus.proposal)
    priority: Mapped[int] = mapped_column(Integer, default=2)  # 1 must, 2 normal, 3 nice-to-have
    flexibility: Mapped[str] = mapped_column(String(16), default="flexible")  # fixed | flexible | optional
    indoor: Mapped[bool | None] = mapped_column(Boolean)
    links: Mapped[list] = mapped_column(JSONType, default=list)
    notes: Mapped[str | None] = mapped_column(Text)
    participant_ids: Mapped[list] = mapped_column(JSONType, default=list)
    alternatives: Mapped[list] = mapped_column(JSONType, default=list)
    transport_to_next: Mapped[dict | None] = mapped_column(JSONType)  # {"mode","minutes","meters","source"}
    images: Mapped[list] = mapped_column(JSONType, default=list)
    offer_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("offers.id", ondelete="SET NULL"))
    booking_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("bookings.id", ondelete="SET NULL"))
    confirmation_code: Mapped[str | None] = mapped_column(String(80))
    created_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))


class TripSnapshot(Base):
    """Full JSON snapshot of a trip for version history / restore."""

    __tablename__ = "trip_snapshots"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    trip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"), index=True)
    label: Mapped[str] = mapped_column(String(120))
    data: Mapped[dict] = mapped_column(JSONType)
    created_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


# --- Commercial data -------------------------------------------------------------------------------------------------


class Offer(Base):
    """A priced (or explicitly unpriced) result from a provider. Immutable: re-checks create a new row."""

    __tablename__ = "offers"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    job_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("agent_jobs.id", ondelete="SET NULL"), index=True)
    trip_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("trips.id", ondelete="SET NULL"), index=True)
    supersedes: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("offers.id", ondelete="SET NULL"))
    category: Mapped[str] = mapped_column(String(24))  # flight | stay | experience | transport | car | restaurant
    provider: Mapped[str] = mapped_column(String(40))
    external_id: Mapped[str | None] = mapped_column(Text)  # LiteAPI rate ids are over 1,000 characters
    title: Mapped[str] = mapped_column(String(300))
    url: Mapped[str | None] = mapped_column(Text)
    price_total: Mapped[Decimal | None] = mapped_column(Numeric(12, 2))
    currency: Mapped[str | None] = mapped_column(String(3))
    price_breakdown: Mapped[dict | None] = mapped_column(JSONType)
    taxes_included: Mapped[bool | None] = mapped_column(Boolean)
    party_size: Mapped[int | None] = mapped_column(Integer)
    checked_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    valid_until: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    availability: Mapped[str] = mapped_column(String(24), default="unknown")  # available | sold_out | unknown
    verification: Mapped[Verification] = mapped_column(Enum(Verification, native_enum=False))
    cancellation: Mapped[dict | None] = mapped_column(JSONType)
    inclusions: Mapped[dict | None] = mapped_column(JSONType)  # baggage, breakfast, …
    data: Mapped[dict] = mapped_column(JSONType, default=dict)  # normalised category-specific fields
    images: Mapped[list] = mapped_column(JSONType, default=list)  # only images supplied by the provider for this item
    score: Mapped[dict | None] = mapped_column(JSONType)
    evidence: Mapped[dict | None] = mapped_column(JSONType)  # Travel Evidence Protocol record (app/services/evidence.py)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Booking(Versioned, Timestamped, Base):
    __tablename__ = "bookings"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    trip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"), index=True)
    category: Mapped[str] = mapped_column(String(24))
    provider: Mapped[str | None] = mapped_column(String(80))
    title: Mapped[str] = mapped_column(String(300))
    confirmation_code: Mapped[str | None] = mapped_column(String(80))
    status: Mapped[BookingStatus] = mapped_column(Enum(BookingStatus, native_enum=False), default=BookingStatus.confirmed)
    start_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    end_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    price_amount: Mapped[Decimal | None] = mapped_column(Numeric(12, 2))
    price_currency: Mapped[str | None] = mapped_column(String(3))
    details: Mapped[dict] = mapped_column(JSONType, default=dict)
    traveler_names: Mapped[list] = mapped_column(JSONType, default=list)
    source: Mapped[str] = mapped_column(String(24), default="manual")  # manual | import | api | email
    source_document_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("documents.id", ondelete="SET NULL"))
    offer_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("offers.id", ondelete="SET NULL"))
    dedupe_key: Mapped[str | None] = mapped_column(String(128), index=True)
    manage_url: Mapped[str | None] = mapped_column(Text)


class AttemptState(enum.StrEnum):
    started = "started"  # provider call in flight
    succeeded = "succeeded"  # provider confirmed; booking row exists
    rejected = "rejected"  # provider refused before creating anything (safe to try again with a new key)
    uncertain = "uncertain"  # no answer (timeout/network): may or may not exist at the provider — never replayed


class BookingAttempt(Timestamped, Base):
    """One request to book one quote. The idempotency key makes retries return the first outcome instead of booking
    (and charging) twice; an uncertain outcome waits for the user/reconciliation and is never replayed automatically.
    Stores no passenger or payment details — only a fingerprint of what was confirmed."""

    __tablename__ = "booking_attempts"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    idempotency_key: Mapped[str] = mapped_column(String(80), unique=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    trip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"), index=True)
    quote_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("offers.id", ondelete="CASCADE"), index=True)
    checkout_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("checkout_sessions.id", ondelete="SET NULL"), index=True)
    provider: Mapped[str] = mapped_column(String(40))
    fingerprint: Mapped[str] = mapped_column(String(64))
    state: Mapped[AttemptState] = mapped_column(Enum(AttemptState, native_enum=False), default=AttemptState.started)
    provider_reference: Mapped[str | None] = mapped_column(String(120))
    booking_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("bookings.id", ondelete="SET NULL"))
    error: Mapped[str | None] = mapped_column(String(300))
    response: Mapped[dict | None] = mapped_column(JSONType)


class CheckoutSession(Timestamped, Base):
    """Several items of one trip booked as a sequence (riskiest first), with per-item state and partial-failure options.
    Items are never assumed atomic: a confirmed item stays confirmed if a later one fails."""

    __tablename__ = "checkout_sessions"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    trip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"), index=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    items: Mapped[list] = mapped_column(JSONType, default=list)
    status: Mapped[str] = mapped_column(String(24), default="open")  # open | partial | completed | cancelled


class Document(Timestamped, Base):
    __tablename__ = "documents"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    owner_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    trip_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"), index=True)
    kind: Mapped[str] = mapped_column(String(32), default="confirmation")
    filename: Mapped[str] = mapped_column(String(255))
    content_type: Mapped[str] = mapped_column(String(120))
    size_bytes: Mapped[int] = mapped_column(Integer)
    sha256: Mapped[str] = mapped_column(String(64), index=True)
    storage_key: Mapped[str] = mapped_column(String(255))
    extracted: Mapped[dict | None] = mapped_column(JSONType)


class PriceWatch(Timestamped, Base):
    __tablename__ = "price_watches"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    trip_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"))
    category: Mapped[str] = mapped_column(String(24))
    provider: Mapped[str] = mapped_column(String(40))
    query: Mapped[dict] = mapped_column(JSONType)
    target_price: Mapped[Decimal | None] = mapped_column(Numeric(12, 2))
    last_price: Mapped[Decimal | None] = mapped_column(Numeric(12, 2))
    currency: Mapped[str | None] = mapped_column(String(3))
    last_checked_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    active: Mapped[bool] = mapped_column(Boolean, default=True)
    history: Mapped[list] = mapped_column(JSONType, default=list)


# --- Money ---------------------------------------------------------------------------------------------------------------


class Expense(Versioned, Timestamped, Base):
    __tablename__ = "expenses"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    trip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"), index=True)
    title: Mapped[str] = mapped_column(String(200))
    category: Mapped[str] = mapped_column(String(24), default="other")
    amount: Mapped[Decimal] = mapped_column(Numeric(12, 2))
    currency: Mapped[str] = mapped_column(String(3))
    fx_rate_to_trip: Mapped[Decimal | None] = mapped_column(Numeric(18, 8))
    paid_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("travelers.id", ondelete="SET NULL"))
    split: Mapped[dict] = mapped_column(JSONType, default=dict)  # {"mode": "equal|exact|shares|percent", "parts": {...}}
    spent_on: Mapped[date | None] = mapped_column(Date)
    event_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("trip_events.id", ondelete="SET NULL"))
    receipt_document_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("documents.id", ondelete="SET NULL"))
    is_settlement: Mapped[bool] = mapped_column(Boolean, default=False)


# --- Collaboration ---------------------------------------------------------------------------------------------------------


class Poll(Timestamped, Base):
    __tablename__ = "polls"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    trip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"), index=True)
    question: Mapped[str] = mapped_column(String(300))
    kind: Mapped[str] = mapped_column(String(24), default="generic")  # destination | stay | activity | date | generic
    options: Mapped[list] = mapped_column(JSONType, default=list)  # [{"id","label","offer_id"?,"event_id"?,"image"?}]
    multiple: Mapped[bool] = mapped_column(Boolean, default=False)
    closes_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    closed: Mapped[bool] = mapped_column(Boolean, default=False)
    created_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))


class Vote(Base):
    __tablename__ = "votes"

    poll_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("polls.id", ondelete="CASCADE"), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    option_ids: Mapped[list] = mapped_column(JSONType, default=list)
    at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Comment(Base):
    __tablename__ = "comments"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    trip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"), index=True)
    target_type: Mapped[str] = mapped_column(String(24), default="trip")
    target_id: Mapped[uuid.UUID | None] = mapped_column()
    author_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    body: Mapped[str] = mapped_column(Text)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class AuditEntry(Base):
    __tablename__ = "audit_log"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    trip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"), index=True)
    actor_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    actor_kind: Mapped[str] = mapped_column(String(16), default="user")  # user | assistant | import | system
    entity: Mapped[str] = mapped_column(String(32))
    entity_id: Mapped[uuid.UUID | None] = mapped_column()
    action: Mapped[str] = mapped_column(String(24))
    changes: Mapped[dict] = mapped_column(JSONType, default=dict)
    at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, index=True)


# --- Agents ----------------------------------------------------------------------------------------------------------------


class AgentJob(Timestamped, Base):
    __tablename__ = "agent_jobs"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    trip_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("trips.id", ondelete="SET NULL"))
    conversation_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("conversations.id", ondelete="SET NULL"))
    kind: Mapped[str] = mapped_column(String(32))  # assistant | search | plan | replan | import
    status: Mapped[JobStatus] = mapped_column(Enum(JobStatus, native_enum=False), default=JobStatus.queued)
    request: Mapped[dict] = mapped_column(JSONType, default=dict)
    plan: Mapped[dict | None] = mapped_column(JSONType)
    progress: Mapped[float] = mapped_column(Float, default=0.0)
    result: Mapped[dict | None] = mapped_column(JSONType)
    error: Mapped[str | None] = mapped_column(Text)
    cancel_requested: Mapped[bool] = mapped_column(Boolean, default=False)
    finished_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class AgentJobEvent(Base):
    __tablename__ = "agent_job_events"
    __table_args__ = (UniqueConstraint("job_id", "seq"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    job_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("agent_jobs.id", ondelete="CASCADE"), index=True)
    seq: Mapped[int] = mapped_column(Integer)
    type: Mapped[str] = mapped_column(String(32))
    payload: Mapped[dict] = mapped_column(JSONType, default=dict)
    at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Conversation(Timestamped, Base):
    __tablename__ = "conversations"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    trip_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("trips.id", ondelete="SET NULL"))
    title: Mapped[str | None] = mapped_column(String(200))


class Message(Base):
    __tablename__ = "messages"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    conversation_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("conversations.id", ondelete="CASCADE"), index=True)
    role: Mapped[str] = mapped_column(String(16))  # user | assistant | tool
    text: Mapped[str | None] = mapped_column(Text)
    components: Mapped[list] = mapped_column(JSONType, default=list)
    actions: Mapped[list] = mapped_column(JSONType, default=list)  # proposed changes awaiting approval
    job_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("agent_jobs.id", ondelete="SET NULL"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class ProposedChange(Base):
    """A change the assistant wants to make. Applied only after the user accepts it."""

    __tablename__ = "proposed_changes"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    trip_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"), index=True)
    job_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("agent_jobs.id", ondelete="SET NULL"))
    summary: Mapped[str] = mapped_column(Text)
    operations: Mapped[list] = mapped_column(JSONType)  # typed ops, see app.services.changes
    affects_bookings: Mapped[bool] = mapped_column(Boolean, default=False)
    status: Mapped[str] = mapped_column(String(16), default="pending")  # pending | applied | rejected | expired
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    decided_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class Notification(Base):
    __tablename__ = "notifications"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=new_id)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    trip_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("trips.id", ondelete="CASCADE"))
    kind: Mapped[str] = mapped_column(String(32))
    title: Mapped[str] = mapped_column(String(200))
    body: Mapped[str] = mapped_column(Text)
    data: Mapped[dict] = mapped_column(JSONType, default=dict)
    delivered: Mapped[str] = mapped_column(String(16), default="pending")  # pending | sent | failed | no_device
    read: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class ProviderCache(Base):
    """Durable fallback cache for slow-changing open data (e.g. travel advice), on top of Redis."""

    __tablename__ = "provider_cache"

    key: Mapped[str] = mapped_column(String(255), primary_key=True)
    value: Mapped[dict] = mapped_column(JSONType)
    fetched_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
