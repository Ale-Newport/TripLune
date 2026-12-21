"""Agent research coverage: flexible dates, nearby airports, real airport transfers, provider budgets."""

from __future__ import annotations

from datetime import date

import respx
from pydantic import SecretStr

from app.agents import research
from app.config import get_settings
from app.providers import airports
from tests import fakes
from tests.test_api import _job_result


def test_candidate_airports_collapse_city_codes_and_include_a_second_airport():
    rome = [c for c, _ in airports.candidates(41.89, 12.49)]
    assert rome[0] == "ROM"  # FCO + CIA in one search
    laax = [c for c, _ in airports.candidates(46.806, 9.258)]
    assert laax[0] == "ZRH" and len(laax) == 2


def test_airport_pairs_respect_the_query_budget():
    from app.providers import control

    origin = {"name": "London", "lat": 51.5, "lon": -0.12}
    dest = {"name": "Laax", "lat": 46.806, "lon": 9.258}
    get_settings().ignav_api_key = SecretStr("ign_test_fake")
    try:
        assert research.airport_pairs(origin, dest) == [("LON", "ZRH"), ("LON", "FDH"), ("BHX", "ZRH")]
        with control.job_budget({"ignav": 1}):
            assert research.airport_pairs(origin, dest) == [("LON", "ZRH")]
    finally:
        get_settings().ignav_api_key = None


def test_flexible_window_for_any_weekend_in_march():
    from app.agents import rules

    req = rules.parse_trip_request("Any weekend in March from London for two under £100", today=date(2026, 12, 21))
    assert rules.classify("Any weekend in March from London for two under £100", has_trip=False) == "flexible_flights"
    w = rules.flexible_window(req, "Any weekend in March from London for two under £100", today=date(2026, 12, 21))
    assert w == {"window_start": "2027-03-01", "window_end": "2027-03-31", "nights": 2, "depart_weekdays": [4, 5],
                 "max_price": 100.0}
    assert req.currency == "GBP" and req.adults == 2


async def test_any_weekend_from_london_compares_destinations_within_budget(client, login, uid, monkeypatch):
    """Benchmark 1: 'cualquier fin de semana de marzo desde Londres por menos de 100 £' with no destination."""
    monkeypatch.setattr(get_settings(), "ignav_api_key", SecretStr("ign_test_fake"))
    h = await login(f"fx{uid()}")
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock)
        r = await client.post("/v1/assistant/messages", json={
            "text": "Cualquier fin de semana de marzo desde Londres para dos por menos de 300 £", "language": "es"},
            headers=h)
        job = await _job_result(client, h, r.json()["job_id"])
        calls = [c for c in mock.calls if "cheapest-dates" in str(c.request.url)]
    res = job["result"]
    comp = next(c for c in res["components"] if c["type"] == "price_calendar")
    assert 1 < len(comp["items"]) <= 6 and len(calls) == len(comp["items"])  # one request per destination
    first = comp["items"][0]
    assert all(d["weekday"] in (4, 5) for d in first["days"])  # Fridays and Saturdays only
    assert first["cheapest"]["amount"] <= min(i["cheapest"]["amount"] for i in comp["items"])
    assert {d["verification_level"] for d in first["days"]} <= {"price_checked", "price_reported"}
    assert "Re-check" in first["note"] and res["provider_budget_left"]["ignav"] == 12 - len(calls)
    assert "Vuelve a comprobar" in res["message"]


async def test_plan_searches_nearby_airports_and_real_airport_transfer(client, login, uid, monkeypatch):
    monkeypatch.setattr(get_settings(), "ignav_api_key", SecretStr("ign_test_fake"))
    h = await login(f"ap{uid()}")
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock)
        r = await client.post("/v1/assistant/messages", json={
            "text": "3 days in Rome from London in March for two under 900 €", "language": "en"}, headers=h)
        job = await _job_result(client, h, r.json()["job_id"])
    res = job["result"]
    plan = next(c for c in res["components"] if c["type"] == "trip_plan")["items"][0]
    leg = plan["legs"][0]
    assert leg["airport_pairs"][0] == ["LON", "ROM"]
    matrix = leg["airport_matrix"]
    assert {row["to"] for row in matrix} == {"FCO", "CIA"} and all(row["access_minutes"] for row in matrix)
    transfer = res["artifacts"][leg["transfer_ref"]]
    assert transfer["source"] == "transitous" and transfer["role"] == "airport_transfer"
    labels = [u["label"] for u in plan["budget"]["unpriced"] if u["kind"] == "transfer"]
    assert any("Transitous" in label and "fare not available" in label for label in labels)
    assert plan["budget"]["within_budget"] is None  # transfers and hotel taxes are still pending
    assert any(c["type"] == "airport_comparison" for c in res["components"])


async def test_plan_offers_alternatives_and_accepting_one_uses_its_choices(client, login, uid, monkeypatch):
    monkeypatch.setattr(get_settings(), "ignav_api_key", SecretStr("ign_test_fake"))
    h = await login(f"alt{uid()}")
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock)
        r = await client.post("/v1/assistant/messages", json={
            "text": "3 days in Rome from London in March for two under 900 €", "language": "en"}, headers=h)
        job = await _job_result(client, h, r.json()["job_id"])
        plan = next(c for c in job["result"]["components"] if c["type"] == "trip_plan")["items"][0]
        alts = {p: a for a in plan["alternatives"] for p in a["profiles"]}
        assert set(alts) == {"best_value", "cheapest", "comfort", "fastest"}
        cheapest = alts["cheapest"]
        assert cheapest["subtotal"] == min(a["subtotal"] for a in plan["alternatives"])
        assert all(a["fits_budget"] is not True or not a["taxes_pending"] for a in plan["alternatives"])
        trip = (await client.post(f"/v1/jobs/{job['id']}/plans/{plan['ref']}/accept?alternative=cheapest", headers=h)).json()
        missing = await client.post(f"/v1/jobs/{job['id']}/plans/{plan['ref']}/accept?alternative=nope", headers=h)
    offer_ids = {e.get("offer_id") for e in trip["events"]}
    chosen = {job["result"]["artifacts"][ref]["offer_id"] for ref in cheapest["choices"].values()}
    assert chosen <= offer_ids and missing.status_code == 404
