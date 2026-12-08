"""Live integration tests against real third-party endpoints. Run with: uv run pytest -m live

They verify the adapters against today's real responses (no mocks). They need network access and respect each
provider's usage policy (few requests, identifying User-Agent).
"""

from __future__ import annotations

from datetime import UTC, date, datetime, timedelta
from decimal import Decimal

import pytest

from app.config import get_settings
from app.providers import advice, airports, fx, geo, ignav, pois, transit, weather, wiki, xotelo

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
