"""Provider control plane: flags, quotas with a re-check reserve, per-job budgets, breakers and honest cache times."""

from __future__ import annotations

import json
from datetime import UTC, date, datetime, timedelta

import httpx
import pytest
import respx

from app.config import get_settings
from app.providers import control, xotelo
from app.providers.base import ProviderError, ProviderErrorKind
from app.providers.http import cache, http

URL = "https://api.example.test/v1/search"


@pytest.fixture
def ignav_quota(monkeypatch):
    s = get_settings()
    monkeypatch.setattr(s, "ignav_quota_limit", 5)
    monkeypatch.setattr(s, "ignav_quota_reserve", 2)
    return s


async def test_quota_keeps_a_reserve_for_rechecks_and_counts_only_real_requests(ignav_quota):
    with respx.mock() as mock:
        route = mock.get(URL).mock(return_value=httpx.Response(200, json={"ok": True}))
        for _ in range(3):  # 5 - 2 reserved = 3 background requests
            await http.request("ignav", "GET", URL)
        with pytest.raises(ProviderError) as err:
            await http.request("ignav", "GET", URL)
        assert err.value.kind is ProviderErrorKind.rate_limited and "re-checks" in err.value.message
        with control.purpose("recheck"):  # a user-initiated re-check before booking may use the reserve
            await http.request("ignav", "GET", URL)
            await http.request("ignav", "GET", URL)
            with pytest.raises(ProviderError):
                await http.request("ignav", "GET", URL)
        assert route.call_count == 5
    assert (await control.health("ignav"))["quota"] == {
        "limit": 5, "period": "lifetime", "used": 5, "reserve": 2, "remaining": 0,
        "counted_by": "TripLune (requests sent since tracking began)"}
    # A refused attempt is not an outage: the breaker stays closed.
    assert (await control.health("ignav"))["state"] == "healthy"


async def test_cache_hits_spend_no_quota(ignav_quota):
    with respx.mock() as mock:
        route = mock.get(URL).mock(return_value=httpx.Response(200, json={"ok": True}))
        for _ in range(4):
            await http.get_json("ignav", URL, ttl=60)
    assert route.call_count == 1 and await control.quota_used("ignav") == 1


async def test_job_budget_limits_one_search_and_is_shared_by_child_tasks():
    with respx.mock() as mock:
        mock.get(URL).mock(return_value=httpx.Response(200, json={}))
        with control.job_budget({"xotelo": 2}) as budget:
            await http.request("xotelo", "GET", URL)
            await http.request("xotelo", "GET", URL)
            with pytest.raises(ProviderError) as err:
                await http.request("xotelo", "GET", URL)
            assert "query budget" in err.value.message and budget["xotelo"] == 0
        await http.request("xotelo", "GET", URL)  # outside a job there is no per-job limit


async def test_breaker_opens_after_repeated_failures_and_on_429():
    with respx.mock() as mock:
        mock.get(URL).mock(return_value=httpx.Response(500, text="boom"))
        for _ in range(4):  # xotelo opens after 4 consecutive failures
            with pytest.raises(ProviderError):
                await http.request("xotelo", "GET", URL, retries=0)
        route = mock.get(URL).mock(return_value=httpx.Response(200, json={}))
        calls = route.call_count
        with pytest.raises(ProviderError) as err:
            await http.request("xotelo", "GET", URL)
        assert "Paused" in err.value.message and route.call_count == calls  # no call while open
        assert (await control.health("xotelo"))["state"] == "down"
        mock.get("https://api.example.test/v1/rl").mock(return_value=httpx.Response(429, headers={"retry-after": "30"}))
        with pytest.raises(ProviderError):
            await http.request("transitous", "GET", "https://api.example.test/v1/rl", retries=0)
        health = await control.health("transitous")
        assert health["state"] == "rate_limited" and 25 <= health["paused_for_s"] <= 30


async def test_disabled_provider_is_never_called(monkeypatch):
    monkeypatch.setattr(get_settings(), "disabled_providers", "overpass, xotelo")
    with respx.mock(assert_all_called=False) as mock:
        route = mock.get(URL).mock(return_value=httpx.Response(200, json={}))
        with pytest.raises(ProviderError) as err:
            await http.request("xotelo", "GET", URL)
    assert err.value.kind is ProviderErrorKind.not_configured and route.call_count == 0
    assert (await control.health("overpass"))["state"] == "disabled"


async def test_cached_hotel_rates_keep_their_fetch_time_and_rechecks_skip_the_cache():
    base = get_settings().xotelo_base_url
    rates = {"result": {"rates": [{"code": "BookingCom", "name": "Booking.com", "rate": 120, "tax": None}]}, "error": None}
    args = dict(adults=2, rooms=1, currency="EUR")
    when = (date(2027, 3, 12), date(2027, 3, 14))
    with respx.mock() as mock:
        route = mock.get(url__startswith=f"{base}/rates").mock(return_value=httpx.Response(200, json=rates))
        await xotelo.rates_timed("g1-d1", *when, **args)
        # Age the cached entry by 20 minutes.
        client = await cache.redis()
        key = [k async for k in client.scan_iter("cache:*")][0]
        entry = json.loads(await client.get(key))
        old = datetime.now(UTC) - timedelta(minutes=20)
        await client.set(key, json.dumps({**entry, "__cached_at": old.isoformat()}))
        _, fetched_at = await xotelo.rates_timed("g1-d1", *when, **args)
        assert fetched_at == old and route.call_count == 1  # cache hit, reported with its real age
        with control.purpose("recheck"):
            _, rechecked_at = await xotelo.rates_timed("g1-d1", *when, **args)
        assert route.call_count == 2 and datetime.now(UTC) - rechecked_at < timedelta(seconds=5)


async def test_cache_entry_reports_original_fetch_time():
    await cache.set("k1", {"v": 1}, 60)
    value, at = await cache.get_entry("k1")
    assert value == {"v": 1} and at is not None and datetime.now(UTC) - at < timedelta(seconds=5)
