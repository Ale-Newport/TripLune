"""Open-Meteo forecast (16 days) plus a historical-climate fallback for dates beyond the forecast horizon."""

from __future__ import annotations

from datetime import date, timedelta
from statistics import mean
from typing import Any

from app.config import get_settings
from app.providers.base import DailyWeather, HourlyWeather, ProviderError, ProviderErrorKind, WeatherForecast
from app.providers.http import http

PROVIDER = "open_meteo"
ATTRIBUTION = "Weather data by Open-Meteo.com (CC BY 4.0)"

# WMO weather interpretation codes → short English summary. The iOS app maps codes to SF Symbols itself.
WMO: dict[int, str] = {
    0: "Clear sky", 1: "Mainly clear", 2: "Partly cloudy", 3: "Overcast", 45: "Fog", 48: "Rime fog",
    51: "Light drizzle", 53: "Drizzle", 55: "Heavy drizzle", 56: "Freezing drizzle", 57: "Freezing drizzle",
    61: "Light rain", 63: "Rain", 65: "Heavy rain", 66: "Freezing rain", 67: "Freezing rain",
    71: "Light snow", 73: "Snow", 75: "Heavy snow", 77: "Snow grains", 80: "Rain showers", 81: "Rain showers",
    82: "Violent rain showers", 85: "Snow showers", 86: "Heavy snow showers", 95: "Thunderstorm",
    96: "Thunderstorm with hail", 99: "Thunderstorm with hail",
}
WET_CODES = {51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 71, 73, 75, 77, 80, 81, 82, 85, 86, 95, 96, 99}


def is_bad_outdoor_day(day: DailyWeather) -> bool:
    """Conservative rule used by the companion: heavy/likely rain, storms or snow make outdoor plans risky."""
    if day.weather_code in {65, 67, 75, 82, 86, 95, 96, 99}:
        return True
    prob = day.precipitation_probability or 0
    mm = day.precipitation_mm or 0
    return (prob >= 60 and mm >= 2) or mm >= 8


def _get(values: dict[str, list[Any]], key: str, i: int) -> Any:
    seq = values.get(key) or []
    return seq[i] if i < len(seq) else None


async def forecast(lat: float, lon: float, *, days: int = 16, hourly: bool = True) -> WeatherForecast:
    params: dict[str, Any] = {
        "latitude": round(lat, 4),
        "longitude": round(lon, 4),
        "timezone": "auto",
        "forecast_days": max(1, min(days, 16)),
        "daily": ",".join(
            [
                "weather_code", "temperature_2m_max", "temperature_2m_min", "precipitation_probability_max",
                "precipitation_sum", "wind_speed_10m_max", "uv_index_max", "sunrise", "sunset",
            ]
        ),
        "current": "temperature_2m,apparent_temperature,weather_code,precipitation,wind_speed_10m,is_day",
    }
    base = get_settings().open_meteo_base_url
    if (key := get_settings().open_meteo_api_key) is not None:
        base = "https://customer-api.open-meteo.com/v1"
        params["apikey"] = key.get_secret_value()
    if hourly:
        params["hourly"] = "temperature_2m,precipitation_probability,precipitation,weather_code"
    data = await http.get_json(PROVIDER, f"{base}/forecast", params=params, ttl=900)
    if "daily" not in data:
        raise ProviderError(PROVIDER, ProviderErrorKind.invalid_response, data.get("reason", "No daily data"))
    d = data["daily"]
    daily = [
        DailyWeather(
            date=date.fromisoformat(day),
            temp_max_c=_get(d, "temperature_2m_max", i),
            temp_min_c=_get(d, "temperature_2m_min", i),
            precipitation_probability=_get(d, "precipitation_probability_max", i),
            precipitation_mm=_get(d, "precipitation_sum", i),
            weather_code=_get(d, "weather_code", i),
            summary=WMO.get(_get(d, "weather_code", i) or -1),
            wind_max_kmh=_get(d, "wind_speed_10m_max", i),
            uv_index_max=_get(d, "uv_index_max", i),
            sunrise=_get(d, "sunrise", i),
            sunset=_get(d, "sunset", i),
        )
        for i, day in enumerate(d.get("time", []))
    ]
    hours: list[HourlyWeather] = []
    if hourly and "hourly" in data:
        h = data["hourly"]
        hours = [
            HourlyWeather(
                time=t,
                temp_c=_get(h, "temperature_2m", i),
                precipitation_probability=_get(h, "precipitation_probability", i),
                precipitation_mm=_get(h, "precipitation", i),
                weather_code=_get(h, "weather_code", i),
            )
            for i, t in enumerate(h.get("time", []))
        ]
    current = data.get("current")
    if current and current.get("weather_code") is not None:
        current = {**current, "summary": WMO.get(current["weather_code"])}
    return WeatherForecast(
        lat=lat, lon=lon, timezone=data.get("timezone"), source=PROVIDER, daily=daily, hourly=hours, current=current,
        attribution=ATTRIBUTION,
    )


async def climate_outlook(lat: float, lon: float, start: date, end: date, years: int = 3) -> list[DailyWeather]:
    """Typical weather for future dates from the same calendar days in previous years (ERA5 archive).

    This is an *estimate* derived from history, not a forecast; callers must label it as such.
    """
    end = min(end, start + timedelta(days=30))
    samples: dict[str, list[dict[str, Any]]] = {}
    for back in range(1, years + 1):
        try:
            s = start.replace(year=start.year - back)
            e = end.replace(year=end.year - back)
        except ValueError:  # 29 Feb
            s = (start - timedelta(days=1)).replace(year=start.year - back)
            e = (end - timedelta(days=1)).replace(year=end.year - back)
        data = await http.get_json(
            PROVIDER,
            "https://archive-api.open-meteo.com/v1/archive",
            params={
                "latitude": round(lat, 3), "longitude": round(lon, 3), "start_date": s.isoformat(), "end_date": e.isoformat(),
                "daily": "temperature_2m_max,temperature_2m_min,precipitation_sum", "timezone": "auto",
            },
            ttl=7 * 86400,
        )
        d = data.get("daily", {})
        for i, _ in enumerate(d.get("time", [])):
            key = (start + timedelta(days=i)).isoformat()
            samples.setdefault(key, []).append(
                {
                    "tmax": _get(d, "temperature_2m_max", i),
                    "tmin": _get(d, "temperature_2m_min", i),
                    "rain": _get(d, "precipitation_sum", i),
                }
            )
    out = []
    for key in sorted(samples):
        vals = samples[key]
        tmax = [v["tmax"] for v in vals if v["tmax"] is not None]
        tmin = [v["tmin"] for v in vals if v["tmin"] is not None]
        rain = [v["rain"] for v in vals if v["rain"] is not None]
        wet = sum(1 for r in rain if r >= 1.0)
        out.append(
            DailyWeather(
                date=date.fromisoformat(key),
                temp_max_c=round(mean(tmax), 1) if tmax else None,
                temp_min_c=round(mean(tmin), 1) if tmin else None,
                precipitation_mm=round(mean(rain), 1) if rain else None,
                precipitation_probability=round(100 * wet / len(rain)) if rain else None,
                summary=f"Typical for these dates (average of {len(vals)} past years)",
            )
        )
    return out
