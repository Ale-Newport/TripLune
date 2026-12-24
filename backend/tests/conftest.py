from __future__ import annotations

import os

os.environ.setdefault("TRIPLUNE_ENV", "test")
os.environ.setdefault("TRIPLUNE_DATABASE_URL", "postgresql+asyncpg://localhost/triplune_test?host=/tmp")
os.environ.setdefault("TRIPLUNE_ENCRYPTION_KEYS", "RODjwiaR7aVNTeahTrFkWTAkZ1WuARffeU8Jl8RNJeg=")
os.environ.setdefault("TRIPLUNE_JOB_RUNNER", "inline")
os.environ.setdefault("TRIPLUNE_STORAGE_DIR", "/tmp/triplune-test-storage")
# Offline tests never see provider keys. Live runs get them back (GitHub's "live" workflow passes them as env vars).
_PROVIDER_KEYS = {key: os.environ.pop(key) for key in ("TRIPLUNE_DUFFEL_ACCESS_TOKEN", "TRIPLUNE_VIATOR_API_KEY",
                                                        "TRIPLUNE_LITEAPI_KEY", "TRIPLUNE_OPENAI_API_KEY")
                  if key in os.environ}

import fakeredis.aioredis  # noqa: E402
import httpx  # noqa: E402
import pytest  # noqa: E402
import pytest_asyncio  # noqa: E402

from app.config import get_settings  # noqa: E402
from app.db import Base, engine  # noqa: E402
from app.providers import control  # noqa: E402
from app.providers.http import cache  # noqa: E402

get_settings.cache_clear()


def pytest_configure(config):
    """`-m live` runs against real providers, so it may use the keys in the developer's .env."""
    expr = config.getoption("markexpr") or ""
    if "live" in expr and "not live" not in expr:
        os.environ.update(_PROVIDER_KEYS)
        os.environ["TRIPLUNE_TEST_READ_ENV_FILE"] = "1"
        get_settings.cache_clear()


@pytest_asyncio.fixture(scope="session", autouse=True)
async def database():
    eng = engine()
    async with eng.begin() as conn:
        await conn.run_sync(Base.metadata.drop_all)
        await conn.run_sync(Base.metadata.create_all)
    yield
    await eng.dispose()


@pytest.fixture(autouse=True)
def fresh_cache():
    cache.use_client(fakeredis.aioredis.FakeRedis(decode_responses=True))
    cache._memory.clear()
    control.reset()
    yield


@pytest_asyncio.fixture
async def client():
    from app.main import app

    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as c:
        yield c


@pytest_asyncio.fixture
async def login(client):
    async def _login(handle: str, name: str | None = None) -> dict[str, str]:
        r = await client.post("/v1/auth/dev", json={"handle": handle, "display_name": name or handle.title()})
        assert r.status_code == 200, r.text
        return {"Authorization": f"Bearer {r.json()['access_token']}"}

    return _login


@pytest.fixture
def uid():
    import uuid

    return lambda: uuid.uuid4().hex[:10]
