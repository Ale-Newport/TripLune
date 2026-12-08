"""Common types for provider adapters.

Adapters translate a provider's API into these normalised shapes and must never fabricate values: anything the
provider did not return stays ``None``. Every offer carries provenance (provider, URL, check time, validity and a
verification level) so the UI can show the difference between a live price, a cached price, an estimate and a link.
"""

from __future__ import annotations

import enum
from datetime import UTC, date, datetime
from decimal import Decimal
from typing import Any, Literal

from pydantic import BaseModel, Field


def now_utc() -> datetime:
    return datetime.now(UTC)


class ProviderErrorKind(enum.StrEnum):
    not_configured = "not_configured"
    unauthorized = "unauthorized"
    rate_limited = "rate_limited"
    timeout = "timeout"
    http = "http"
    invalid_response = "invalid_response"
    blocked = "blocked"  # robots.txt / ToS / bot wall: we stop, we never try to get around it
    unsupported = "unsupported"


class ProviderError(Exception):
    def __init__(self, provider: str, kind: ProviderErrorKind, message: str, *, retryable: bool = False):
        super().__init__(f"{provider}: {message}")
        self.provider = provider
        self.kind = ProviderErrorKind(kind)
        self.message = message
        self.retryable = retryable

    def as_dict(self) -> dict[str, Any]:
        return {"provider": self.provider, "kind": self.kind.value, "message": self.message}


class ProviderInfo(BaseModel):
    name: str
    category: str
    label: str
    access: Literal["open", "key", "partner"]  # free/no key, self-serve key, commercial approval
    configured: bool
    capabilities: list[str] = []
    docs_url: str | None = None
    note: str | None = None


class GeoPoint(BaseModel):
    lat: float
    lon: float


class ImageRef(BaseModel):
    url: str
    thumb_url: str | None = None
    width: int | None = None
    height: int | None = None
    kind: Literal["photo", "illustration", "map"] = "photo"
    subject: str | None = None  # what the image actually depicts, as stated by its source
    attribution: str | None = None
    license: str | None = None
    source_url: str | None = None


class Place(BaseModel):
    name: str
    lat: float
    lon: float
    category: str | None = None
    subcategory: str | None = None
    address: str | None = None
    city: str | None = None
    country_code: str | None = None
    opening_hours: str | None = None  # raw OSM opening_hours syntax when known
    website: str | None = None
    phone: str | None = None
    wikidata: str | None = None
    wikipedia: str | None = None
    indoor: bool | None = None
    cuisine: str | None = None
    wheelchair: str | None = None
    stars: float | None = None
    source: str
    source_id: str
    source_url: str | None = None
    distance_m: float | None = None
    description: str | None = None
    image: ImageRef | None = None
    tags: dict[str, str] = {}


class OfferData(BaseModel):
    category: Literal["flight", "stay", "experience", "transport", "car", "restaurant"]
    provider: str
    external_id: str | None = None
    title: str
    url: str | None = None
    price_total: Decimal | None = None
    currency: str | None = None
    price_breakdown: dict[str, Any] | None = None
    taxes_included: bool | None = None
    party_size: int | None = None
    checked_at: datetime = Field(default_factory=now_utc)
    valid_until: datetime | None = None
    availability: Literal["available", "sold_out", "unknown"] = "unknown"
    verification: Literal["live", "cached", "observed", "estimate", "unverified"]
    cancellation: dict[str, Any] | None = None
    inclusions: dict[str, Any] | None = None
    data: dict[str, Any] = {}
    images: list[ImageRef] = []

    def dedupe_key(self) -> str:
        if self.category == "flight":
            segs = [
                f"{s.get('carrier')}{s.get('flight_number')}@{str(s.get('departing_at'))[:16]}"
                for sl in self.data.get("slices", [])
                for s in sl.get("segments", [])
            ]
            return "flight:" + "|".join(segs) if segs else f"flight:{self.provider}:{self.external_id}"
        if self.category == "stay":
            name = "".join(ch for ch in self.title.lower() if ch.isalnum())
            return f"stay:{name}:{self.data.get('check_in')}:{self.data.get('check_out')}"
        return f"{self.category}:{self.provider}:{self.external_id or self.title.lower()}"


class DailyWeather(BaseModel):
    date: date
    temp_max_c: float | None = None
    temp_min_c: float | None = None
    precipitation_probability: int | None = None
    precipitation_mm: float | None = None
    weather_code: int | None = None
    summary: str | None = None
    wind_max_kmh: float | None = None
    uv_index_max: float | None = None
    sunrise: str | None = None
    sunset: str | None = None


class HourlyWeather(BaseModel):
    time: str
    temp_c: float | None = None
    precipitation_probability: int | None = None
    precipitation_mm: float | None = None
    weather_code: int | None = None


class WeatherForecast(BaseModel):
    lat: float
    lon: float
    timezone: str | None = None
    source: str
    fetched_at: datetime = Field(default_factory=now_utc)
    daily: list[DailyWeather] = []
    hourly: list[HourlyWeather] = []
    current: dict[str, Any] | None = None
    attribution: str | None = None


class TransitLeg(BaseModel):
    mode: str
    from_name: str | None = None
    to_name: str | None = None
    departure: datetime | None = None
    arrival: datetime | None = None
    duration_minutes: int | None = None
    distance_m: float | None = None
    operator: str | None = None
    line: str | None = None
    headsign: str | None = None


class TransitItinerary(BaseModel):
    source: str
    departure: datetime | None = None
    arrival: datetime | None = None
    duration_minutes: int
    transfers: int = 0
    legs: list[TransitLeg] = []
    verification: Literal["live", "cached", "observed", "estimate", "unverified"] = "cached"
    booking_url: str | None = None
    note: str | None = None
