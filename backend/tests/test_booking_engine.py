"""Booking engine guarantees (docs/BOOKING_ENGINE.md): no duplicate bookings or charges on retries, uncertain outcomes
are never replayed automatically, and a multi-item checkout never rolls back or hides what is already booked."""

from datetime import date, timedelta

import httpx
import respx

from tests import fakes
from tests.test_api import duffel_on, make_trip  # noqa: F401 - fixture re-export

PAX = [{"id": "pas_0001", "given_name": "Ana", "family_name": "Diaz", "born_on": "1995-04-02", "gender": "f",
        "title": "ms", "email": "ana@example.com", "phone_number": "+447700900123"}]


async def _flight_quote(client, h, tid, mock):
    tool = await client.post("/v1/tools/search_flights", json={"trip_id": tid, "arguments": {
        "origin": "LHR", "destination": "FCO", "depart_date": (date.today() + timedelta(days=40)).isoformat(),
        "return_date": None, "adults": 1, "children_ages": [], "cabin": "economy", "direct_only": False, "rank_by": "cheapest"}},
        headers=h)
    offer = next(a for a in tool.json()["artifacts"].values() if a.get("external_id") == "off_0001")
    return offer, (await client.post(f"/v1/offers/{offer['offer_id']}/checkout/prepare", json={"trip_id": tid}, headers=h)).json()


async def test_retry_with_same_key_books_once(client, login, uid, duffel_on):  # noqa: F811
    h = await login(f"be{uid()}")
    tid = (await make_trip(client, h))["trip"]["id"]
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock, duffel=True)
        _, prep = await _flight_quote(client, h, tid, mock)
        body = {"trip_id": tid, "confirm": True, "expected_total": "185.00", "expected_currency": "EUR", "passengers": PAX,
                "idempotency_key": "key-retry-0001"}
        first = (await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json=body, headers=h)).json()
        again = (await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json=body, headers=h)).json()
        no_key = (await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm",
                                    json={k: v for k, v in body.items() if k != "idempotency_key"}, headers=h)).json()
        other_pax = await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm",
                                      json={**body, "passengers": [{**PAX[0], "given_name": "Eva"}]}, headers=h)
        created = sum(1 for c in mock.calls if c.request.method == "POST" and c.request.url.path == "/air/orders")
    assert first["status"] == "confirmed" and again["replayed"] is True
    assert again["booking"]["id"] == first["booking"]["id"] == no_key["booking"]["id"]
    assert created == 1  # one order at the provider, however many times the user taps
    assert other_pax.status_code == 422  # same key, different confirmation
    trip = (await client.get(f"/v1/trips/{tid}", headers=h)).json()
    assert len(trip["bookings"]) == 1


async def test_timeout_is_uncertain_and_never_retried(client, login, uid, duffel_on):  # noqa: F811
    h = await login(f"bt{uid()}")
    tid = (await make_trip(client, h))["trip"]["id"]
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock, duffel=True)
        mock.post("https://api.duffel.com/air/orders").mock(side_effect=httpx.ReadTimeout("slow"))
        _, prep = await _flight_quote(client, h, tid, mock)
        body = {"trip_id": tid, "confirm": True, "expected_total": "185.00", "expected_currency": "EUR", "passengers": PAX}
        r1 = await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json=body, headers=h)
        r2 = await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm",
                               json={**body, "idempotency_key": "a-new-key-123"}, headers=h)
        created = sum(1 for c in mock.calls if c.request.method == "POST" and c.request.url.path == "/air/orders")
    assert r1.status_code == 409 and r1.json()["detail"]["status"] == "uncertain"
    assert r2.status_code == 409 and r2.json()["detail"]["status"] == "uncertain"  # even with a fresh key
    assert created == 1
    assert (await client.get(f"/v1/trips/{tid}", headers=h)).json()["bookings"] == []


async def test_rejected_booking_can_be_tried_again(client, login, uid, duffel_on):  # noqa: F811
    h = await login(f"br{uid()}")
    tid = (await make_trip(client, h))["trip"]["id"]
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock, duffel=True)
        route = mock.post("https://api.duffel.com/air/orders")
        route.side_effect = [httpx.Response(422, json={"errors": [{"message": "offer no longer available"}]}),
                             httpx.Response(201, json={"data": {"id": "ord_2", "booking_reference": "QWE123",
                                                                "total_amount": "185.00", "total_currency": "EUR",
                                                                "live_mode": False}})]
        _, prep = await _flight_quote(client, h, tid, mock)
        body = {"trip_id": tid, "confirm": True, "expected_total": "185.00", "expected_currency": "EUR", "passengers": PAX}
        r1 = await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json={**body, "idempotency_key": "try-one-1"},
                               headers=h)
        same = await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json={**body, "idempotency_key": "try-one-1"},
                                 headers=h)
        r2 = await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json={**body, "idempotency_key": "try-two-2"},
                               headers=h)
    assert r1.status_code == 502 and r1.json()["detail"]["status"] == "rejected"
    assert same.status_code == 502 and same.json()["detail"]["replayed"] is True  # a refused key never turns into success
    assert r2.status_code == 200 and r2.json()["booking"]["confirmation_code"] == "QWE123"


async def test_multi_item_checkout_orders_riskiest_first_and_reports_partial_failure(client, login, uid, duffel_on):  # noqa: F811
    h = await login(f"bm{uid()}")
    tid = (await make_trip(client, h))["trip"]["id"]
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock, duffel=True)
        flight, _ = await _flight_quote(client, h, tid, mock)
        other = next(a for a in (await client.post("/v1/tools/search_flights", json={"trip_id": tid, "arguments": {
            "origin": "LHR", "destination": "FCO", "depart_date": (date.today() + timedelta(days=40)).isoformat(),
            "return_date": None, "adults": 1, "children_ages": [], "cabin": "economy", "direct_only": False,
            "rank_by": "cheapest"}}, headers=h)).json()["artifacts"].values() if a.get("external_id") == "off_0003")
        stays = (await client.post("/v1/tools/search_stays", json={"trip_id": tid, "arguments": {
            "place": "Rome", "checkin": "2027-03-12", "checkout": "2027-03-14", "adults": 1, "rank_by": "best_value"}},
            headers=h)).json()
        link = next(a for a in stays["artifacts"].values() if a.get("kind") == "offer" and a["provider"] == "booking_com")
        cs = (await client.post("/v1/checkout-sessions", json={"trip_id": tid, "items": [
            {"offer_id": link["offer_id"]}, {"offer_id": flight["offer_id"]}, {"offer_id": other["offer_id"]}]}, headers=h)).json()
        assert [i["category"] for i in cs["items"]] == ["flight", "flight", "stay"] and cs["atomic"] is False
        first = cs["items"][0]
        ok = (await client.post(f"/v1/checkout-sessions/{cs['id']}/items/0/confirm", json={
            "confirm": True, "expected_total": str(first["price_total"]), "expected_currency": first["currency"],
            "passengers": PAX}, headers=h))
        assert ok.status_code == 200, ok.text
        mock.post("https://api.duffel.com/air/orders").mock(side_effect=httpx.ConnectError("down"))
        second = cs["items"][1]
        bad = await client.post(f"/v1/checkout-sessions/{cs['id']}/items/1/confirm", json={
            "confirm": True, "expected_total": str(second["price_total"]), "expected_currency": second["currency"],
            "passengers": PAX}, headers=h)
    assert bad.status_code == 409
    view = (await client.get(f"/v1/checkout-sessions/{cs['id']}", headers=h)).json()
    assert view["status"] == "partial" and [i["state"] for i in view["items"]][:2] == ["confirmed", "uncertain"]
    assert view["partial_failure"]["confirmed"] and "keep_confirmed" in view["partial_failure"]["options"]
    assert len((await client.get(f"/v1/trips/{tid}", headers=h)).json()["bookings"]) == 1  # the first stays booked
