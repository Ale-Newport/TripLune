"""Runtime configuration. Every secret comes from the environment (or a local, git-ignored .env)."""

from __future__ import annotations

import os
from functools import lru_cache
from typing import Literal

from pydantic import Field, SecretStr
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_prefix="TRIPLUNE_", extra="ignore", env_ignore_empty=True)

    env: Literal["development", "test", "production"] = "development"
    api_base_url: str = "http://127.0.0.1:8000"
    database_url: str = "postgresql+asyncpg://localhost/triplune?host=/tmp"
    redis_url: str = "redis://127.0.0.1:6379/0"
    # "inline": jobs run in the API process (tests, single-node dev). "arq": jobs go to Redis and a worker runs them.
    job_runner: Literal["inline", "arq"] = "inline"
    worker_poll_seconds: float = 5.0  # arq queue poll; jobs are also woken on enqueue, so this only bounds latency
    database_ssl: bool = False  # hosted Postgres (Neon): TLS required
    database_pooled: bool = False  # connecting through a transaction pooler (Neon "-pooler" host, PgBouncer)

    # Auth
    jwt_secret: SecretStr = SecretStr("dev-only-change-me-0123456789abcdef0123456789abcdef")  # noqa: S105 - rejected in production
    jwt_access_ttl_minutes: int = 60
    jwt_refresh_ttl_days: int = 60
    allow_dev_login: bool = True  # disabled automatically in production, see effective_allow_dev_login
    apple_bundle_ids: list[str] = ["com.alejandronewport.triplune"]

    # Encryption for user-provided secrets (BYOK OpenAI keys, SIWC tokens). 32-byte urlsafe base64 Fernet keys,
    # comma separated; the first encrypts, all decrypt (rotation).
    encryption_keys: SecretStr = SecretStr("")

    # AI providers
    openai_api_key: SecretStr | None = None  # app-managed key (commercial mode). Optional.
    openai_base_url: str = "https://api.openai.com/v1"
    openai_model_fast: str = "gpt-6-luna"
    openai_model_smart: str = "gpt-6.2-sol"
    ai_monthly_budget_usd_per_user: float = 5.0
    siwc_client_id: str | None = None
    siwc_client_secret: SecretStr | None = None
    siwc_issuer: str = "https://auth.openai.com"

    # Commercial travel providers (all optional; adapters report "not configured" when missing)
    duffel_access_token: SecretStr | None = None
    duffel_base_url: str = "https://api.duffel.com"
    viator_api_key: SecretStr | None = None
    viator_base_url: str = "https://api.sandbox.viator.com/partner"
    liteapi_key: SecretStr | None = None
    liteapi_base_url: str = "https://api.liteapi.travel/v3.0"
    liteapi_book_url: str = "https://book.liteapi.travel/v3.0"
    booking_demand_token: SecretStr | None = None
    booking_demand_affiliate_id: str | None = None
    getyourguide_api_key: SecretStr | None = None
    # Live flight fares (self-serve key, free tier): https://ignav.com
    ignav_api_key: SecretStr | None = None
    ignav_base_url: str = "https://ignav.com/api"
    ignav_quota_limit: int = 1000  # free tier; raise it if you buy more requests
    ignav_quota_period: str = "lifetime"  # lifetime | month | day
    ignav_quota_reserve: int = 50  # kept for user-initiated re-checks before booking
    ignav_job_limit: int = 12  # max Ignav requests one research job may spend
    # Comma-separated provider ids switched off without a deploy (e.g. "xotelo,overpass").
    disabled_providers: str = ""
    studio_handles: str = ""  # Developer Studio access in production (comma-separated dev handles)
    # Keyless hotel rates from booking sites via Tripadvisor meta-search (no SLA on the free endpoints)
    xotelo_enabled: bool = True
    xotelo_base_url: str = "https://data.xotelo.com/api"

    # Free/open data sources
    contact_url: str = "https://github.com/triplune"  # sent in User-Agent as required by OSM/Wikimedia policies
    nominatim_base_url: str = "https://nominatim.openstreetmap.org"
    photon_base_url: str = "https://photon.komoot.io"
    overpass_urls: list[str] = Field(
        default_factory=lambda: [
            "https://overpass-api.de/api/interpreter",
            "https://overpass.private.coffee/api/interpreter",
            "https://overpass.kumi.systems/api/interpreter",
        ]
    )
    open_meteo_base_url: str = "https://api.open-meteo.com/v1"
    # The free Open-Meteo tier is non-commercial. For production set a key (uses customer-api.open-meteo.com).
    open_meteo_api_key: SecretStr | None = None
    open_meteo_geocoding_url: str = "https://geocoding-api.open-meteo.com/v1"
    frankfurter_base_url: str = "https://api.frankfurter.dev/v1"
    transitous_base_url: str = "https://api.transitous.org"
    govuk_base_url: str = "https://www.gov.uk"
    wikipedia_base_url: str = "https://{lang}.wikipedia.org"
    commons_api_url: str = "https://commons.wikimedia.org/w/api.php"
    osrm_base_url: str = "https://router.project-osrm.org"
    enable_osrm_demo: bool = False  # the public demo server is not for production traffic

    # Browser research (Playwright). Off unless explicitly enabled; only allow-listed domains.
    browser_research_enabled: bool = False
    browser_allowed_domains: list[str] = Field(
        default_factory=lambda: [
            "wikivoyage.org",
            "wikipedia.org",
            "gov.uk",
            "travel.state.gov",
        ]
    )

    # Storage for uploaded documents
    storage_dir: str = "./var/storage"
    # S3-compatible object storage (Cloudflare R2 in production). Empty bucket = local disk under storage_dir.
    storage_bucket: str = ""
    storage_endpoint: str = ""  # e.g. https://<account>.r2.cloudflarestorage.com
    storage_region: str = "auto"
    storage_access_key_id: SecretStr | None = None
    storage_secret_access_key: SecretStr | None = None
    max_upload_mb: int = 20

    # Push notifications (APNs token auth). Missing values => notifications are queued but not delivered.
    apns_key_id: str | None = None
    apns_team_id: str | None = None
    apns_private_key: SecretStr | None = None
    apns_use_sandbox: bool = True

    # Inbound email for forwarded confirmations (e.g. via a mail provider webhook)
    inbound_email_domain: str = "in.triplune.app"
    inbound_webhook_secret: SecretStr | None = None

    cors_origins: list[str] = []

    def assert_production_safe(self) -> None:
        """Refuse to start a production server with development secrets."""
        if self.env != "production":
            return
        problems = []
        if self.jwt_secret.get_secret_value().startswith("dev-only"):
            problems.append("TRIPLUNE_JWT_SECRET is the development default")
        if not self.encryption_keys.get_secret_value():
            problems.append("TRIPLUNE_ENCRYPTION_KEYS is empty")
        if not self.storage_bucket:
            problems.append("TRIPLUNE_STORAGE_BUCKET is empty (documents on local disk are lost on redeploy)")
        if "localhost" in self.database_url or "127.0.0.1" in self.database_url:
            problems.append("TRIPLUNE_DATABASE_URL points at localhost")
        if problems:
            raise RuntimeError("Unsafe production configuration: " + "; ".join(problems))

    @property
    def effective_allow_dev_login(self) -> bool:
        return self.allow_dev_login and self.env != "production"

    @property
    def user_agent(self) -> str:
        return f"TripLune/0.1 (+{self.contact_url})"


@lru_cache
def get_settings() -> Settings:
    return Settings(_env_file=_env_file())


def _env_file() -> str | None:
    """Unit tests never read the developer's .env (a local provider key must not change what they exercise);
    live tests opt back in with TRIPLUNE_TEST_READ_ENV_FILE=1 to use real keys."""
    if os.environ.get("TRIPLUNE_ENV") == "test" and os.environ.get("TRIPLUNE_TEST_READ_ENV_FILE") != "1":
        return None
    return ".env"
