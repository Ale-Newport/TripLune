"""Official foreign travel advice from GOV.UK (UK FCDO) via the public Content API.

The advice is written for British nationals; the API response says so and the app shows it, linking to the official
page and its last-updated date. Anything else is "general guidance" and labelled as such.
"""

from __future__ import annotations

import html
import re
from typing import Any

from pydantic import BaseModel

from app.config import get_settings
from app.providers.base import ProviderError, ProviderErrorKind
from app.providers.http import http

PROVIDER = "govuk_fcdo"
TAGS = re.compile(r"<[^>]+>")
BLOCK_TAGS = re.compile(r"</?(p|li|h[1-6]|br|tr|div|ul|ol)[^>]*>", re.I)


class AdvicePart(BaseModel):
    slug: str
    title: str
    text: str
    url: str


class TravelAdvice(BaseModel):
    country: str
    country_slug: str
    source: str = "GOV.UK Foreign travel advice (FCDO)"
    audience: str = "British nationals"
    url: str
    updated_at: str | None = None
    change_description: str | None = None
    alert_status: list[str] = []
    parts: list[AdvicePart] = []
    licence: str = "Contains public sector information licensed under the Open Government Licence v3.0"


def html_to_text(body: str) -> str:
    text = BLOCK_TAGS.sub("\n", body or "")
    text = html.unescape(TAGS.sub("", text))
    lines = [re.sub(r"\s+", " ", line).strip() for line in text.splitlines()]
    return "\n".join(line for line in lines if line)


async def countries() -> list[dict[str, str]]:
    base = get_settings().govuk_base_url
    data = await http.get_json(PROVIDER, f"{base}/api/content/foreign-travel-advice", ttl=24 * 3600)
    children = (data.get("links") or {}).get("children") or []
    out = []
    for child in children:
        path = child.get("base_path", "")
        details = child.get("details") or {}
        country = details.get("country") or {}
        out.append(
            {
                "name": country.get("name") or child.get("title", ""),
                "slug": country.get("slug") or path.rsplit("/", 1)[-1],
                "path": path,
            }
        )
    return out


# Names that differ between common usage / ISO short names and GOV.UK slugs.
ALIASES: dict[str, str | None] = {
    "usa": "usa", "us": "usa", "united states": "usa", "united states of america": "usa",
    "uk": None, "gb": None, "united kingdom": None,
    "czechia": "czech-republic", "czech republic": "czech-republic",
    "türkiye": "turkey", "turkiye": "turkey", "turkey": "turkey",
    "south korea": "south-korea", "korea": "south-korea", "republic of korea": "south-korea",
    "north korea": "north-korea", "ivory coast": "cote-d-ivoire", "côte d'ivoire": "cote-d-ivoire",
    "the netherlands": "netherlands", "holland": "netherlands", "russian federation": "russia",
    "myanmar (burma)": "myanmar", "burma": "myanmar", "vatican city": "italy", "eswatini": "eswatini",
    "democratic republic of the congo": "democratic-republic-of-the-congo", "dr congo": "democratic-republic-of-the-congo",
    "republic of the congo": "congo", "east timor": "timor-leste", "cape verde": "cape-verde", "cabo verde": "cape-verde",
    "uae": "united-arab-emirates", "laos": "laos", "viet nam": "vietnam", "macedonia": "north-macedonia",
}


def _slugify(name: str) -> str:
    import unicodedata

    folded = "".join(c for c in unicodedata.normalize("NFKD", name.lower()) if not unicodedata.combining(c))
    return re.sub(r"[^a-z0-9]+", "-", folded).strip("-")


async def slug_for(country_name_or_code: str) -> str | None:
    needle = country_name_or_code.strip().lower()
    if needle in ALIASES:
        return ALIASES[needle]
    index = await countries()
    slugs = {c["slug"] for c in index}
    if _slugify(needle) in slugs:
        return _slugify(needle)
    for c in index:
        if c["name"].lower() == needle:
            return c["slug"]
    # Partial matches only for full words of reasonable length, never for 2–3 letter codes ("pt" ≠ "Egypt").
    if len(needle) >= 4:
        for c in index:
            if re.search(rf"\b{re.escape(needle)}\b", c["name"].lower()):
                return c["slug"]
    return None


async def travel_advice(country: str) -> TravelAdvice:
    slug = await slug_for(country)
    if not slug:
        raise ProviderError(PROVIDER, ProviderErrorKind.unsupported, f"No GOV.UK travel advice page for {country}")
    base = get_settings().govuk_base_url
    data: dict[str, Any] = await http.get_json(PROVIDER, f"{base}/api/content/foreign-travel-advice/{slug}", ttl=6 * 3600)
    details = data.get("details") or {}
    parts = [
        AdvicePart(
            slug=p.get("slug", ""),
            title=p.get("title", ""),
            text=html_to_text(p.get("body", "")),
            url=f"{base}/foreign-travel-advice/{slug}/{p.get('slug', '')}",
        )
        for p in details.get("parts", [])
    ]
    return TravelAdvice(
        country=(details.get("country") or {}).get("name") or data.get("title", country),
        country_slug=slug,
        url=f"{base}/foreign-travel-advice/{slug}",
        updated_at=data.get("public_updated_at") or data.get("updated_at"),
        change_description=details.get("change_description"),
        alert_status=details.get("alert_status") or [],
        parts=parts,
    )
