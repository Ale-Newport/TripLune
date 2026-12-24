"""Travel Evidence Protocol — see docs/PRICE_VERIFICATION.md.

Every price, availability claim and booking capability TripLune shows comes from an ``Evidence`` record built here,
by server code, from what a provider adapter returned (``OfferData``). The model never creates evidence: it can only
reference offers whose evidence was built from tool results. Nothing is inferred to make an offer look complete —
a value the provider did not give stays ``None`` and is listed in ``unknown_fields``.

Levels, strongest first (``VerificationLevel``):

- ``booked``                 the provider confirmed a booking (confirmation code on file)
- ``quote_confirmed``        the provider re-quoted this exact offer just now (revalidation / pre-book)
- ``availability_verified``  a booking-capable provider returned it as bookable for these exact dates and travellers
- ``price_checked``          a search API returned this price for these exact parameters (availability is the
                             seller's to confirm at checkout)
- ``price_reported``         an aggregator returned a cached price it had not re-checked with the seller
- ``observed``               seen on a provider's page in the in-app browser; must be re-checked before booking
- ``no_price``               we know the option exists but have no price for it

and two negative states that override the above at read time: ``expired`` (past ``expires_at``) and ``unavailable``.
Planning estimates (``verification="estimate"``) are not commercial evidence at all: they are never summed into a
budget and only appear when the user asks for orientative figures.
"""

from __future__ import annotations

import enum
from datetime import UTC, date, datetime, timedelta
from decimal import Decimal
from typing import Any

from pydantic import BaseModel

from app.providers.base import OfferData


class PricingUnit(enum.StrEnum):
    total = "total"  # the whole booking for the stated travellers and dates
    per_person = "per_person"
    per_night = "per_night"  # one night of the whole booking (all rooms)
    per_room_night = "per_room_night"
    per_day = "per_day"
    per_ticket = "per_ticket"
    unknown = "unknown"


class PriceCompleteness(enum.StrEnum):
    complete = "complete"  # the provider states taxes and mandatory fees are included
    excludes_taxes = "excludes_taxes"  # the provider states taxes or mandatory fees are added later
    unknown = "unknown"  # the provider does not say — treated as "taxes may be extra", never as zero


class AvailabilityStatus(enum.StrEnum):
    confirmed = "confirmed"  # a booking-capable provider says it can be booked now
    reported = "reported"  # a metasearch, aggregator or web page shows it; the seller confirms at checkout
    unknown = "unknown"
    unavailable = "unavailable"


class VerificationLevel(enum.StrEnum):
    booked = "booked"
    quote_confirmed = "quote_confirmed"
    availability_verified = "availability_verified"
    price_checked = "price_checked"
    price_reported = "price_reported"
    observed = "observed"
    sandbox = "sandbox"  # from a provider's test environment (Duffel test mode, LiteAPI sandbox): not a real price
    no_price = "no_price"
    planning_estimate = "planning_estimate"
    expired = "expired"
    unavailable = "unavailable"


class BookingCapability(enum.StrEnum):
    direct = "direct"  # booked through TripLune with the provider's API (after explicit confirmation)
    assisted = "assisted"  # TripLune opens the seller's checkout for this exact offer with dates/travellers filled in
    link_only = "link_only"  # only a search page on the provider's site
    manual = "manual"  # the user books elsewhere and imports the confirmation
    none = "none"


# Levels a price can be shown and compared at; the first three count as "verified" in budgets.
VERIFIED_LEVELS = {VerificationLevel.booked, VerificationLevel.quote_confirmed, VerificationLevel.availability_verified,
                   VerificationLevel.price_checked}
PRICED_LEVELS = VERIFIED_LEVELS | {VerificationLevel.price_reported, VerificationLevel.observed}
STRENGTH = [VerificationLevel.booked, VerificationLevel.quote_confirmed, VerificationLevel.availability_verified,
            VerificationLevel.price_checked, VerificationLevel.price_reported, VerificationLevel.observed,
            VerificationLevel.sandbox, VerificationLevel.no_price, VerificationLevel.planning_estimate, VerificationLevel.expired,
            VerificationLevel.unavailable]

# How long a price stays valid when the provider gives no expiry (shorter for weaker evidence of availability).
DEFAULT_TTL = {
    VerificationLevel.quote_confirmed: timedelta(minutes=20),
    VerificationLevel.availability_verified: timedelta(minutes=30),
    VerificationLevel.price_checked: timedelta(minutes=30),
    VerificationLevel.price_reported: timedelta(hours=6),
    VerificationLevel.observed: timedelta(minutes=60),
}


class ProviderProfile(BaseModel):
    capability: BookingCapability
    aggregator: bool = False  # metasearch / aggregator: availability is reported, not confirmed


PROFILES: dict[str, ProviderProfile] = {
    "duffel": ProviderProfile(capability=BookingCapability.direct),
    "liteapi": ProviderProfile(capability=BookingCapability.direct),
    "duffel_stays": ProviderProfile(capability=BookingCapability.direct),
    "ignav": ProviderProfile(capability=BookingCapability.assisted, aggregator=True),
    "xotelo": ProviderProfile(capability=BookingCapability.assisted, aggregator=True),
    "viator": ProviderProfile(capability=BookingCapability.assisted, aggregator=True),
    "manual": ProviderProfile(capability=BookingCapability.manual),
}


def profile_for(offer: OfferData) -> ProviderProfile:
    if offer.provider in PROFILES:
        return PROFILES[offer.provider]
    if offer.data.get("link_only"):
        return ProviderProfile(capability=BookingCapability.link_only)
    if offer.verification == "observed":  # read in the in-app browser from the seller's own page
        return ProviderProfile(capability=BookingCapability.assisted, aggregator=True)
    return ProviderProfile(capability=BookingCapability.assisted if offer.url else BookingCapability.none)


class Evidence(BaseModel):
    provider_id: str
    offer_id: str | None = None
    source_url: str | None = None
    booking_url: str | None = None
    search_parameters: dict[str, Any] = {}
    start_date: date | None = None
    end_date: date | None = None
    traveler_count: int | None = None
    currency: str | None = None
    base_price: Decimal | None = None
    known_taxes: Decimal | None = None
    known_fees: Decimal | None = None
    total_price: Decimal | None = None
    unit_price: Decimal | None = None
    pricing_unit: PricingUnit = PricingUnit.unknown
    priced_units: int | None = None  # e.g. nights × rooms when the total was derived from a unit price
    price_completeness: PriceCompleteness = PriceCompleteness.unknown
    availability_status: AvailabilityStatus = AvailabilityStatus.unknown
    availability_checked_at: datetime | None = None
    price_checked_at: datetime | None = None
    expires_at: datetime | None = None
    verification_level: VerificationLevel = VerificationLevel.no_price
    booking_capability: BookingCapability = BookingCapability.none
    cancellation_policy: dict[str, Any] | None = None
    unknown_fields: list[str] = []
    notes: list[str] = []

    def effective_level(self, now: datetime | None = None) -> VerificationLevel:
        """The level to show right now: a priced level past its expiry becomes ``expired``."""
        now = now or datetime.now(UTC)
        if self.verification_level in PRICED_LEVELS - {VerificationLevel.booked} and self.expires_at and self.expires_at < now:
            return VerificationLevel.expired
        return self.verification_level

    def is_verified(self, now: datetime | None = None) -> bool:
        return self.effective_level(now) in VERIFIED_LEVELS and self.total_price is not None

    def is_priced(self, now: datetime | None = None) -> bool:
        return self.effective_level(now) in PRICED_LEVELS and self.total_price is not None

    def public(self, now: datetime | None = None) -> dict[str, Any]:
        """JSON for API responses and artifacts, with the level evaluated now."""
        data = self.model_dump(mode="json")
        for key in ("base_price", "known_taxes", "known_fees", "total_price", "unit_price"):
            if data[key] is not None:
                data[key] = float(data[key])  # exact Decimal strings are kept in storage; clients get numbers
        data["verification_level"] = self.effective_level(now).value
        data["stored_level"] = self.verification_level.value
        return data


def _d(value: Any) -> Decimal | None:
    if value is None or value == "":
        return None
    try:
        return Decimal(str(value))
    except ArithmeticError:
        return None


def _date(value: Any) -> date | None:
    if not value:
        return None
    if isinstance(value, datetime):
        return value.date()
    if isinstance(value, date):
        return value
    try:
        return date.fromisoformat(str(value)[:10])
    except ValueError:
        return None


def _dates(offer: OfferData) -> tuple[date | None, date | None]:
    d = offer.data
    if offer.category == "flight":
        slices = d.get("slices") or []
        segs = [s for sl in slices for s in (sl.get("segments") or [])]
        if segs:
            return _date(segs[0].get("departing_at")), _date(segs[-1].get("arriving_at"))
        q = d.get("query") or {}
        return _date(q.get("depart")), _date(q.get("return_date") or q.get("depart"))
    if offer.category == "stay":
        q = d.get("query") or {}
        return _date(d.get("check_in") or q.get("checkin")), _date(d.get("check_out") or q.get("checkout"))
    start = _date(d.get("date") or d.get("start") or (d.get("query") or {}).get("depart"))
    return start, _date(d.get("end") or d.get("date") or start)


def _unit(offer: OfferData) -> tuple[PricingUnit, Decimal | None, int | None, list[str]]:
    bd = offer.price_breakdown or {}
    notes: list[str] = []
    basis = str(bd.get("basis") or "").lower()
    if offer.category == "stay" and bd.get("per_night") is not None:
        nights, rooms = bd.get("nights"), bd.get("rooms") or 1
        unit = PricingUnit.per_room_night if "room" in basis or offer.provider == "xotelo" else PricingUnit.per_night
        units = (nights or 0) * (rooms if unit is PricingUnit.per_room_night else 1) or None
        if units:
            notes.append(f"Total = {bd['per_night']} × {nights} night(s)" + (f" × {rooms} room(s)" if unit is PricingUnit.per_room_night else ""))
        return unit, _d(bd.get("per_night")), units, notes
    if "per person" in basis or bd.get("per_person_only"):
        return PricingUnit.per_person, _d(bd.get("per_person")), offer.party_size, notes
    if offer.price_total is not None:
        return PricingUnit.total, None, None, notes
    return PricingUnit.unknown, None, None, notes


def _completeness(offer: OfferData) -> PriceCompleteness:
    if offer.taxes_included is True:
        return PriceCompleteness.complete
    if offer.taxes_included is False:
        return PriceCompleteness.excludes_taxes
    return PriceCompleteness.unknown


def is_sandbox(offer: OfferData) -> bool:
    """True for results from a provider's test environment. Their prices and availability are not real (Duffel: "you
    won't see realistic flight schedules or prices"), so they exist only to try the booking flow."""
    return bool((offer.data or {}).get("test_mode") or (offer.data or {}).get("sandbox"))


def _level(offer: OfferData, prof: ProviderProfile) -> VerificationLevel:
    d = offer.data
    if d.get("booking_confirmed"):
        return VerificationLevel.booked
    if offer.availability == "sold_out":
        return VerificationLevel.unavailable
    if is_sandbox(offer):
        return VerificationLevel.sandbox
    if offer.verification == "estimate":
        return VerificationLevel.planning_estimate
    if offer.price_total is None or offer.verification == "unverified":
        return VerificationLevel.no_price
    if offer.verification == "observed":
        return VerificationLevel.observed
    if offer.verification == "cached":
        return VerificationLevel.price_reported
    if d.get("quote_confirmed"):
        return VerificationLevel.quote_confirmed
    if d.get("availability_checked") and offer.availability == "available":  # e.g. a per-date availability check
        return VerificationLevel.availability_verified
    if prof.capability is BookingCapability.direct and offer.availability == "available":
        return VerificationLevel.availability_verified
    return VerificationLevel.price_checked


def _availability(offer: OfferData, prof: ProviderProfile, level: VerificationLevel) -> AvailabilityStatus:
    if offer.availability == "sold_out":
        return AvailabilityStatus.unavailable
    if level in {VerificationLevel.booked, VerificationLevel.quote_confirmed, VerificationLevel.availability_verified}:
        return AvailabilityStatus.confirmed
    if offer.price_total is not None and level in PRICED_LEVELS:
        return AvailabilityStatus.reported
    return AvailabilityStatus.unknown


def build(offer: OfferData, *, offer_id: str | None = None, search_parameters: dict[str, Any] | None = None) -> Evidence:
    """Evidence for one adapter result. Pure function of what the adapter returned (and the search it answered)."""
    prof = profile_for(offer)
    d = offer.data or {}
    bd = offer.price_breakdown or {}
    level = _level(offer, prof)
    unit, unit_price, units, notes = _unit(offer)
    availability = _availability(offer, prof, level)
    start, end = _dates(offer)
    priced = offer.price_total is not None and level in PRICED_LEVELS
    expires = offer.valid_until
    if expires is None and level in DEFAULT_TTL:
        expires = offer.checked_at + DEFAULT_TTL[level]
    completeness = _completeness(offer) if priced else PriceCompleteness.unknown
    if completeness is PriceCompleteness.unknown and priced:
        notes.append("The provider did not say whether taxes and fees are included: they may be extra.")
    if level is VerificationLevel.sandbox:
        notes.append("Provider test environment: this price is not real and never counts in a budget.")
    if prof.aggregator and availability is AvailabilityStatus.reported:
        notes.append("Availability is reported by a comparison source; the seller confirms it at checkout.")
    ev = Evidence(
        provider_id=offer.provider,
        offer_id=offer_id or offer.external_id,
        source_url=d.get("source_url") or d.get("page_url") or d.get("tripadvisor_url") or offer.url,
        booking_url=offer.url,
        search_parameters=search_parameters or dict(d.get("query") or {}),
        start_date=start,
        end_date=end,
        traveler_count=offer.party_size,
        currency=offer.currency if priced else None,
        base_price=_d(bd.get("base_amount") or bd.get("base")),
        known_taxes=_d(bd.get("tax_amount") or bd.get("taxes")),
        known_fees=_d(bd.get("fees")),
        total_price=offer.price_total if priced else None,
        unit_price=unit_price,
        pricing_unit=unit if priced else PricingUnit.unknown,
        priced_units=units,
        price_completeness=completeness,
        availability_status=availability,
        availability_checked_at=offer.checked_at if availability is not AvailabilityStatus.unknown else None,
        price_checked_at=offer.checked_at if priced else None,
        expires_at=expires if priced else None,
        verification_level=level,
        booking_capability=prof.capability,
        cancellation_policy=offer.cancellation,
        notes=notes,
    )
    ev.unknown_fields = [k for k in ("total_price", "base_price", "known_taxes", "known_fees", "cancellation_policy",
                                     "start_date", "traveler_count", "expires_at") if getattr(ev, k) is None]
    if availability is AvailabilityStatus.unknown:
        ev.unknown_fields.append("availability_status")
    return ev


def from_stored(data: dict[str, Any] | None) -> Evidence | None:
    return Evidence.model_validate(data) if data else None


def for_row(row: Any) -> Evidence:
    """Evidence for a stored ``Offer`` row (used for rows saved before evidence existed and for re-checked copies)."""
    if getattr(row, "evidence", None):
        return Evidence.model_validate(row.evidence)
    verification = getattr(row.verification, "value", row.verification)
    offer = OfferData(
        category=row.category, provider=row.provider, external_id=row.external_id, title=row.title, url=row.url,
        price_total=row.price_total, currency=row.currency, price_breakdown=row.price_breakdown,
        taxes_included=row.taxes_included, party_size=row.party_size, checked_at=row.checked_at or datetime.now(UTC),
        valid_until=row.valid_until, availability=row.availability or "unknown", verification=verification,
        cancellation=row.cancellation, inclusions=row.inclusions, data=row.data or {},
    )
    return build(offer)


def stored(offer: OfferData, **kwargs: Any) -> dict[str, Any]:
    """Evidence as stored on the ``offers.evidence`` column."""
    return build(offer, **kwargs).model_dump(mode="json")
