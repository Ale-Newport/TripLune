"""Currency conversion with European Central Bank reference rates via Frankfurter (no key)."""

from __future__ import annotations

from datetime import date
from decimal import ROUND_HALF_UP, Decimal
from typing import Any

from app.config import get_settings
from app.providers.base import ProviderError, ProviderErrorKind
from app.providers.http import http

PROVIDER = "frankfurter"


async def rates(base: str = "EUR") -> dict[str, Any]:
    base = base.upper()
    data = await http.get_json(PROVIDER, f"{get_settings().frankfurter_base_url}/latest", params={"base": base}, ttl=3600)
    if "rates" not in data:
        raise ProviderError(PROVIDER, ProviderErrorKind.invalid_response, "No rates in response")
    table = {k.upper(): Decimal(str(v)) for k, v in data["rates"].items()}
    table[base] = Decimal(1)
    return {"base": base, "date": data.get("date"), "rates": table, "source": "European Central Bank via Frankfurter"}


async def convert(amount: Decimal, from_ccy: str, to_ccy: str) -> tuple[Decimal, Decimal, str | None]:
    """Return (converted amount, rate, ECB reference date)."""
    from_ccy, to_ccy = from_ccy.upper(), to_ccy.upper()
    if from_ccy == to_ccy:
        return amount, Decimal(1), date.today().isoformat()
    table = await rates(from_ccy)
    rate = table["rates"].get(to_ccy)
    if rate is None:
        raise ProviderError(PROVIDER, ProviderErrorKind.unsupported, f"No ECB rate for {from_ccy}->{to_ccy}")
    return (amount * rate).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP), rate, table["date"]
