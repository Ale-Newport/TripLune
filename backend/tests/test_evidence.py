"""Travel Evidence Protocol and the honest budget (docs/PRICE_VERIFICATION.md)."""

from __future__ import annotations

import uuid
from datetime import UTC, date, datetime, timedelta
from decimal import Decimal

from app.agents.context import JobContext
from app.agents.research import StopPlan, TripPlan, optimise_budget
from app.providers.base import OfferData
from app.services import evidence
from app.services import offers as offer_svc
from app.services.evidence import AvailabilityStatus, BookingCapability, PriceCompleteness, PricingUnit, VerificationLevel

NOW = datetime.now(UTC)


def ignav_flight(price: str = "313", status_live: bool = True, **kw) -> OfferData:
    return OfferData(
        category="flight", provider="ignav", external_id=kw.pop("id", "tap-1"), title="TAP LGW → LIS",
        url="https://www.flytap.com/book?x=1", price_total=Decimal(price), currency="EUR", taxes_included=True,
        party_size=2, availability="available", verification="live" if status_live else "cached", checked_at=NOW,
        data={"slices": [{"origin": "LGW", "destination": "LIS", "departing_at": "2027-03-12T07:00:00",
                          "arriving_at": "2027-03-12T09:45:00", "duration_minutes": 165, "stops": 0,
                          "segments": [{"departing_at": "2027-03-12T07:00:00", "arriving_at": "2027-03-12T09:45:00"}]},
                         {"origin": "LIS", "destination": "LGW", "departing_at": "2027-03-14T18:00:00",
                          "arriving_at": "2027-03-14T20:40:00", "duration_minutes": 160, "stops": 0,
                          "segments": [{"departing_at": "2027-03-14T18:00:00", "arriving_at": "2027-03-14T20:40:00"}]}]},
        **kw,
    )


def xotelo_stay(per_night: str = "115", nights: int = 2) -> OfferData:
    total = Decimal(per_night) * nights
    return OfferData(
        category="stay", provider="xotelo", external_id="g1-d1", title="Heritage Lisboa Plaza",
        url="https://www.booking.com/x", price_total=total, currency="EUR", taxes_included=None, party_size=2,
        availability="available", verification="live", checked_at=NOW,
        price_breakdown={"per_night": float(per_night), "nights": nights, "rooms": 1, "basis": "per room per night"},
        data={"hotel_key": "g1-d1", "check_in": "2027-03-12", "check_out": "2027-03-14"},
    )


def test_ignav_fare_is_a_checked_whole_party_total_with_reported_availability():
    ev = evidence.build(ignav_flight())
    assert ev.verification_level is VerificationLevel.price_checked
    assert ev.pricing_unit is PricingUnit.total and ev.traveler_count == 2 and ev.total_price == Decimal("313")
    assert ev.price_completeness is PriceCompleteness.complete
    assert ev.availability_status is AvailabilityStatus.reported  # metasearch: the seller confirms at checkout
    assert ev.booking_capability is BookingCapability.assisted
    assert ev.start_date == date(2027, 3, 12) and ev.end_date == date(2027, 3, 14)
    assert ev.expires_at is not None and ev.expires_at > NOW
    assert ev.is_verified()


def test_aggregator_cached_price_is_reported_not_verified():
    ev = evidence.build(ignav_flight(status_live=False))
    assert ev.verification_level is VerificationLevel.price_reported and ev.is_priced() and not ev.is_verified()


def test_hotel_rate_keeps_its_unit_and_unknown_taxes():
    ev = evidence.build(xotelo_stay())
    assert ev.pricing_unit is PricingUnit.per_room_night and ev.unit_price == Decimal("115") and ev.priced_units == 2
    assert ev.total_price == Decimal("230") and ev.price_completeness is PriceCompleteness.unknown
    assert "known_taxes" in ev.unknown_fields and any("taxes" in n for n in ev.notes)


def test_expired_unavailable_estimate_and_link_never_count_as_prices():
    expired = evidence.build(ignav_flight(valid_until=NOW - timedelta(minutes=1)))
    assert expired.effective_level() is VerificationLevel.expired and not expired.is_priced()
    sold = evidence.build(xotelo_stay().model_copy(update={"availability": "sold_out", "price_total": None}))
    assert sold.verification_level is VerificationLevel.unavailable and sold.total_price is None
    est = evidence.build(OfferData(category="transport", provider="triplune", title="Taxi", price_total=Decimal("40"),
                                   currency="EUR", verification="estimate"))
    assert est.verification_level is VerificationLevel.planning_estimate and est.total_price is None
    link = evidence.build(OfferData(category="stay", provider="booking", title="Stays in Laax", url="https://b.com",
                                    verification="unverified", data={"link_only": True}))
    assert link.verification_level is VerificationLevel.no_price and link.booking_capability is BookingCapability.link_only


def test_booking_capable_provider_verifies_availability_and_quote():
    duffel = OfferData(category="flight", provider="duffel", external_id="off_1", title="BA", price_total=Decimal("200"),
                       currency="EUR", taxes_included=True, availability="available", verification="live")
    assert evidence.build(duffel).verification_level is VerificationLevel.availability_verified
    requoted = duffel.model_copy(update={"data": {"quote_confirmed": True}})
    ev = evidence.build(requoted)
    assert ev.verification_level is VerificationLevel.quote_confirmed and ev.availability_status is AvailabilityStatus.confirmed
    observed = OfferData(category="stay", provider="booking.com", title="Hotel X", price_total=Decimal("300"),
                         currency="EUR", verification="observed", url="https://www.booking.com/hotel/x")
    ev = evidence.build(observed)
    assert ev.verification_level is VerificationLevel.observed and not ev.is_verified() and ev.is_priced()


def test_sandbox_results_are_never_prices():
    """Duffel test mode and the LiteAPI sandbox are for trying bookings: their prices never count (not even reported)."""
    flight = OfferData(category="flight", provider="duffel", external_id="off_1", title="Vueling", price_total=Decimal("158"),
                       currency="EUR", verification="live", availability="available", data={"test_mode": True})
    hotel = OfferData(category="stay", provider="liteapi", external_id="rate_1", title="Hotel Laaxerhof",
                      price_total=Decimal("758.46"), currency="EUR", verification="live", availability="available",
                      taxes_included=True, data={"sandbox": True})
    for offer in (flight, hotel, flight.model_copy(update={"data": {"test_mode": True, "quote_confirmed": True}})):
        ev = evidence.build(offer)
        assert ev.verification_level is VerificationLevel.sandbox and evidence.is_sandbox(offer)
        assert ev.total_price is None and not ev.is_priced() and not ev.is_verified()
        assert ev.availability_status is AvailabilityStatus.unknown and "not real" in " ".join(ev.notes)
    real = flight.model_copy(update={"data": {"test_mode": False}})
    assert evidence.build(real).verification_level is VerificationLevel.availability_verified


def test_sandbox_offers_stay_out_of_the_budget():
    ctx = _ctx()
    fake = OfferData(category="flight", provider="duffel", external_id="off_1", title="Test fare", price_total=Decimal("1"),
                     currency="EUR", verification="live", availability="available", data={"test_mode": True})
    plan = _plan(ctx, [_put_offer(ctx, fake)], [])
    money = optimise_budget(ctx, plan, 500, "EUR")
    assert money["items"] == [] and money["verified_subtotal"] is None and money["within_budget"] is None
    assert "Transport London → Lisbon" in money["unknown"]  # the leg is unpriced, not priced at the test fare


def test_effective_level_is_evaluated_at_read_time():
    ev = evidence.build(ignav_flight())
    assert ev.public()["verification_level"] == "price_checked"
    later = ev.expires_at + timedelta(seconds=1)
    assert ev.public(later)["verification_level"] == "expired" and ev.public(later)["stored_level"] == "price_checked"


# --- budget -------------------------------------------------------------------------------------------------------------


def _ctx() -> JobContext:
    return JobContext(sessionmaker=None, user_id=uuid.uuid4())  # type: ignore[arg-type]


def _put_offer(ctx: JobContext, offer: OfferData, **extra) -> str:
    data = offer.model_dump(mode="json")
    data.update(evidence=evidence.build(offer).public(), score=0.5, **extra)
    return ctx.put("offer", data)


def _plan(ctx: JobContext, flights: list[str], stays: list[str], adults: int = 2) -> TripPlan:
    stop = StopPlan(name="Lisbon", country_code="PT", lat=38.72, lon=-9.14, timezone="Europe/Lisbon",
                    arrive=date(2027, 3, 12), depart=date(2027, 3, 14), nights=2, stay_refs=stays)
    return TripPlan(title="Lisbon", request={"adults": adults, "children_ages": []}, origin=None, stops=[stop],
                    legs=[{"from": "London", "to": "Lisbon", "flight_refs": flights, "ground_refs": [], "choice": None}])


def test_lisbon_budget_adds_checked_prices_only_and_lists_the_transfer_as_unpriced():
    """§7.3: 313 € flight + 230 € stay = 543 € checked; the airport transfer is pending, not a 16 € estimate."""
    ctx = _ctx()
    flight = ignav_flight()
    access = offer_svc.flight_access(flight, 38.72, -9.14)
    f = _put_offer(ctx, flight, access=access)
    s = _put_offer(ctx, xotelo_stay())
    plan = _plan(ctx, [f], [s])
    b = optimise_budget(ctx, plan, 600, "EUR")
    assert b["subtotal"] == 543 and b["verified_subtotal"] == 543 and b["reported_subtotal"] == 0
    assert b["taxes_pending"] == ["Heritage Lisboa Plaza"]
    assert [u["kind"] for u in b["unpriced"]] == ["transfer", "transfer"]  # arrival and return airport transfers
    assert b["within_budget"] is None and b["status"] == "within_so_far" and not b["complete"]
    assert b["planning_estimates"] == [] and b["gap"] == 57
    # Orientative figures only on request, listed apart and never added.
    with_est = optimise_budget(ctx, plan, 600, "EUR", include_estimates=True)
    assert with_est["planning_estimates"] and with_est["subtotal"] == 543


def test_budget_is_within_only_when_everything_mandatory_is_verified_and_complete():
    ctx = _ctx()
    duffel = OfferData(category="flight", provider="duffel", external_id="off_1", title="BA LHR → LIS",
                       price_total=Decimal("300"), currency="EUR", taxes_included=True, availability="available",
                       verification="live", party_size=2, checked_at=NOW, data={"slices": []})
    stay = OfferData(category="stay", provider="liteapi", external_id="r1", title="Hotel Lisboa",
                     price_total=Decimal("250"), currency="EUR", taxes_included=True, availability="available",
                     verification="live", party_size=2, checked_at=NOW)
    plan = _plan(ctx, [_put_offer(ctx, duffel)], [_put_offer(ctx, stay)])
    b = optimise_budget(ctx, plan, 600, "EUR")
    assert b["status"] == "within" and b["within_budget"] is True and b["complete"]


def test_over_budget_needs_verified_prices_and_reported_prices_are_only_likely_over():
    ctx = _ctx()
    plan = _plan(ctx, [_put_offer(ctx, ignav_flight("700"))], [_put_offer(ctx, xotelo_stay())])
    b = optimise_budget(ctx, plan, 600, "EUR")
    assert b["status"] == "over" and b["within_budget"] is False
    ctx = _ctx()
    plan = _plan(ctx, [_put_offer(ctx, ignav_flight("500", status_live=False))], [_put_offer(ctx, xotelo_stay())])
    b = optimise_budget(ctx, plan, 600, "EUR")
    assert b["verified_subtotal"] == 230 and b["reported_subtotal"] == 500 and b["unverified"] == ["TAP LGW → LIS"]
    assert b["status"] == "likely_over" and b["within_budget"] is None


def test_expired_offers_drop_out_of_the_budget():
    ctx = _ctx()
    stale = _put_offer(ctx, ignav_flight(valid_until=NOW - timedelta(minutes=5)))
    plan = _plan(ctx, [stale], [_put_offer(ctx, xotelo_stay())])
    b = optimise_budget(ctx, plan, 600, "EUR")
    assert b["subtotal"] == 230 and any(u["kind"] == "transport" for u in b["unpriced"])
