"""Live integration tests against real third-party endpoints. Run with: uv run pytest -m live

They verify the adapters against today's real responses (no mocks). They need network access and respect each
provider's usage policy (few requests, identifying User-Agent).
"""

from __future__ import annotations

import random
import string
from datetime import UTC, date, datetime, timedelta
from decimal import Decimal

import pytest

from app.agents.llm import OpenAIResponses
from app.config import get_settings
from app.providers import advice, airports, duffel, fx, geo, ignav, pois, stays, transit, weather, wiki, xotelo
from app.providers.http import http
from tests.test_api import make_trip

pytestmark = pytest.mark.live


async def test_open_meteo_forecast_and_climate():
    fc = await weather.forecast(41.9028, 12.4964, days=7)
    assert len(fc.daily) == 7 and fc.daily[0].temp_max_c is not None and fc.current is not None
    outlook = await weather.climate_outlook(41.9028, 12.4964, date.today() + timedelta(days=60), date.today() + timedelta(days=62))
    assert len(outlook) == 3 and outlook[0].temp_max_c is not None


async def test_frankfurter_rates():
    value, rate, ref_date = await fx.convert(Decimal("100"), "GBP", "EUR")
    assert Decimal("90") < value < Decimal("140") and ref_date


async def test_geocoding_cities_and_places():
    cities = await geo.search_cities("Kyoto")
    assert cities[0].country_code == "JP" and cities[0].timezone == "Asia/Tokyo"
    places = await geo.search_places("Colosseum Rome")
    assert any("Colosse" in p.name or "Coloss" in p.name for p in places)


async def test_overpass_sights_and_indoor():
    # OpenStreetMap when a public Overpass instance answers, otherwise the Wikipedia geosearch fallback.
    sights = await pois.nearby(41.8902, 12.4922, categories=["sights"], radius_m=800, limit=20)
    assert sights and all(p.source in {"osm", "wikipedia"} for p in sights)
    indoor = await pois.nearby(41.9029, 12.4534, categories=["indoor"], radius_m=1500, limit=10)
    assert indoor and all(p.indoor for p in indoor)


async def test_wikipedia_summary_with_commons_attribution():
    s = await wiki.summary("Lisbon")
    assert s and "Portugal" in s.extract
    assert s.image and s.image.license and s.image.source_url and s.image.subject == "Lisbon"


async def test_govuk_travel_advice():
    adv = await advice.travel_advice("Japan")
    slugs = {p.slug for p in adv.parts}
    assert "entry-requirements" in slugs and adv.updated_at and adv.url.endswith("/japan")


async def test_transitous_london_paris_and_japan():
    when = datetime.now(UTC).replace(hour=8, minute=0) + timedelta(days=14)
    eu = await transit.plan(51.5308, -0.1238, 48.8809, 2.3553, when)
    assert eu and any("RAIL" in leg.mode for it in eu for leg in it.legs)
    jp = await transit.plan(35.6812, 139.7671, 34.9858, 135.7588, when)  # Tokyo -> Kyoto
    assert jp and min(it.duration_minutes for it in jp) < 240


async def test_airports_dataset():
    near = airports.nearest(51.5072, -0.1276, limit=5, max_km=80)
    assert {"LHR", "LCY"} & {a.iata for a in near}


async def test_xotelo_live_hotel_rates():
    """Real hotel prices without an API contract: Wikipedia → Wikidata (Tripadvisor ID) → Xotelo rates per site."""
    assert await xotelo.location_key("Lisboa", "es") == "g189158"
    checkin = date.today() + timedelta(days=75)
    offers = await xotelo.search(city="Lisbon", lat=38.7223, lon=-9.1393, checkin=checkin,
                                 checkout=checkin + timedelta(days=3), adults=2, currency="EUR", max_hotels=6)
    priced = [o for o in offers if o.price_total is not None]
    assert len(priced) >= 3, [o.title for o in offers]
    best = priced[0]
    assert best.verification == "live" and best.currency == "EUR" and best.price_breakdown["nights"] == 3
    assert best.price_total == Decimal(str(best.price_breakdown["per_night"])) * 3 * best.price_breakdown["rooms"]
    assert best.price_breakdown["sites"] and best.data["distance_to_center_km"] is not None


@pytest.mark.skipif(get_settings().ignav_api_key is None, reason="needs TRIPLUNE_IGNAV_API_KEY (free self-serve key)")
async def test_ignav_live_fares_and_sellers():
    depart = date.today() + timedelta(days=45)
    offers = await ignav.search(origin="LON", destination="LIS", depart=depart, adults=1, currency="EUR", limit=5)
    assert offers and offers[0].price_total is not None and offers[0].data["slices"][0]["segments"]
    sellers = await ignav.booking_links(offers[0].external_id)
    assert sellers and sellers[0]["url"].startswith("https://")


# --- Sandboxes and AI: these need the developer's keys (scripts/setup_keys.sh). No money moves. ----------------------

TEST_PAX = {"given_name": "Ana", "family_name": "Prueba", "email": "ana.prueba@example.com", "phone_number": "+442080160509"}  # example number from Duffel's API docs


async def _confirm_twice(client, h, tid, prep, passengers, uid):
    """Confirm a quote, then repeat the identical request: the second answer must replay the first (one booking)."""
    body = {"trip_id": tid, "confirm": True, "expected_total": str(prep["price_total"]),
            "expected_currency": prep["currency"], "passengers": passengers, "idempotency_key": f"live-{uid()}"}
    first = await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json=body, headers=h)
    assert first.status_code == 200, first.text
    again = await client.post(f"/v1/offers/{prep['quote_id']}/checkout/confirm", json=body, headers=h)
    assert again.status_code == 200, again.text
    assert again.json()["booking"]["id"] == first.json()["booking"]["id"]
    return first.json()


@pytest.mark.skipif(not duffel.is_test_mode(), reason="needs a Duffel test token (duffel_test_…)")
async def test_duffel_test_booking_end_to_end(client, login, uid, monkeypatch):
    """Search → re-check → confirm → retry through the API: one Duffel test order, labelled as a test price."""
    monkeypatch.setattr(ignav, "configured", lambda: False)  # keep Ignav's lifetime quota for real searches
    h = await login(f"live{uid()}")
    tid = (await make_trip(client, h, title="Zürich"))["trip"]["id"]
    tool = await client.post("/v1/tools/search_flights", json={"trip_id": tid, "arguments": {
        "origin": "BCN", "destination": "ZRH", "depart_date": (date.today() + timedelta(days=60)).isoformat(),
        "return_date": None, "adults": 1, "children_ages": [], "cabin": "economy", "direct_only": False,
        "rank_by": "cheapest"}}, headers=h)
    assert tool.status_code == 200, tool.text
    fares = [a for a in tool.json()["artifacts"].values() if a.get("provider") == "duffel"]
    assert fares, tool.json().get("result", {}).get("errors")
    # A test-environment fare is never a price: no total in its evidence, so it can't enter a budget or a proposal.
    assert all(a["evidence"]["verification_level"] == "sandbox" and a["evidence"]["total_price"] is None for a in fares)
    prep = (await client.post(f"/v1/offers/{fares[0]['offer_id']}/checkout/prepare", json={"trip_id": tid}, headers=h)).json()
    assert prep["mode"] == "in_app" and prep["test_mode"] is True and prep["passenger_kind"] == "passenger", prep
    assert prep["passenger_ids"] and all(str(p).startswith("pas_") for p in prep["passenger_ids"])
    # Airline sandboxes reject a second booking with the same name and itinerary, so each run uses a new surname.
    surname = "Prueba" + "".join(random.choice(string.ascii_lowercase) for _ in range(6))
    pax = [{**TEST_PAX, "family_name": surname, "id": pid, "born_on": "1990-05-04", "gender": "f", "title": "ms"}
           for pid in prep["passenger_ids"]]
    result = await _confirm_twice(client, h, tid, prep, pax, uid)
    booking = result["booking"]
    assert result["test_mode"] is True and booking["status"] == "confirmed" and booking["confirmation_code"]
    assert booking["provider"] == "Duffel (test mode)" and booking["details"]["order_id"].startswith("ord_")


@pytest.mark.skipif(not stays.liteapi_is_sandbox(), reason="needs a LiteAPI sandbox key (sand_…)")
async def test_liteapi_sandbox_booking_end_to_end(client, login, uid, monkeypatch):
    """Search → prebook → confirm → retry → cancel: one simulated LiteAPI hotel booking, labelled as a test price."""
    monkeypatch.setattr(xotelo, "configured", lambda: False)  # only the LiteAPI path is under test here
    h = await login(f"live{uid()}")
    tid = (await make_trip(client, h, title="Zürich"))["trip"]["id"]
    checkin = date.today() + timedelta(days=60)
    tool = await client.post("/v1/tools/search_stays", json={"trip_id": tid, "arguments": {
        "place": "Zurich", "checkin": checkin.isoformat(), "checkout": (checkin + timedelta(days=2)).isoformat(),
        "adults": 2, "rank_by": "cheapest"}}, headers=h)
    assert tool.status_code == 200, tool.text
    rooms = [a for a in tool.json()["artifacts"].values() if a.get("provider") == "liteapi"]
    assert rooms, tool.json().get("result", {}).get("errors")
    assert all(a["evidence"]["verification_level"] == "sandbox" and a["evidence"]["total_price"] is None for a in rooms)
    prep = (await client.post(f"/v1/offers/{rooms[0]['offer_id']}/checkout/prepare", json={"trip_id": tid}, headers=h)).json()
    assert prep["mode"] == "in_app" and prep["test_mode"] is True and prep["passenger_kind"] == "guest", prep
    assert prep["price_total"] and prep["valid_until"]
    result = await _confirm_twice(client, h, tid, prep, [TEST_PAX], uid)  # a hotel guest needs no passport fields
    booking = result["booking"]
    assert result["test_mode"] is True and booking["provider"] == "LiteAPI (sandbox)" and booking["confirmation_code"]
    assert booking["status"] == "confirmed" and booking["start_at"].startswith(checkin.isoformat())
    found = await http.get_json("liteapi", f"{get_settings().liteapi_book_url}/bookings",
                                params={"clientReference": result["attempt_id"]}, headers=stays._lite_headers())
    assert [b["bookingId"] for b in found["data"]] == [booking["details"]["booking_id"]]  # traceable by attempt id
    cancelled = await stays.liteapi_cancel(booking["details"]["booking_id"])
    assert str(cancelled["status"]).startswith("CANCELLED"), cancelled


@pytest.mark.skipif(get_settings().openai_api_key is None, reason="needs TRIPLUNE_OPENAI_API_KEY")
async def test_openai_responses_structured_answer():
    """One small real call to the configured fast model with a strict JSON schema (the shape the assistant relies on)."""
    schema = {"type": "object", "additionalProperties": False, "required": ["city", "country_code"],
              "properties": {"city": {"type": "string"}, "country_code": {"type": "string"}}}
    result = await OpenAIResponses(get_settings().openai_api_key.get_secret_value()).respond(
        instructions="Answer with the city and its ISO 3166-1 alpha-2 country code.",
        input_items=[{"role": "user", "content": "Which city is the Grossmünster in?"}], response_schema=schema)
    parsed = result.parsed()
    assert parsed == {"city": "Zurich", "country_code": "CH"} or (parsed or {}).get("country_code") == "CH", result.text
    assert result.usage.input_tokens > 0 and result.usage.output_tokens > 0
