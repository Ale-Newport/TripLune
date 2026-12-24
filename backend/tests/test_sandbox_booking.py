"""Sandbox bookings without network or keys: LiteAPI hotel rooms (prebook → book) and the passenger rules.

Sandbox prices are never real (docs/PRICE_VERIFICATION.md): they are labelled, stay out of budgets and the AI's
"known amounts", and booking them only creates a test booking. Live (production) keys never book from here.
"""

from datetime import date, timedelta

import respx
from pydantic import SecretStr

from app.config import get_settings
from app.providers import duffel, xotelo
from tests import fakes
from tests.test_api import duffel_on, make_trip  # noqa: F401 - fixture re-export

GUEST = {"given_name": "Ana", "family_name": "Prueba", "email": "ana@example.com", "phone_number": "+442080160509"}


async def _stay_quote(client, h, tid):
    checkin = date.today() + timedelta(days=60)
    tool = await client.post("/v1/tools/search_stays", json={"trip_id": tid, "arguments": {
        "place": "Rome", "checkin": checkin.isoformat(), "checkout": (checkin + timedelta(days=2)).isoformat(),
        "adults": 2, "rank_by": "cheapest"}}, headers=h)
    assert tool.status_code == 200, tool.text
    room = next(a for a in tool.json()["artifacts"].values() if a.get("provider") == "liteapi")
    prep = await client.post(f"/v1/offers/{room['offer_id']}/checkout/prepare", json={"trip_id": tid}, headers=h)
    assert prep.status_code == 200, prep.text
    return room, prep.json()


async def test_liteapi_sandbox_room_books_once_with_a_traceable_reference(client, login, uid, monkeypatch):
    monkeypatch.setattr(get_settings(), "liteapi_key", SecretStr("sand_fake"))
    monkeypatch.setattr(xotelo, "configured", lambda: False)
    h = await login(f"sb{uid()}")
    tid = (await make_trip(client, h))["trip"]["id"]
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock)
        fakes.install_liteapi(mock)
        room, prep = await _stay_quote(client, h, tid)
        # A 1,100-character rate id is stored whole, and the sandbox price is labelled, never a price.
        assert len(room["external_id"]) > 1000
        assert room["evidence"]["verification_level"] == "sandbox" and room["evidence"]["total_price"] is None
        assert prep["mode"] == "in_app" and prep["test_mode"] and prep["passenger_kind"] == "guest"
        assert prep["price_changed"] and prep["price_total"] == 171.5  # the prebook re-priced it
        body = {"trip_id": tid, "confirm": True, "expected_total": "171.50", "expected_currency": "EUR",
                "passengers": [GUEST], "idempotency_key": "stay-key-0001"}
        first = await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json=body, headers=h)
        assert first.status_code == 200, first.text
        again = await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json=body, headers=h)
        assert again.json()["booking"]["id"] == first.json()["booking"]["id"] and len(fakes.LITEAPI_BOOK_REQUESTS) == 1
    sent = fakes.LITEAPI_BOOK_REQUESTS[0]
    assert sent["prebookId"] == "pb_1" and sent["payment"] == {"method": "ACC_CREDIT_CARD"}
    assert sent["clientReference"] == first.json()["attempt_id"]
    assert sent["holder"] == {"firstName": "Ana", "lastName": "Prueba", "email": "ana@example.com", "phone": "+442080160509"}
    booking = first.json()["booking"]
    assert booking["provider"] == "LiteAPI (sandbox)" and booking["confirmation_code"] == "bk_1"
    assert booking["start_at"].startswith("2027-03-01T00:00:00") and booking["details"]["dates_only"] is True


async def test_liteapi_production_key_never_books(client, login, uid, monkeypatch):
    monkeypatch.setattr(get_settings(), "liteapi_key", SecretStr("prod_fake"))
    monkeypatch.setattr(xotelo, "configured", lambda: False)
    h = await login(f"sb{uid()}")
    tid = (await make_trip(client, h))["trip"]["id"]
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock)
        fakes.install_liteapi(mock, sandbox=False)
        _, prep = await _stay_quote(client, h, tid)
        assert prep["mode"] == "provider_unavailable" and not prep["requires_passengers"]
        r = await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json={
            "trip_id": tid, "confirm": True, "expected_total": "171.50", "expected_currency": "EUR", "passengers": [GUEST]},
            headers=h)
    assert r.json()["status"] == "in_progress" and fakes.LITEAPI_BOOK_REQUESTS == []


async def test_flights_need_passport_fields(client, login, uid, duffel_on):  # noqa: F811
    h = await login(f"sb{uid()}")
    tid = (await make_trip(client, h))["trip"]["id"]
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock, duffel=True)
        tool = await client.post("/v1/tools/search_flights", json={"trip_id": tid, "arguments": {
            "origin": "LHR", "destination": "FCO", "depart_date": (date.today() + timedelta(days=40)).isoformat(),
            "return_date": None, "adults": 1, "children_ages": [], "cabin": "economy", "direct_only": False,
            "rank_by": "cheapest"}}, headers=h)
        offer = next(a for a in tool.json()["artifacts"].values() if a.get("external_id") == "off_0001")
        prep = (await client.post(f"/v1/offers/{offer['offer_id']}/checkout/prepare", json={"trip_id": tid}, headers=h)).json()
        assert prep["passenger_ids"] == ["pas_0001"] and prep["passenger_kind"] == "passenger"
        r = await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json={
            "trip_id": tid, "confirm": True, "expected_total": "185.00", "expected_currency": "EUR",
            "passengers": [{**GUEST, "id": "pas_0001"}]}, headers=h)
    assert r.status_code == 422 and "date of birth" in r.text


def test_duffel_offer_keeps_its_passenger_ids():
    offer = duffel.normalize_offer(fakes.duffel_offer(1, "180.00"), 1)
    assert offer.data["passengers"] == [{"id": "pas_0001", "type": "adult", "age": None}]
    assert offer.data["test_mode"] is True
