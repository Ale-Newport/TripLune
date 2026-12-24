"""Developer Studio shows provider state without leaking secrets."""

from pydantic import SecretStr

from app.config import get_settings


async def test_studio_lists_providers_without_secrets(client, login, uid, monkeypatch):
    monkeypatch.setattr(get_settings(), "ignav_api_key", SecretStr("ign_secret_value_123"))
    h = await login(f"st{uid()}")
    r = await client.get("/v1/studio/providers", headers=h)
    assert r.status_code == 200
    body = r.json()
    names = {p["name"]: p for p in body["providers"]}
    assert names["ignav"]["configured"] is True and names["ignav"]["tier"] == 2
    assert names["duffel"]["tier"] == 1 and "quota" in names["ignav"]["health"]
    assert "ign_secret_value_123" not in r.text
    runs = (await client.get("/v1/studio/runs", headers=h)).json()
    assert set(runs["booking_attempts"]) == {"started", "succeeded", "rejected", "uncertain"}


async def test_studio_is_closed_in_production_unless_listed(client, login, uid, monkeypatch):
    handle = f"sp{uid()}"
    h = await login(handle)
    monkeypatch.setattr(get_settings(), "env", "production")
    assert (await client.get("/v1/studio/providers", headers=h)).status_code == 403
    monkeypatch.setattr(get_settings(), "studio_handles", f"someone,{handle}")
    assert (await client.get("/v1/studio/providers", headers=h)).status_code == 200
