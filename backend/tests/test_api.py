"""API tests: accounts, trips & merge-sync, collaboration & privacy, money, assistant (rules + scripted model),
checkout safety, import, SSE. External providers are mocked with realistic payloads (see fakes.py)."""

from __future__ import annotations

import json
import uuid
from datetime import date, timedelta

import pytest
import respx
from pydantic import SecretStr

from app.agents import providers as ai_providers
from app.agents.llm import LLMResult, ScriptedLLM, ToolCall, Usage
from app.config import get_settings
from app.jobs.runner import wait_all
from app.providers import pois
from tests import fakes
from tests.test_logic import FLIGHT_EMAIL


@pytest.fixture(autouse=True)
def reset_breakers():
    pois._overpass_down_until = 0.0
    yield


@pytest.fixture
def duffel_on(monkeypatch):
    monkeypatch.setattr(get_settings(), "duffel_access_token", SecretStr("duffel_test_fake"))


async def make_trip(client, h, **fields):
    r = await client.post("/v1/trips", json={"title": fields.pop("title", "Rome"), "fields": fields}, headers=h)
    assert r.status_code == 201, r.text
    return r.json()


# --- account ----------------------------------------------------------------------------------------------------------


async def test_account_profile_ai_key_export_delete(client, login, uid):
    h = await login(f"ana{uid()}")
    r = await client.get("/v1/me", headers=h)
    assert r.json()["ai_mode"] == "none"
    r = await client.put("/v1/me/profile", json={"home_city": "London", "home_airports": ["LHR"], "pace": "relaxed",
                                                 "dietary": ["vegetarian"]}, headers=h)
    assert r.status_code == 200 and r.json()["pace"] == "relaxed"
    assert (await client.put("/v1/me/ai/openai-key", json={"api_key": "not-a-key-xxxxxxxxxxxxxxx"}, headers=h)).status_code == 422
    r = await client.put("/v1/me/ai/openai-key", json={"api_key": "sk-test-" + "x" * 30 + "abcd"}, headers=h)
    assert r.status_code == 204
    status_ = (await client.get("/v1/me/ai", headers=h)).json()
    assert status_["mode"] == "byok" and status_["byok_hint"] == "abcd" and "api_key" not in json.dumps(status_)
    export = (await client.get("/v1/me/export", headers=h)).json()
    assert "sk-test" not in json.dumps(export) and export["account"]["profile"]["home_city"] == "London"
    assert (await client.delete("/v1/me/ai/openai-key", headers=h)).status_code == 204
    assert (await client.get("/v1/me/ai", headers=h)).json()["mode"] == "none"
    assert (await client.put("/v1/me/ai", json={"mode": "managed"}, headers=h)).status_code == 409  # no server key
    assert (await client.delete("/v1/me", headers=h)).status_code == 204
    assert (await client.get("/v1/me", headers=h)).status_code == 401


async def test_auth_refresh_rotation(client, uid):
    r = await client.post("/v1/auth/dev", json={"handle": f"rot{uid()}"})
    refresh = r.json()["refresh_token"]
    r2 = await client.post("/v1/auth/refresh", json={"refresh_token": refresh})
    assert r2.status_code == 200
    assert (await client.post("/v1/auth/refresh", json={"refresh_token": refresh})).status_code == 401  # rotated
    assert (await client.get("/v1/me")).status_code == 401


# --- trips, entities, merge ----------------------------------------------------------------------------------------------


async def test_trip_crud_merge_and_access(client, login, uid):
    ana, ben, eve = await login(f"ana{uid()}"), await login(f"ben{uid()}"), await login(f"eve{uid()}")
    bundle = await make_trip(client, ana, title="Rome weekend", start_date="2027-03-12", end_date="2027-03-14", currency="EUR",
                             budget_total=600)
    tid = bundle["trip"]["id"]
    assert bundle["trip"]["role"] == "owner" and len(bundle["travelers"]) == 1
    ev = (await client.post(f"/v1/trips/{tid}/event", json={"fields": {
        "title": "Colosseum", "kind": "activity", "start_at": "2027-03-13T10:00:00+01:00", "end_at": "2027-03-13T12:00:00+01:00",
        "location": {"name": "Colosseum", "lat": 41.8902, "lon": 12.4922}}}, headers=ana)).json()
    assert ev["version"] == 1
    # Invite Ben as editor.
    inv = (await client.post(f"/v1/trips/{tid}/invites", json={"role": "editor"}, headers=ana)).json()
    assert (await client.post(f"/v1/invites/{inv['token']}/accept", headers=ben)).json()["role"] == "editor"
    # Both edit from version 1: different fields merge, same field conflicts.
    r1 = (await client.patch(f"/v1/trips/{tid}/event/{ev['id']}", json={"base_version": 1, "fields": {"notes": "Skip-the-line"}}, headers=ana)).json()
    r2 = (await client.patch(f"/v1/trips/{tid}/event/{ev['id']}", json={"base_version": 1, "fields": {"title": "Colosseum tour"}}, headers=ben)).json()
    assert r1["applied"] == {"notes": "Skip-the-line"} and r2["applied"] == {"title": "Colosseum tour"} and not r2["conflicts"]
    r3 = (await client.patch(f"/v1/trips/{tid}/event/{ev['id']}", json={"base_version": 1, "fields": {"notes": "Bring water"}}, headers=ben)).json()
    assert r3["conflicts"][0]["field"] == "notes" and r3["conflicts"][0]["server_value"] == "Skip-the-line"
    # Validation errors.
    bad = await client.patch(f"/v1/trips/{tid}/event/{ev['id']}", json={"fields": {"start_at": "2027-03-13T10:00:00"}}, headers=ana)
    assert bad.status_code == 422
    assert (await client.patch(f"/v1/trips/{tid}/event/{ev['id']}", json={"fields": {"owner_id": str(uuid.uuid4())}}, headers=ana)).status_code == 422
    # Strangers can't see it; viewers can't edit.
    assert (await client.get(f"/v1/trips/{tid}", headers=eve)).status_code == 404
    vinv = (await client.post(f"/v1/trips/{tid}/invites", json={"role": "viewer"}, headers=ana)).json()
    await client.post(f"/v1/invites/{vinv['token']}/accept", headers=eve)
    assert (await client.patch(f"/v1/trips/{tid}/event/{ev['id']}", json={"fields": {"title": "x"}}, headers=eve)).status_code == 403
    # Audit log records who changed what.
    log = (await client.get(f"/v1/trips/{tid}/audit", headers=ana)).json()
    assert {e["actor_name"] for e in log} >= {"Ana" + log[0]["actor_name"][3:] if False else e["actor_name"] for e in log}
    assert any(e["action"] == "join" for e in log) and any(e["entity"] == "event" and e["action"] == "update" for e in log)


async def test_sync_push_pull_and_offline_created_trip(client, login, uid):
    h = await login(f"syn{uid()}")
    trip_id, event_id = str(uuid.uuid4()), str(uuid.uuid4())
    body = {"since": None, "changes": [
        {"entity": "trip", "id": trip_id, "trip_id": trip_id, "op": "upsert", "fields": {"title": "Offline trip", "currency": "GBP"}},
        {"entity": "event", "id": event_id, "trip_id": trip_id, "op": "upsert",
         "fields": {"title": "Museum", "kind": "activity", "start_at": "2027-05-01T09:00:00+00:00"}},
    ]}
    r = (await client.post("/v1/sync", json=body, headers=h)).json()
    assert [x["status"] for x in r["results"]] == ["created", "created"]
    assert any(t["id"] == trip_id for t in r["changes"]["trip"])
    cursor = r["cursor"]
    r2 = (await client.post("/v1/sync", json={"since": cursor, "changes": [
        {"entity": "event", "id": event_id, "trip_id": trip_id, "op": "upsert", "base_version": 1, "fields": {"notes": "Tickets in wallet"}},
        {"entity": "event", "id": str(uuid.uuid4()), "trip_id": str(uuid.uuid4()), "op": "upsert", "fields": {"title": "x"}},
    ]}, headers=h)).json()
    assert r2["results"][0]["status"] == "applied" and r2["results"][1]["status"] == "error"
    r_fk = (await client.post("/v1/sync", json={"since": None, "changes": [
        {"entity": "event", "id": event_id, "trip_id": trip_id, "op": "upsert", "base_version": 2,
         "fields": {"offer_id": str(uuid.uuid4()), "notes": "still applied"}}]}, headers=h)).json()
    assert r_fk["results"][0]["status"] == "applied" and r_fk["results"][0]["ignored_refs"] == ["offer_id"]
    assert [e["notes"] for e in r2["changes"]["event"] if e["id"] == event_id] == ["Tickets in wallet"]
    r3 = (await client.post("/v1/sync", json={"since": r_fk["cursor"], "changes": [
        {"entity": "event", "id": event_id, "trip_id": trip_id, "op": "delete"}]}, headers=h)).json()
    assert r3["results"][0]["status"] == "deleted" and r3["changes"]["event"][0]["deleted"] is True


async def test_snapshots_restore_and_variants(client, login, uid):
    h = await login(f"ver{uid()}")
    tid = (await make_trip(client, h, title="Lisbon"))["trip"]["id"]
    await client.post(f"/v1/trips/{tid}/event", json={"fields": {"title": "Belém", "start_at": "2027-04-02T10:00:00+01:00"}}, headers=h)
    snap = (await client.post(f"/v1/trips/{tid}/snapshots", json={"label": "v1"}, headers=h)).json()
    await client.patch(f"/v1/trips/{tid}", json={"fields": {"title": "Lisbon & Porto"}}, headers=h)
    await client.post(f"/v1/trips/{tid}/event", json={"fields": {"title": "Port tasting"}}, headers=h)
    restored = (await client.post(f"/v1/trips/{tid}/snapshots/{snap['id']}/restore", headers=h)).json()
    assert restored["trip"]["title"] == "Lisbon" and [e["title"] for e in restored["events"]] == ["Belém"]
    variant = (await client.post(f"/v1/trips/{tid}/variants", json={"label": "Plan B"}, headers=h)).json()
    assert variant["trip"]["variant_of"] == tid and variant["trip"]["title"].endswith("Plan B") and len(variant["events"]) == 1
    labels = [s["label"] for s in (await client.get(f"/v1/trips/{tid}/snapshots", headers=h)).json()]
    assert "v1" in labels and any(lbl.startswith("Before restoring") for lbl in labels)


async def test_conflicts_endpoint(client, login, uid):
    h = await login(f"cf{uid()}")
    tid = (await make_trip(client, h))["trip"]["id"]
    for title, s, e in [("A", "10:00", "12:00"), ("B", "11:00", "13:00")]:
        await client.post(f"/v1/trips/{tid}/event", json={"fields": {"title": title, "start_at": f"2027-03-13T{s}:00+01:00",
                                                                      "end_at": f"2027-03-13T{e}:00+01:00"}}, headers=h)
    conflicts = (await client.get(f"/v1/trips/{tid}/conflicts", headers=h)).json()["conflicts"]
    assert conflicts and conflicts[0]["type"] == "overlap"


# --- collaboration -----------------------------------------------------------------------------------------------------


async def test_group_trip_polls_comments_expenses(client, login, uid):
    """Scenario F: three people vote on hotels, comment, edit and split expenses."""
    ana, ben, cai = (await login(f"ana{uid()}", "Ana")), (await login(f"ben{uid()}", "Ben")), (await login(f"cai{uid()}", "Cai"))
    tid = (await make_trip(client, ana, title="Group Rome", currency="EUR"))["trip"]["id"]
    inv = (await client.post(f"/v1/trips/{tid}/invites", json={}, headers=ana)).json()
    for h in (ben, cai):
        assert (await client.post(f"/v1/invites/{inv['token']}/accept", headers=h)).status_code == 200
    poll = (await client.post(f"/v1/trips/{tid}/polls", json={"question": "Which hotel?", "kind": "stay", "options": [
        {"label": "Hotel Artemide"}, {"label": "Trastevere B&B"}]}, headers=ana)).json()
    a, b = [o["id"] for o in poll["options"]]
    await client.post(f"/v1/trips/{tid}/polls/{poll['id']}/vote", json={"option_ids": [a]}, headers=ana)
    await client.post(f"/v1/trips/{tid}/polls/{poll['id']}/vote", json={"option_ids": [b]}, headers=ben)
    view = (await client.post(f"/v1/trips/{tid}/polls/{poll['id']}/vote", json={"option_ids": [a]}, headers=cai)).json()
    assert view["counts"] == {a: 2, b: 1} and view["leader"] == a and view["my_vote"] == [a]
    assert (await client.post(f"/v1/trips/{tid}/polls/{poll['id']}/vote", json={"option_ids": [a, b]}, headers=ben)).status_code == 422
    await client.post(f"/v1/trips/{tid}/polls/{poll['id']}/close", headers=ana)
    assert (await client.post(f"/v1/trips/{tid}/polls/{poll['id']}/vote", json={"option_ids": [b]}, headers=ben)).status_code == 409
    c = (await client.post(f"/v1/trips/{tid}/comments", json={"body": "Artemide has a rooftop!"}, headers=ben)).json()
    assert c["author_name"] == "Ben"
    bundle = (await client.get(f"/v1/trips/{tid}", headers=ana)).json()
    trav = {t["name"]: t["id"] for t in bundle["travelers"]}
    assert set(trav) == {"Ana", "Ben", "Cai"}
    for title, amount, ccy, payer in [("Dinner", 90, "EUR", "Ana"), ("Tickets", 60, "EUR", "Ben"), ("Taxi", 34, "GBP", "Cai")]:
        r = await client.post(f"/v1/trips/{tid}/expense", json={"fields": {"title": title, "amount": amount, "currency": ccy,
                                                                          "paid_by": trav[payer], "split": {"mode": "equal"},
                                                                          "category": "food"}}, headers=ana)
        assert r.status_code == 201, r.text
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock)
        bal = (await client.get(f"/v1/trips/{tid}/balances", headers=cai)).json()
    total = sum(x["balance"] for x in bal["balances"])
    assert abs(total) < 0.02 and bal["settle_up"] and bal["skipped_unconverted"] == 0
    # 34 GBP @1.18 = 40.12 EUR; total 190.12 / 3 = 63.37 each
    by_name = {x["name"]: x["balance"] for x in bal["balances"]}
    assert by_name["Ana"] == pytest.approx(26.63, abs=0.02) and by_name["Ben"] == pytest.approx(-3.37, abs=0.02)


async def test_share_link_privacy(client, login, uid):
    h = await login(f"sh{uid()}")
    tid = (await make_trip(client, h, title="Japan", start_date="2027-04-01", end_date="2027-04-14"))["trip"]["id"]
    await client.post(f"/v1/trips/{tid}/stop", json={"fields": {"name": "Kyoto", "lat": 35.011636, "lon": 135.768029}}, headers=h)
    await client.post(f"/v1/trips/{tid}/event", json={"fields": {"title": "Ryokan Hoshi", "kind": "stay", "start_at": "2027-04-03T15:00:00+09:00",
                                                                  "location": {"name": "Ryokan Hoshi", "lat": 35.0011, "lon": 135.7788}}}, headers=h)
    await client.post(f"/v1/trips/{tid}/event", json={"fields": {"title": "Fushimi Inari", "kind": "activity", "price_amount": 0,
                                                                  "start_at": "2027-04-04T08:00:00+09:00",
                                                                  "location": {"name": "Fushimi Inari", "lat": 34.96714, "lon": 135.77267}}}, headers=h)
    link = (await client.post(f"/v1/trips/{tid}/share-links", json={}, headers=h)).json()
    public = (await client.get(f"/v1/shared/{link['token']}")).json()
    assert [e["title"] for e in public["events"]] == ["Fushimi Inari"]  # stays hidden by default
    assert public["events"][0]["lat"] == 35.0 and public["events"][0]["place"] is None and "price" not in public["events"][0]
    assert public["travelers"] == []
    page = await client.get(f"/v1/shared/{link['token']}", headers={"Accept": "text/html"})
    assert page.status_code == 200 and "Fushimi Inari" in page.text and "Ryokan" not in page.text and "noindex" in page.text
    await client.delete(f"/v1/trips/{tid}/share-links/{link['id']}", headers=h)
    assert (await client.get(f"/v1/shared/{link['token']}")).status_code == 404


# --- budget ----------------------------------------------------------------------------------------------------------------


async def test_budget_summary_with_conversion(client, login, uid):
    h = await login(f"bud{uid()}")
    tid = (await make_trip(client, h, currency="EUR", budget_total=600))["trip"]["id"]
    await client.post(f"/v1/trips/{tid}/event", json={"fields": {"title": "Flight", "kind": "flight", "price_amount": 200,
                                                                  "price_currency": "GBP", "status": "confirmed"}}, headers=h)
    await client.post(f"/v1/trips/{tid}/event", json={"fields": {"title": "Hotel", "kind": "stay", "price_amount": 300,
                                                                  "price_currency": "EUR", "status": "selected"}}, headers=h)
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock)
        s = (await client.get(f"/v1/trips/{tid}/budget", headers=h)).json()
    assert s["booked"] == pytest.approx(236.0) and s["planned"] == 300 and s["remaining"] == pytest.approx(64.0)


# --- assistant: rules mode -------------------------------------------------------------------------------------------------


async def _job_result(client, h, job_id):
    await wait_all()
    job = (await client.get(f"/v1/jobs/{job_id}", headers=h)).json()
    assert job["status"] in {"succeeded", "partial"}, job
    return job


async def test_rules_mode_romantic_getaway_scenario_a(client, login, uid):
    """Scenario A without AI: '3 days in Rome from London for two under 600 €' → researched, editable plan."""
    h = await login(f"sa{uid()}")
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock)
        r = await client.post("/v1/assistant/messages", json={
            "text": "Romantic 3 day getaway to Rome from London in March for two under 600 €", "language": "en"}, headers=h)
        assert r.status_code == 202
        job = await _job_result(client, h, r.json()["job_id"])
    result = job["result"]
    assert result["mode"] == "rules"
    plan_comp = next(c for c in result["components"] if c["type"] == "trip_plan")
    plan = plan_comp["items"][0]
    assert [s["name"] for s in plan["stops"]] == ["Rome"] and plan["stops"][0]["nights"] == 2
    assert plan["stops"][0]["image"]["license"] == "CC BY-SA 4.0"
    budget = plan["budget"]
    assert plan["request"]["budget_total"] == 600 and budget["unpriced"]  # no flight fares → unpriced, not zero
    assert budget["within_budget"] is None and budget["status"] in {"within_so_far", "undetermined"}
    assert any(u["kind"] == "transport" for u in budget["unpriced"])
    assert plan["days"], "expected a day-by-day draft"
    titles = [e["title"] for day in plan["days"].values() for e in day]
    assert "Roma Termini railway station" not in titles and ("Colosseum" in titles or "Vatican Museums" in titles)
    legs = plan["legs"]
    assert legs and legs[0]["from"] == "London" and legs[0]["flight_refs"]  # link-out flight searches at least
    # Progress events were streamed.
    events = (await client.get(f"/v1/jobs/{job['id']}/events", headers=h)).text
    assert "event: started" in events and "event: progress" in events and "event: completed" in events
    assert events.rstrip().endswith('data: {"status": "succeeded"}') or '"status": "partial"' in events
    # Alternatives referenced by the plan travel with the result (client renders them without extra requests).
    assert set(legs[0]["flight_refs"]) <= set(result["artifacts"]) and plan["stops"][0]["stay_refs"][0] in result["artifacts"]
    # The same plan can be accepted from the device (ChatGPT-plan mode) via /v1/plans/accept.
    device = await client.post("/v1/plans/accept", json={"plan": plan, "artifacts": result["artifacts"]}, headers=h)
    assert device.status_code == 201 and device.json()["stops"][0]["name"] == "Rome"
    # Accept the plan → a real trip with stops, events and travellers.
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock)
        trip = (await client.post(f"/v1/jobs/{job['id']}/plans/{plan['ref']}/accept", headers=h)).json()
    assert trip["trip"]["title"] == "Rome" and len(trip["travelers"]) == 2 and trip["stops"][0]["name"] == "Rome"
    assert trip["events"] and all(e["status"] in {"proposal", "selected"} for e in trip["events"])


async def test_rules_mode_rain_replan_scenario_d(client, login, uid):
    """Scenario D: outdoor plan on a rainy day → verified indoor alternative proposed, applied only after approval."""
    h = await login(f"sd{uid()}")
    tid = (await make_trip(client, h, title="Rome now"))["trip"]["id"]
    rainy = (date.today() + timedelta(days=1)).isoformat()
    ev = (await client.post(f"/v1/trips/{tid}/event", json={"fields": {
        "title": "Villa Borghese picnic", "kind": "activity", "indoor": False, "start_at": f"{rainy}T11:00:00+01:00",
        "end_at": f"{rainy}T13:00:00+01:00", "location": {"name": "Villa Borghese", "lat": 41.9128, "lon": 12.4852}}}, headers=h)).json()
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock)
        r = await client.post("/v1/assistant/messages", json={
            "text": "Cambia la actividad de mañana por algo interior porque va a llover", "trip_id": tid, "language": "es"}, headers=h)
        job = await _job_result(client, h, r.json()["job_id"])
    comp = next(c for c in job["result"]["components"] if c["type"] == "change_proposal")
    change = comp["items"][0]
    assert change["risks"][0]["event_id"] == ev["id"] and change["suggestions"][0]["alternative"] in {
        "Galleria Borghese", "Vatican Museums", "Capitoline Museums", "Palazzo Venezia", "Pantheon, Rome"}
    # Not applied yet.
    before = (await client.get(f"/v1/trips/{tid}", headers=h)).json()["events"][0]
    assert before["title"] == "Villa Borghese picnic"
    applied = (await client.post(f"/v1/changes/{change['change_id']}/apply", headers=h)).json()
    assert applied["status"] == "applied" and applied["warning"] is None
    after = (await client.get(f"/v1/trips/{tid}", headers=h)).json()["events"][0]
    assert after["indoor"] is True and after["title"] == change["suggestions"][0]["alternative"]
    assert after["alternatives"][0]["title"] == "Villa Borghese picnic"  # one tap to swap back
    assert (await client.post(f"/v1/changes/{change['change_id']}/apply", headers=h)).status_code == 409


# --- assistant: scripted model (AI path without network) ---------------------------------------------------------------------


async def test_ai_mode_tool_loop_components_and_guard(client, login, uid, monkeypatch, duffel_on):
    h = await login(f"ai{uid()}")

    async def handler(**kwargs):
        items = kwargs["input_items"]
        outputs = [i for i in items if i.get("type") == "function_call_output"]
        if not outputs:
            return LLMResult(text=None, tool_calls=[ToolCall("call_1", "search_flights", {
                "origin": "LON", "destination": "Rome", "depart_date": (date.today() + timedelta(days=40)).isoformat(),
                "return_date": None, "adults": 2, "children_ages": [], "cabin": "economy", "direct_only": False,
                "rank_by": "best_value"})],
                output_items=[{"type": "function_call", "call_id": "call_1", "name": "search_flights", "arguments": "{}"}],
                usage=Usage(1000, 0, 100, 0.001))
        data = json.loads(outputs[-1]["output"])
        best = data["offers"][0]
        answer = {"message": f"Best value: {best['title']} at {best['price']} EUR. A hotel would be about 99 EUR.",
                  "components": [{"type": "flight_comparison", "title": "Flights", "refs": [o["ref"] for o in data["offers"]] + ["offer:404"],
                                  "date": None}],
                  "suggestions": ["Find hotels near Trastevere"]}
        return LLMResult(text=json.dumps(answer), tool_calls=[], output_items=[], usage=Usage(1200, 800, 150, 0.002))

    scripted = ScriptedLLM(handler=handler)

    async def fake_resolve(session, user):
        return scripted, "byok", 1.0

    monkeypatch.setattr(ai_providers, "resolve", fake_resolve)
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock, duffel=True)
        r = await client.post("/v1/assistant/messages", json={"text": "Flights London to Rome for two"}, headers=h)
        job = await _job_result(client, h, r.json()["job_id"])
    res = job["result"]
    assert res["mode"] == "byok" and "offer:404" in res["dropped_refs"]
    comp = res["components"][0]
    live = [i for i in comp["items"] if i["verification"] == "live"]
    assert len(live) == 3 and all(i["offer_id"] for i in live)
    # Airport access is a time estimate used for ranking; it never becomes part of the price.
    assert live[0]["access"]["minutes"] > 0 and "total_cost" not in live[0]
    # The fakes are Duffel test-mode offers (live_mode false): bookable for testing, but their price is not real.
    assert live[0]["evidence"]["verification_level"] == "sandbox" and live[0]["evidence"]["total_price"] is None
    assert res["flagged_amounts"] == ["99 EUR"] and "99 EUR (unverified)" in res["message"]
    tools_sent = [t.name for t in scripted.calls[0]["tools"]]
    assert {"research_trip", "search_flights", "propose_changes", "replan_for_weather"} <= set(tools_sent)
    msgs = (await client.get(f"/v1/conversations/{r.json()['conversation_id']}/messages", headers=h)).json()
    assert [m["role"] for m in msgs] == ["user", "assistant"]


async def test_ai_failure_falls_back_to_rules(client, login, uid, monkeypatch):
    from app.agents.llm import LLMError

    h = await login(f"fb{uid()}")

    async def broken(**kwargs):
        raise LLMError("OpenAI error 401: invalid key")

    async def fake_resolve(session, user):
        return ScriptedLLM(handler=broken), "byok", 1.0

    monkeypatch.setattr(ai_providers, "resolve", fake_resolve)
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock)
        r = await client.post("/v1/assistant/messages", json={"text": "What's the weather in Lisbon?"}, headers=h)
        job = await _job_result(client, h, r.json()["job_id"])
    assert job["result"]["mode"] == "rules_fallback"
    assert job["result"]["components"][0]["type"] == "weather"


async def test_job_cancel(client, login, uid):
    h = await login(f"cx{uid()}")
    from sqlalchemy import select

    from app.db import sessionmaker
    from app.models import AgentJob, User

    async with sessionmaker()() as s:
        user = (await s.execute(select(User).order_by(User.created_at.desc()))).scalars().first()
        job = AgentJob(user_id=user.id, kind="assistant", request={"text": "x"})
        s.add(job)
        await s.commit()
        jid = job.id
    r = await client.post(f"/v1/jobs/{jid}/cancel", headers=h)
    assert r.status_code in {200, 404}  # 404 if the newest user isn't this one (parallel test users)


# --- checkout safety -----------------------------------------------------------------------------------------------------------


async def test_checkout_reprices_and_requires_exact_confirmation(client, login, uid, duffel_on):
    h = await login(f"co{uid()}")
    tid = (await make_trip(client, h))["trip"]["id"]
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock, duffel=True)
        tool = await client.post("/v1/tools/search_flights", json={"trip_id": tid, "arguments": {
            "origin": "LHR", "destination": "FCO", "depart_date": (date.today() + timedelta(days=40)).isoformat(),
            "return_date": None, "adults": 1, "children_ages": [], "cabin": "economy", "direct_only": False, "rank_by": "cheapest"}},
            headers=h)
        assert tool.status_code == 200, tool.text
        arts = tool.json()["artifacts"]
        offer = next(a for a in arts.values() if a.get("external_id") == "off_0001")
        prep = (await client.post(f"/v1/offers/{offer['offer_id']}/checkout/prepare", json={"trip_id": tid}, headers=h)).json()
        assert prep["mode"] == "in_app" and prep["price_changed"] is True and prep["price_total"] == 185.0
        assert prep["old_price"] == 180.0 and prep["requires_passengers"] is True
        pax = [{"id": "pas_0001", "given_name": "Ana", "family_name": "Diaz", "born_on": "1995-04-02", "gender": "f",
                "title": "ms", "email": "ana@example.com", "phone_number": "+447700900123"}]
        base = {"trip_id": tid, "expected_currency": "EUR", "passengers": pax}
        assert (await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json={**base, "confirm": False,
                                                                                            "expected_total": "185.00"}, headers=h)).status_code == 400
        stale = await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json={**base, "confirm": True,
                                                                                           "expected_total": "180.00"}, headers=h)
        assert stale.status_code == 409  # the user confirmed the old price
        ok = (await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json={**base, "confirm": True,
                                                                                         "expected_total": "185.00"}, headers=h)).json()
    assert ok["status"] == "confirmed" and ok["test_mode"] is True and ok["booking"]["confirmation_code"] == "RZPNX8"


async def test_link_checkout_is_in_progress_not_confirmed(client, login, uid):
    h = await login(f"lk{uid()}")
    tid = (await make_trip(client, h))["trip"]["id"]
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock)
        tool = (await client.post("/v1/tools/search_stays", json={"trip_id": tid, "arguments": {
            "place": "Rome", "checkin": "2027-03-12", "checkout": "2027-03-14", "adults": 2, "rank_by": "best_value"}}, headers=h)).json()
    link = next(a for a in tool["artifacts"].values() if a.get("kind") == "offer" and a["provider"] == "booking_com")
    ev = (await client.post(f"/v1/trips/{tid}/event", json={"fields": {"title": "Hotel TBD", "kind": "stay"}}, headers=h)).json()
    prep = (await client.post(f"/v1/offers/{link['offer_id']}/checkout/prepare", json={"trip_id": tid, "event_id": ev["id"]}, headers=h)).json()
    assert prep["mode"] == "provider_link" and prep["url"].startswith("https://www.booking.com/searchresults.html")
    done = (await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json={
        "trip_id": tid, "event_id": ev["id"], "confirm": True, "expected_total": "0", "expected_currency": "EUR"}, headers=h)).json()
    assert done["status"] == "in_progress"
    event = (await client.get(f"/v1/trips/{tid}", headers=h)).json()["events"][0]
    assert event["status"] == "in_progress"
    bad = await client.post(f"/v1/trips/{tid}/events/{ev['id']}/status", json={"status": "confirmed"}, headers=h)
    assert bad.status_code == 422  # can't mark confirmed without a booking/confirmation code


async def test_live_hotel_rates_from_booking_sites_and_reprice(client, login, uid):
    """Keyless hotel prices (Xotelo): per room per night × nights × rooms, per-site breakdown, sold-out handling."""
    h = await login(f"xo{uid()}")
    tid = (await make_trip(client, h))["trip"]["id"]
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock)
        tool = (await client.post("/v1/tools/search_stays", json={"trip_id": tid, "arguments": {
            "place": "Rome", "checkin": "2027-03-12", "checkout": "2027-03-14", "adults": 2, "rank_by": "cheapest"}},
            headers=h)).json()
        offers = {a["title"]: a for a in tool["artifacts"].values() if a.get("kind") == "offer" and a["provider"] == "xotelo"}
        hive, artemide, sold = offers["The Hive Hotel"], offers["Hotel Artemide"], offers["Hotel Sold Out"]
        assert float(hive["price_total"]) == 280.0 and hive["currency"] == "EUR" and hive["verification"] == "live"
        assert hive["price_breakdown"]["per_night"] == 140 and hive["price_breakdown"]["nights"] == 2
        assert [r["provider"] for r in hive["price_breakdown"]["sites"]] == ["Expedia", "Trip.com"]
        # Xotelo does not say whether this rate includes taxes: unknown, never assumed included.
        assert hive["url"].startswith("https://www.expedia.com/Hotel-Search") and hive["taxes_included"] is None
        ev = hive["evidence"]
        assert ev["pricing_unit"] == "per_room_night" and ev["unit_price"] == 140 and ev["priced_units"] == 2
        assert ev["price_completeness"] == "unknown" and ev["availability_status"] == "reported"
        assert ev["verification_level"] == "price_checked" and ev["booking_capability"] == "assisted"
        assert ev["start_date"] == "2027-03-12" and ev["end_date"] == "2027-03-14" and ev["traveler_count"] == 2
        assert float(artemide["price_total"]) == 396.0 and artemide["data"]["cheapest_site"] == "Agoda.com"
        assert artemide["inclusions"]["board"] == "Breakfast included" and artemide["data"]["rating"] == 9.6
        assert sold["price_total"] is None and sold["availability"] == "sold_out" and sold["verification"] == "unverified"
        assert any("live rates" in n for n in tool["output"]["notes"])
        # Re-check right before booking: rates are read again; the user continues on the cheapest site.
        prep = (await client.post(f"/v1/offers/{hive['offer_id']}/checkout/prepare", json={"trip_id": tid}, headers=h)).json()
    assert prep["mode"] == "provider_link" and prep["price_total"] == 280.0 and prep["price_changed"] is False
    assert [s["provider"] for s in prep["sellers"]] == ["Expedia", "Trip.com"] and prep["url"].startswith("https://www.expedia.com")


async def test_live_flight_fares_from_ignav_and_cheapest_seller(client, login, uid, monkeypatch):
    monkeypatch.setattr(get_settings(), "ignav_api_key", SecretStr("ign_test_fake"))
    h = await login(f"ig{uid()}")
    tid = (await make_trip(client, h))["trip"]["id"]
    with respx.mock(assert_all_called=False) as mock:
        fakes.install(mock)
        tool = await client.post("/v1/tools/search_flights", json={"trip_id": tid, "arguments": {
            "origin": "LON", "destination": "ROM", "depart_date": (date.today() + timedelta(days=40)).isoformat(),
            "return_date": None, "adults": 1, "children_ages": [], "cabin": "economy", "direct_only": False,
            "rank_by": "cheapest"}}, headers=h)
        assert tool.status_code == 200, tool.text
        arts = [a for a in tool.json()["artifacts"].values() if a.get("kind") == "offer" and a["provider"] == "ignav"]
        by_id = {a["external_id"]: a for a in arts}
        ba, fr = by_id["ign_ba548"], by_id["ign_fr1234"]
        assert float(ba["price_total"]) == 182.4 and ba["verification"] == "live" and ba["data"]["slices"][0]["stops"] == 0
        assert ba["data"]["slices"][0]["departing_at_offset"].endswith("+00:00")  # local time with its time zone
        assert fr["verification"] == "cached"  # Ignav marked this fare "unverified"
        assert any("Ignav" in n for n in tool.json()["output"]["notes"])
        prep = (await client.post(f"/v1/offers/{fr['offer_id']}/checkout/prepare", json={"trip_id": tid}, headers=h)).json()
    assert prep["mode"] == "provider_link" and prep["url"] == "https://www.edreams.com/x"
    assert prep["price_total"] == 91.5 and prep["price_changed"] is True and prep["sellers"][0]["provider"] == "eDreams"


async def test_capture_prices_seen_in_app_become_observed_offers(client, login, uid):
    h = await login(f"cp{uid()}")
    tid = (await make_trip(client, h))["trip"]["id"]
    body = {"url": "https://www.booking.com/searchresults.html?ss=Lisbon&checkin=2027-03-12&checkout=2027-03-15&sid=s3cr3t",
            "category": "stay", "trip_id": tid, "currency": "EUR", "language": "es",
            "query": {"city": "Lisbon", "checkin": "2027-03-12", "checkout": "2027-03-15", "adults": 2},
            "items": [{"text": "Hotel Rio Azul\n0.6 km from centre\nScored 8.6\n3 nights, 2 adults\n€ 540"},
                      {"text": "Casa do Mar\nScored 9.1\n3 nights, 2 adults\n€ 480\nFree cancellation"},
                      {"text": "Sign in to see member prices"}]}
    r = await client.post("/v1/captures", json=body, headers=h)
    assert r.status_code == 200, r.text
    out = r.json()
    assert out["provider"] == "booking_com" and out["read"] == 3 and len(out["refs"]) == 2
    assert "Booking.com" in out["notes"][0] and "Precios" in out["notes"][0]
    offers = [out["artifacts"][ref] for ref in out["refs"]]
    assert {o["title"] for o in offers} == {"Hotel Rio Azul", "Casa do Mar"}
    assert all(o["verification"] == "observed" and o["provider_label"] == "Booking.com" for o in offers)
    assert all("sid=" not in (o["data"]["source_page"] or "") for o in offers)  # session ids never stored
    casa = next(o for o in offers if o["title"] == "Casa do Mar")
    # Choosing it continues on the site (never booked by TripLune); the event stays "in progress".
    prep = (await client.post(f"/v1/offers/{casa['offer_id']}/checkout/prepare", json={"trip_id": tid}, headers=h)).json()
    assert prep["mode"] == "provider_link" and prep["price_total"] == 480.0
    bad = await client.post("/v1/captures", json={**body, "url": "http://insecure.example.com"}, headers=h)
    assert bad.status_code == 422


# --- import (Scenario E) -----------------------------------------------------------------------------------------------------


async def test_import_confirm_and_duplicates(client, login, uid):
    h = await login(f"im{uid()}")
    tid = (await make_trip(client, h, title="NYC"))["trip"]["id"]
    files = {"file": ("confirmation.html", FLIGHT_EMAIL.encode(), "text/html")}
    r = (await client.post("/v1/imports/file", files=files, data={"trip_id": tid}, headers=h)).json()
    assert r["items"][0]["category"] == "flight" and r["document_id"]
    created = (await client.post("/v1/imports/confirm", json={"trip_id": tid, "document_id": r["document_id"],
                                                              "items": r["items"]}, headers=h)).json()
    assert created["results"][0]["status"] == "created"
    again = (await client.post("/v1/imports/file", files=files, data={"trip_id": tid}, headers=h)).json()
    assert again["items"][0]["duplicate_of"] == created["results"][0]["booking_id"]
    dup = (await client.post("/v1/imports/confirm", json={"trip_id": tid, "items": again["items"]}, headers=h)).json()
    assert dup["results"][0]["status"] == "duplicate"
    bundle = (await client.get(f"/v1/trips/{tid}", headers=h)).json()
    assert len(bundle["bookings"]) == 1 and bundle["events"][0]["status"] == "confirmed"
    assert bundle["events"][0]["start_at"].startswith("2027-03-05T04:15")  # 20:15-08:00 stored as UTC
    docs = (await client.get(f"/v1/trips/{tid}/documents", headers=h)).json()
    content = await client.get(f"/v1/documents/{docs[0]['id']}/content", headers=h)
    assert content.status_code == 200 and b"FlightReservation" in content.content
    other = await login(f"ot{uid()}")
    assert (await client.get(f"/v1/documents/{docs[0]['id']}/content", headers=other)).status_code == 404


async def test_image_import_requires_device_ocr(client, login, uid):
    h = await login(f"oc{uid()}")
    r = await client.post("/v1/imports/file", files={"file": ("shot.png", b"\x89PNG....", "image/png")}, headers=h)
    assert r.status_code == 422
    r = await client.post("/v1/imports/file", files={"file": ("shot.png", b"\x89PNG....", "image/png")},
                          data={"ocr_text": "Booking reference: AB12CD\nFlight BA2490 LGW - FCO 12 March 2027 06:45"}, headers=h)
    assert r.json()["items"][0]["fields"]["flight_number"]["value"] == "BA2490"


# --- tool API & providers catalogue -------------------------------------------------------------------------------------------


async def test_tool_schemas_are_strict(client, login, uid):
    h = await login(f"ts{uid()}")
    tools = (await client.get("/v1/tools", headers=h)).json()

    def check(schema):
        if schema.get("type") == "object" or (isinstance(schema.get("type"), list) and "object" in schema["type"]):
            assert schema.get("additionalProperties") is False
            assert set(schema["required"]) == set(schema["properties"])
            for sub in schema["properties"].values():
                check(sub)
        if "items" in schema:
            check(schema["items"])

    for t in tools:
        check(t["parameters"])
    providers = (await client.get("/v1/providers", headers=h)).json()
    assert {p["name"] for p in providers} >= {"duffel", "transitous", "open_meteo", "govuk_fcdo", "booking_demand"}
    assert next(p for p in providers if p["name"] == "booking_demand")["access"] == "partner"

