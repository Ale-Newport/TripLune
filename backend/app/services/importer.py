"""Extract reservations from confirmation emails, PDFs, screenshots (OCR text from the phone) and pasted text.

Strategy, most reliable first:
1. schema.org JSON-LD / microdata reservations (FlightReservation, LodgingReservation, TrainReservation,
   EventReservation, FoodEstablishmentReservation, RentalCarReservation…) that airlines and hotels embed for mail apps.
2. Rule-based extraction of codes, flight numbers, airports, dates/times, prices, hotel check-in/out.
3. (Optional, in the API layer) an LLM pass with a strict schema whose values are accepted only if they appear in the
   source text.

Every field carries a confidence so the app asks the user to confirm only the uncertain ones.
"""

from __future__ import annotations

import hashlib
import html
import io
import json
import re
from datetime import date, datetime, time
from email import message_from_bytes, policy
from typing import Any

from app.providers import airports

MONTHS = {
    "jan": 1, "january": 1, "ene": 1, "enero": 1, "feb": 2, "february": 2, "febrero": 2, "mar": 3, "march": 3,
    "marzo": 3, "apr": 4, "april": 4, "abr": 4, "abril": 4, "may": 5, "mayo": 5, "jun": 6, "june": 6, "junio": 6,
    "jul": 7, "july": 7, "julio": 7, "aug": 8, "august": 8, "ago": 8, "agosto": 8, "sep": 9, "sept": 9,
    "september": 9, "septiembre": 9, "oct": 10, "october": 10, "octubre": 10, "nov": 11, "november": 11,
    "noviembre": 11, "dec": 12, "december": 12, "dic": 12, "diciembre": 12,
}
CODE_RE = re.compile(
    r"(?:booking|confirmation|reservation|record locator|pnr|localizador|reserva|c[oó]digo de reserva|n[uú]mero de reserva|"
    r"booking reference|referencia)\s*(?:reference|code|number|no\.?|n[ºo°]|#|:)?\s*[:#]?\s*([A-Z0-9]{5,12})\b",
    re.I,
)
FLIGHT_RE = re.compile(r"\b([A-Z]{2}|[A-Z]\d|\d[A-Z])\s?(\d{2,4})\b")
IATA_PAIR_RE = re.compile(r"\b([A-Z]{3})\s*(?:-|–|→|>|to|a)\s*([A-Z]{3})\b")
TIME_RE = re.compile(r"\b([01]?\d|2[0-3])[:h.]([0-5]\d)\s*(am|pm)?\b", re.I)
ISO_DATE_RE = re.compile(r"\b(20\d{2})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2}))?")
DMY_RE = re.compile(r"\b(\d{1,2})[/.](\d{1,2})[/.](20\d{2}|\d{2})\b")
TEXT_DATE_RE = re.compile(r"\b(\d{1,2})(?:st|nd|rd|th)?\s+(?:de\s+)?([A-Za-zé]{3,10})\.?,?\s+(?:de\s+)?(20\d{2})\b", re.I)
TEXT_DATE_US_RE = re.compile(r"\b([A-Za-z]{3,10})\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(20\d{2})\b")
PRICE_RE = re.compile(
    r"(?:total|importe total|precio total|amount paid|total paid|grand total|total price)[^\d€£$]{0,30}([€£$])?\s?(\d[\d.,]*)\s?(EUR|GBP|USD|€|£|\$)?",
    re.I,
)
CHECKIN_RE = re.compile(r"(?:check[- ]?in|llegada|entrada)\s*[:\-]?\s*(.{0,40})", re.I)
CHECKOUT_RE = re.compile(r"(?:check[- ]?out|salida)\s*[:\-]?\s*(.{0,40})", re.I)
LDJSON_RE = re.compile(r'<script[^>]+type=["\']application/ld\+json["\'][^>]*>(.*?)</script>', re.S | re.I)
TAGS = re.compile(r"<[^>]+>")

RESERVATION_TYPES = {
    "FlightReservation": "flight", "LodgingReservation": "stay", "TrainReservation": "train", "BusReservation": "bus",
    "EventReservation": "activity", "FoodEstablishmentReservation": "restaurant", "RentalCarReservation": "car_rental",
    "TaxiReservation": "transfer", "BoatReservation": "ferry", "TouristTripReservation": "tour",
}


def html_to_text(raw: str) -> str:
    raw = re.sub(r"<(script|style)[^>]*>.*?</\1>", " ", raw, flags=re.S | re.I)
    raw = re.sub(r"<(br|p|div|tr|li|h\d)[^>]*>", "\n", raw, flags=re.I)
    text = html.unescape(TAGS.sub(" ", raw))
    return "\n".join(re.sub(r"[ \t]+", " ", line).strip() for line in text.splitlines() if line.strip())


def read_source(data: bytes, content_type: str, filename: str = "") -> tuple[str, str | None]:
    """Return (plain text, raw html if any) from an uploaded file."""
    name = filename.lower()
    if content_type == "application/pdf" or name.endswith(".pdf"):
        from pypdf import PdfReader

        reader = PdfReader(io.BytesIO(data))
        return "\n".join((page.extract_text() or "") for page in reader.pages[:20]), None
    if content_type in {"message/rfc822"} or name.endswith(".eml"):
        msg = message_from_bytes(data, policy=policy.default)
        html_part = msg.get_body(preferencelist=("html",))
        text_part = msg.get_body(preferencelist=("plain",))
        raw_html = html_part.get_content() if html_part else None
        text = text_part.get_content() if text_part else (html_to_text(raw_html) if raw_html else "")
        subject = msg.get("subject", "")
        return f"{subject}\n{text}", raw_html
    decoded = data.decode("utf-8", errors="replace")
    if "<html" in decoded.lower() or "<script" in decoded.lower():
        return html_to_text(decoded), decoded
    return decoded, None


def _iso(value: Any) -> str | None:
    if not value:
        return None
    if isinstance(value, dict):
        value = value.get("@value") or value.get("value")
    try:
        return datetime.fromisoformat(str(value).replace("Z", "+00:00")).isoformat()
    except ValueError:
        try:
            return date.fromisoformat(str(value)[:10]).isoformat()
        except ValueError:
            return None


def _name(value: Any) -> str | None:
    if isinstance(value, dict):
        return value.get("name") or value.get("iataCode")
    if isinstance(value, list) and value:
        return _name(value[0])
    return str(value) if value else None


def _field(value: Any, confidence: float, source: str) -> dict[str, Any]:
    return {"value": value, "confidence": confidence, "source": source}


def from_jsonld(raw_html: str) -> list[dict[str, Any]]:
    items: list[dict[str, Any]] = []
    for block in LDJSON_RE.findall(raw_html or ""):
        try:
            data = json.loads(html.unescape(block.strip()))
        except json.JSONDecodeError:
            continue
        nodes = data if isinstance(data, list) else data.get("@graph", [data]) if isinstance(data, dict) else []
        for node in nodes:
            if not isinstance(node, dict):
                continue
            rtype = node.get("@type")
            rtype = rtype[0] if isinstance(rtype, list) else rtype
            kind = RESERVATION_TYPES.get(rtype or "")
            if not kind:
                continue
            res_for = node.get("reservationFor") or {}
            under = node.get("underName")
            price = node.get("totalPrice") or (node.get("priceSpecification") or {}).get("price")
            currency = node.get("priceCurrency") or (node.get("priceSpecification") or {}).get("priceCurrency")
            item: dict[str, Any] = {
                "category": kind,
                "confidence_source": "schema.org",
                "fields": {
                    "confirmation_code": _field(node.get("reservationNumber"), 0.98, "schema.org"),
                    "status": _field(str(node.get("reservationStatus", "")).rsplit("/", 1)[-1] or "Confirmed", 0.9, "schema.org"),
                    "traveler_names": _field([_name(u) for u in (under if isinstance(under, list) else [under]) if u], 0.95, "schema.org"),
                    "price_amount": _field(float(str(price).replace(",", "")) if price else None, 0.95 if price else 0, "schema.org"),
                    "price_currency": _field(currency, 0.95 if currency else 0, "schema.org"),
                    "provider": _field(_name(node.get("provider") or node.get("broker") or res_for.get("provider") or res_for.get("airline")), 0.9, "schema.org"),
                    "manage_url": _field(node.get("modifyReservationUrl") or node.get("url"), 0.9, "schema.org"),
                },
            }
            f = item["fields"]
            if kind == "flight":
                airline = res_for.get("airline") or {}
                dep = res_for.get("departureAirport") or {}
                arr = res_for.get("arrivalAirport") or {}
                f["flight_number"] = _field(f"{airline.get('iataCode', '')}{res_for.get('flightNumber', '')}".strip() or None, 0.97, "schema.org")
                f["origin"] = _field(dep.get("iataCode") or _name(dep), 0.97, "schema.org")
                f["destination"] = _field(arr.get("iataCode") or _name(arr), 0.97, "schema.org")
                f["start_at"] = _field(_iso(res_for.get("departureTime")), 0.97, "schema.org")
                f["end_at"] = _field(_iso(res_for.get("arrivalTime")), 0.95, "schema.org")
                f["title"] = _field(f"Flight {f['flight_number']['value'] or ''} {f['origin']['value'] or ''} → {f['destination']['value'] or ''}".strip(), 0.95, "schema.org")
            elif kind == "stay":
                addr = res_for.get("address") or {}
                address = addr if isinstance(addr, str) else ", ".join(
                    x for x in [addr.get("streetAddress"), addr.get("postalCode"), addr.get("addressLocality"), addr.get("addressCountry") if isinstance(addr.get("addressCountry"), str) else _name(addr.get("addressCountry"))] if x)
                f["title"] = _field(res_for.get("name"), 0.97, "schema.org")
                f["address"] = _field(address or None, 0.9, "schema.org")
                f["start_at"] = _field(_iso(node.get("checkinTime") or node.get("checkinDate")), 0.95, "schema.org")
                f["end_at"] = _field(_iso(node.get("checkoutTime") or node.get("checkoutDate")), 0.95, "schema.org")
            else:
                f["title"] = _field(res_for.get("name") or rtype, 0.9, "schema.org")
                loc = res_for.get("location") or res_for.get("departureStation") or res_for.get("departureBusStop") or {}
                f["address"] = _field(_name(loc), 0.8, "schema.org")
                f["start_at"] = _field(_iso(res_for.get("startDate") or res_for.get("departureTime") or node.get("startTime") or node.get("pickupTime")), 0.95, "schema.org")
                f["end_at"] = _field(_iso(res_for.get("endDate") or res_for.get("arrivalTime") or node.get("dropoffTime")), 0.85, "schema.org")
            items.append(item)
    return items


def _parse_date(text: str, *, today: date | None = None) -> date | None:
    today = today or date.today()
    if m := ISO_DATE_RE.search(text):
        return date(int(m.group(1)), int(m.group(2)), int(m.group(3)))
    if m := TEXT_DATE_RE.search(text):
        month = MONTHS.get(m.group(2).lower().rstrip("."))
        if month:
            return date(int(m.group(3)), month, int(m.group(1)))
    if m := TEXT_DATE_US_RE.search(text):
        month = MONTHS.get(m.group(1).lower())
        if month:
            return date(int(m.group(3)), month, int(m.group(2)))
    if m := DMY_RE.search(text):
        year = int(m.group(3))
        year = year + 2000 if year < 100 else year
        try:
            return date(year, int(m.group(2)), int(m.group(1)))  # European day/month order
        except ValueError:
            return None
    return None


def _parse_time(text: str) -> time | None:
    m = TIME_RE.search(text)
    if not m:
        return None
    hour, minute = int(m.group(1)), int(m.group(2))
    if m.group(3):
        ampm = m.group(3).lower()
        if ampm == "pm" and hour < 12:
            hour += 12
        if ampm == "am" and hour == 12:
            hour = 0
    return time(hour, minute)


def from_text(text: str) -> list[dict[str, Any]]:
    """Heuristic extraction. Confidence is lower and fields not found are left empty for the user to fill in."""
    items: list[dict[str, Any]] = []
    code_m = CODE_RE.search(text)
    code = code_m.group(1).upper() if code_m else None
    price_m = PRICE_RE.search(text)
    price = None
    currency = None
    if price_m:
        raw = price_m.group(2)
        raw = raw.replace(".", "").replace(",", ".") if re.search(r",\d{2}$", raw) else raw.replace(",", "")
        try:
            price = float(raw)
        except ValueError:
            price = None
        sym = price_m.group(1) or price_m.group(3)
        currency = {"€": "EUR", "£": "GBP", "$": "USD"}.get(sym or "", (sym or "").upper() or None)
    common = {
        "confirmation_code": _field(code, 0.75 if code else 0, "text"),
        "price_amount": _field(price, 0.6 if price else 0, "text"),
        "price_currency": _field(currency, 0.6 if currency else 0, "text"),
    }
    lowered = text.lower()
    pairs = [(a, b) for a, b in IATA_PAIR_RE.findall(text) if airports.get(a) and airports.get(b)]
    flights = [f"{c}{n}" for c, n in FLIGHT_RE.findall(text) if not c.isdigit()]
    if pairs and (flights or "flight" in lowered or "vuelo" in lowered or "boarding" in lowered):
        for i, (a, b) in enumerate(pairs[:4]):
            seg_text = text[text.find(a):][:400]
            day = _parse_date(seg_text) or _parse_date(text)
            t = _parse_time(seg_text)
            start = datetime.combine(day, t).isoformat() if day and t else (day.isoformat() if day else None)
            items.append({
                "category": "flight", "confidence_source": "rules",
                "fields": {
                    **common,
                    "flight_number": _field(flights[i] if i < len(flights) else None, 0.7 if i < len(flights) else 0, "text"),
                    "origin": _field(a, 0.85, "text"), "destination": _field(b, 0.85, "text"),
                    "start_at": _field(start, 0.6 if day and t else 0.35 if day else 0, "text"),
                    "end_at": _field(None, 0, "text"),
                    "title": _field(f"Flight {flights[i] if i < len(flights) else ''} {a} → {b}".replace("  ", " "), 0.8, "text"),
                },
            })
    if any(w in lowered for w in ["check-in", "check in", "hotel", "alojamiento", "llegada", "apartment", "apartamento", "hostel"]):
        cin = CHECKIN_RE.search(text)
        cout = CHECKOUT_RE.search(text)
        d_in = _parse_date(cin.group(1)) if cin else None
        d_out = _parse_date(cout.group(1)) if cout else None
        if d_in or d_out:
            hotel = re.search(r"(?:hotel|hostel|apartamentos?|apartments?)\s+([A-Z][\w'&\- ]{2,40})", text)
            items.append({
                "category": "stay", "confidence_source": "rules",
                "fields": {
                    **common,
                    "title": _field(hotel.group(0).strip() if hotel else None, 0.5 if hotel else 0, "text"),
                    "start_at": _field(d_in.isoformat() if d_in else None, 0.7 if d_in else 0, "text"),
                    "end_at": _field(d_out.isoformat() if d_out else None, 0.7 if d_out else 0, "text"),
                    "address": _field(None, 0, "text"),
                },
            })
    if not items and any(w in lowered for w in ["ticket", "entrada", "tour", "excursion", "excursión", "activity", "actividad"]):
        day = _parse_date(text)
        t = _parse_time(text)
        items.append({
            "category": "activity", "confidence_source": "rules",
            "fields": {**common,
                       "title": _field(text.strip().splitlines()[0][:120] if text.strip() else None, 0.3, "text"),
                       "start_at": _field(datetime.combine(day, t).isoformat() if day and t else (day.isoformat() if day else None),
                                          0.55 if day else 0, "text"),
                       "end_at": _field(None, 0, "text")},
        })
    return items


CORE_FIELDS = {
    "flight": ["flight_number", "origin", "destination", "start_at", "end_at", "confirmation_code"],
    "stay": ["title", "start_at", "end_at", "confirmation_code"],
}


def dedupe_key(item: dict[str, Any]) -> str:
    f = {k: (v or {}).get("value") for k, v in item["fields"].items()}
    if item["category"] == "flight" and f.get("flight_number") and f.get("start_at"):
        basis = f"flight|{f['flight_number']}|{str(f['start_at'])[:10]}"
    elif f.get("confirmation_code"):
        basis = f"{item['category']}|{f['confirmation_code']}"
    else:
        basis = f"{item['category']}|{(f.get('title') or '').lower()}|{str(f.get('start_at'))[:10]}"
    return hashlib.sha256(basis.encode()).hexdigest()[:32]


def extract(text: str, raw_html: str | None = None) -> list[dict[str, Any]]:
    items = from_jsonld(raw_html) if raw_html else []
    if not items and raw_html is None and "application/ld+json" in text:
        items = from_jsonld(text)
    if not items:
        items = from_text(text)
    seen: set[str] = set()
    out = []
    for item in items:
        key = dedupe_key(item)
        if key in seen:
            continue
        seen.add(key)
        item["dedupe_key"] = key
        core = CORE_FIELDS.get(item["category"], ["title", "start_at"])
        item["needs_review"] = [
            k for k, v in item["fields"].items()
            if (k in core and (v["value"] is None or v["confidence"] < 0.7))
            or (k not in core and v["value"] is not None and v["confidence"] < 0.7)
        ]
        out.append(item)
    return out


def grounded(value: Any, source_text: str) -> bool:
    """Accept an LLM-extracted value only if it literally appears in the source (case/space-insensitive)."""
    if value is None:
        return True
    needle = re.sub(r"\s+", "", str(value)).lower()
    hay = re.sub(r"\s+", "", source_text).lower()
    return bool(needle) and needle in hay
