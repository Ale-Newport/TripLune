"""Direct access to open data used by the app's manual (non-AI) screens: places, weather, FX, advice, airports."""

from __future__ import annotations

from datetime import date, timedelta
from decimal import Decimal
from typing import Any

from fastapi import APIRouter, HTTPException, Query, status

from app.providers import advice, airports, fx, geo, pois, registry, transit, weather, wiki
from app.providers.base import ProviderError
from app.security.auth import CurrentUser

router = APIRouter(tags=["data"])


def _fail(exc: ProviderError) -> HTTPException:
    code = status.HTTP_503_SERVICE_UNAVAILABLE if exc.retryable else status.HTTP_502_BAD_GATEWAY
    if exc.kind.value in {"unsupported", "not_configured"}:
        code = status.HTTP_404_NOT_FOUND
    return HTTPException(code, exc.as_dict())


@router.get("/providers")
async def providers(user: CurrentUser) -> list[dict[str, Any]]:
    return [p.model_dump() for p in registry.provider_infos()]


@router.get("/places/cities")
async def cities(user: CurrentUser, q: str = Query(min_length=2, max_length=100), language: str = "en") -> list[dict[str, Any]]:
    try:
        return [c.model_dump() for c in await geo.search_cities(q, language=language)]
    except ProviderError as exc:
        raise _fail(exc) from exc


@router.get("/places/search")
async def place_search(user: CurrentUser, q: str = Query(min_length=2, max_length=200), lat: float | None = None,
                       lon: float | None = None) -> list[dict[str, Any]]:
    try:
        return [p.model_dump() for p in await geo.search_places(q, near=(lat, lon) if lat is not None and lon is not None else None)]
    except ProviderError as exc:
        raise _fail(exc) from exc


@router.get("/places/nearby")
async def nearby(user: CurrentUser, lat: float, lon: float, category: str = "sights", radius_m: int = Query(2000, le=10000),
                 limit: int = Query(30, le=80)) -> list[dict[str, Any]]:
    try:
        return [p.model_dump() for p in await pois.nearby(lat, lon, categories=[category], radius_m=radius_m, limit=limit)]
    except ProviderError as exc:
        raise _fail(exc) from exc


@router.get("/places/guide")
async def guide(user: CurrentUser, name: str, lang: str = "en") -> dict[str, Any]:
    summary = await wiki.summary(name, lang=lang) or (await wiki.summary(name, lang="en") if lang != "en" else None)
    if summary is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "No guide found")
    return summary.model_dump()


@router.get("/weather")
async def get_weather(user: CurrentUser, lat: float, lon: float, start: date | None = None, end: date | None = None) -> dict[str, Any]:
    try:
        if start and (start - date.today()).days > 14:
            days = await weather.climate_outlook(lat, lon, start, end or start + timedelta(days=6))
            return {"kind": "climate", "daily": [d.model_dump(mode="json") for d in days], "attribution": weather.ATTRIBUTION}
        fc = await weather.forecast(lat, lon)
        return {"kind": "forecast", **fc.model_dump(mode="json")}
    except ProviderError as exc:
        raise _fail(exc) from exc


@router.get("/fx/rates")
async def fx_rates(user: CurrentUser, base: str = "EUR") -> dict[str, Any]:
    try:
        table = await fx.rates(base)
    except ProviderError as exc:
        raise _fail(exc) from exc
    return {**table, "rates": {k: float(v) for k, v in table["rates"].items()}}


@router.get("/fx/convert")
async def fx_convert(user: CurrentUser, amount: float, from_: str = Query(alias="from"), to: str = "EUR") -> dict[str, Any]:
    try:
        value, rate, ref_date = await fx.convert(Decimal(str(amount)), from_, to)
    except ProviderError as exc:
        raise _fail(exc) from exc
    return {"amount": float(value), "rate": float(rate), "date": ref_date, "source": "ECB via Frankfurter"}


@router.get("/advice/{country}")
async def travel_advice(country: str, user: CurrentUser) -> dict[str, Any]:
    try:
        return (await advice.travel_advice(country)).model_dump()
    except ProviderError as exc:
        raise _fail(exc) from exc


@router.get("/airports/search")
async def airport_search(user: CurrentUser, q: str = Query(min_length=2)) -> list[dict[str, Any]]:
    return [a.model_dump() for a in airports.search(q)]


@router.get("/airports/nearest")
async def airport_nearest(user: CurrentUser, lat: float, lon: float, limit: int = 3) -> list[dict[str, Any]]:
    return [a.model_dump() for a in airports.nearest(lat, lon, limit=limit, max_km=250)]


@router.get("/transit/plan")
async def transit_plan(user: CurrentUser, from_lat: float, from_lon: float, to_lat: float, to_lon: float,
                       when: str) -> list[dict[str, Any]]:
    from datetime import datetime

    try:
        dt = datetime.fromisoformat(when.replace("Z", "+00:00"))
        return [i.model_dump(mode="json") for i in await transit.plan(from_lat, from_lon, to_lat, to_lon, dt)]
    except ValueError as exc:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "when must be ISO 8601 with offset") from exc
    except ProviderError as exc:
        raise _fail(exc) from exc
