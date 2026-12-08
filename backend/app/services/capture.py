"""Turn prices the user is looking at into structured, time-stamped offers ("Check live prices").

The iOS app opens a provider's own search page (Booking.com, Google Flights, Skyscanner, GetYourGuide…) in an in-app
browser at the user's request. When the user taps "Read prices" (or the page finishes loading), a small script on the
device collects the visible result cards — their text, accessibility label, link, image and any struck-through prices —
and sends them here. Nothing is fetched by the server, nothing is automated beyond reading what is already on the
user's screen, and anti-bot measures are never touched: if the site shows a challenge, the user deals with it like in
any browser.

Everything received is untrusted data: it is parsed with deterministic patterns (never executed or followed as
instructions), lengths are capped, and only the parsed fields plus a short excerpt are stored. Parsed offers carry
``verification="observed"``: "seen on <site> at <time>", valid for a short window, and re-checked on the site before
paying.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import date, datetime
from decimal import Decimal, InvalidOperation
from typing import Any
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

from app.providers import airports
from app.providers.base import ImageRef, OfferData

# --- sites ------------------------------------------------------------------------------------------------------------

SITES: list[tuple[str, str, str, str | None]] = [
    # (host suffix, path prefix, provider key, label)
    ("google.com", "/travel/flights", "google_flights", "Google Flights"),
    ("google.com", "/travel/hotels", "google_hotels", "Google Hotels"),
    ("google.com", "/travel/search", "google_hotels", "Google Hotels"),
    ("skyscanner.net", "", "skyscanner", "Skyscanner"),
    ("skyscanner.com", "", "skyscanner", "Skyscanner"),
    ("skyscanner.es", "", "skyscanner", "Skyscanner"),
    ("kayak.com", "", "kayak", "KAYAK"),
    ("kayak.es", "", "kayak", "KAYAK"),
    ("kayak.co.uk", "", "kayak", "KAYAK"),
    ("booking.com", "", "booking_com", "Booking.com"),
    ("airbnb.com", "", "airbnb", "Airbnb"),
    ("airbnb.es", "", "airbnb", "Airbnb"),
    ("airbnb.co.uk", "", "airbnb", "Airbnb"),
    ("agoda.com", "", "agoda", "Agoda"),
    ("expedia.com", "", "expedia", "Expedia"),
    ("expedia.es", "", "expedia", "Expedia"),
    ("expedia.co.uk", "", "expedia", "Expedia"),
    ("hotels.com", "", "hotels_com", "Hotels.com"),
    ("trip.com", "", "trip_com", "Trip.com"),
    ("getyourguide.com", "", "getyourguide", "GetYourGuide"),
    ("getyourguide.es", "", "getyourguide", "GetYourGuide"),
    ("viator.com", "", "viator_web", "Viator"),
    ("thetrainline.com", "", "trainline", "Trainline"),
    ("omio.com", "", "omio", "Omio"),
    ("omio.es", "", "omio", "Omio"),
]

SENSITIVE_PARAM = re.compile(r"(sid|session|token|auth|key|sig|signature|label|aid|uid|user|email|hash|nonce)", re.I)


def site_for(url: str) -> tuple[str, str]:
    parts = urlsplit(url)
    host = (parts.hostname or "").lower()
    for suffix, prefix, key, label in SITES:
        if (host == suffix or host.endswith("." + suffix)) and parts.path.startswith(prefix):
            return key, label or suffix
    bare = host.removeprefix("www.")
    return re.sub(r"[^a-z0-9]+", "_", bare).strip("_") or "web", bare or "web"


def clean_url(url: str | None, base: str | None = None) -> str | None:
    """Keep only https links, without parameters that could carry a session, account or tracking identifier."""
    if not url:
        return None
    if url.startswith("/") and base:
        b = urlsplit(base)
        url = f"{b.scheme}://{b.netloc}{url}"
    parts = urlsplit(url)
    if parts.scheme != "https" or not parts.netloc:
        return None
    query = urlencode([(k, v) for k, v in parse_qsl(parts.query, keep_blank_values=False) if not SENSITIVE_PARAM.search(k)])
    return urlunsplit(("https", parts.netloc, parts.path, query, ""))[:600]


# --- money ------------------------------------------------------------------------------------------------------------

CODES = "EUR|GBP|USD|JPY|CHF|CAD|AUD|SEK|NOK|DKK|PLN|MXN|BRL|CZK|HUF|TRY|INR|THB|SGD|HKD|NZD"
NUM = r"\d{1,3}(?:[.,   ]\d{3})+(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?"
PRICE_RE = re.compile(
    rf"(?P<pre>US\$|C\$|A\$|NZ\$|HK\$|S\$|R\$|€|£|\$|¥|₹|฿|\b(?:{CODES})\b)\s?(?P<num>{NUM})"
    rf"|(?P<num2>{NUM})\s?(?P<post>€|£|\$|¥|\b(?:{CODES})\b|\b(?:euros?|pounds?|dollars?|libras?|dólares?)\b)",
    re.I,
)
SYMBOL = {"€": "EUR", "£": "GBP", "us$": "USD", "c$": "CAD", "a$": "AUD", "nz$": "NZD", "hk$": "HKD", "s$": "SGD",
          "r$": "BRL", "¥": "JPY", "₹": "INR", "฿": "THB", "euro": "EUR", "euros": "EUR", "pound": "GBP",
          "pounds": "GBP", "libras": "GBP", "dollar": "USD", "dollars": "USD", "dólares": "USD", "dolares": "USD"}

TOTAL_AFTER = re.compile(r"^\s*(?:round trip |ida y vuelta )?(?:in |en )?total\b|^\s*(?:for|por|para)\s+\d+\s+(?:nights?|noches?)", re.I)
TOTAL_BEFORE = re.compile(r"(total|total price|precio total|in total|en total)\s*:?\s*$", re.I)
NIGHT_AFTER = re.compile(r"^\s*(?:/|per|a|por|each|la|x)?\s*(?:night|noche)\b", re.I)
NIGHT_BEFORE = re.compile(r"(per night|por noche|nightly|precio por noche)\s*:?\s*$", re.I)
PERSON_AFTER = re.compile(r"^\s*(?:/|per|por|each|cada)?\s*(?:person|persona|adult|adulto|pp|traveller|traveler|viajero)\b", re.I)
PERSON_BEFORE = re.compile(r"(per person|por persona|per adult|por adulto)\s*:?\s*$", re.I)
TAX_INCLUDED = re.compile(r"(includes? taxes|incl\.? taxes|taxes (and|&) (fees|charges) included|impuestos incluidos|"
                          r"incluye impuestos|tasas incluidas)", re.I)
TAX_EXTRA = re.compile(r"\+\s*(?P<amount>[^\n]{0,20}?)\s*(taxes|impuestos|tasas)", re.I)


def to_decimal(num: str) -> Decimal | None:
    s = re.sub(r"[   ]", "", num)
    if "," in s and "." in s:
        s = s.replace(".", "").replace(",", ".") if s.rfind(",") > s.rfind(".") else s.replace(",", "")
    elif "," in s:
        tail = s.rsplit(",", 1)[1]
        s = s.replace(",", ".") if len(tail) in (1, 2) and s.count(",") == 1 else s.replace(",", "")
    elif "." in s:
        tail = s.rsplit(".", 1)[1]
        if len(tail) == 3:
            s = s.replace(".", "")
    try:
        value = Decimal(s)
    except InvalidOperation:
        return None
    return value if Decimal("0") < value < Decimal("1000000") else None


@dataclass
class Price:
    amount: Decimal
    currency: str | None
    start: int
    end: int
    basis: str  # total | per_night | per_person | as_shown
    raw: str


def find_prices(text: str, default_currency: str | None, struck: list[str] | None = None) -> list[Price]:
    struck_values = set()
    for s in struck or []:
        for m in PRICE_RE.finditer(s):
            value = to_decimal(m.group("num") or m.group("num2") or "")
            if value is not None:
                struck_values.add(value)
    prices = []
    for m in PRICE_RE.finditer(text):
        value = to_decimal(m.group("num") or m.group("num2") or "")
        if value is None:
            continue
        symbol = (m.group("pre") or m.group("post") or "").lower()
        currency = SYMBOL.get(symbol) or (symbol.upper() if symbol.upper() in CODES.split("|") else None)
        if symbol == "$":
            currency = default_currency if default_currency in {"USD", "CAD", "AUD", "MXN", "NZD"} else "USD"
        if value in struck_values:
            struck_values.discard(value)  # the crossed-out "was" price
            continue
        before, after = text[max(0, m.start() - 40):m.start()], text[m.end():m.end() + 40]
        if re.search(r"(save|ahorra|discount|descuento|off\b|was\b|antes|before)\s*$", before, re.I):
            continue
        if TAX_EXTRA.match(text[max(0, m.start() - 3):m.end() + 25]) or re.match(r"\s*(taxes|impuestos|tasas)", after, re.I):
            continue  # "+ €35 taxes and charges" is handled separately
        basis = ("per_night" if NIGHT_AFTER.match(after) or NIGHT_BEFORE.search(before) else
                 "per_person" if PERSON_AFTER.match(after) or PERSON_BEFORE.search(before) else
                 "total" if TOTAL_AFTER.match(after) or TOTAL_BEFORE.search(before) else "as_shown")
        prices.append(Price(value, currency or default_currency, m.start(), m.end(), basis, m.group(0)))
    return prices


def extra_taxes(text: str) -> Decimal | None:
    for m in TAX_EXTRA.finditer(text):
        inner = PRICE_RE.search(m.group("amount"))
        if inner:
            return to_decimal(inner.group("num") or inner.group("num2") or "")
    return None


# --- shared field parsers ---------------------------------------------------------------------------------------------

TIME_RE = re.compile(r"\b([01]?\d|2[0-3])[:h]([0-5]\d)\s?(a\.?m\.?|p\.?m\.?)?(?:\s?(\+\d))?", re.I)
DURATION_RE = re.compile(r"\b(\d{1,2})\s?(?:h|hr|hrs|hours?|horas?)\b\.?\s?"
                         r"(?:(\d{1,2})(?:\s?(?:m|min|mins|minutes?|minutos?)\b|(?=\s*$)))?", re.I | re.M)
MINUTES_ONLY_RE = re.compile(r"\b(\d{2,3})\s?(?:min|mins|minutes|minutos)\b", re.I)
STOPS_RE = re.compile(r"\b(nonstop|non-stop|direct|directo|sin escalas|vuelo directo)\b|\b(\d)\s?(?:stops?|escalas?|paradas?|changes?|transbordos?|cambios?)\b", re.I)
IATA_RE = re.compile(r"\b[A-Z]{3}\b")
RATING_10_RE = re.compile(r"(?:scored|puntuaci[oó]n|rated|valoraci[oó]n|review score)\s*:?\s*(10|\d[.,]\d)\b"
                          r"|\b(10|\d[.,]\d)\s*(?=\n?\s*(?:superb|fabulous|excellent|very good|good|wonderful|exceptional|"
                          r"fant[aá]stico|excelente|muy bien|bien|fabuloso|magn[ií]fico|excepcional|bueno)\b)", re.I)
RATING_5_RE = re.compile(r"\b([1-5][.,]\d{1,2})\s*(?:out of 5|/\s?5|de 5|★|stars? rating)|★\s*([1-5][.,]\d{1,2})"
                         r"|\b([1-5][.,]\d{1,2})\s*\(\s*[\d.,]+\s*\)", re.I)
REVIEWS_RE = re.compile(r"(\d[\d.,\u00a0\u202f ]*)\s*(?:reviews|opiniones|comentarios|valoraciones|ratings)"
                        r"|\b[1-5][.,]\d{1,2}\s*\(\s*(\d[\d.,]*)\s*\)", re.I)
DISTANCE_RE = re.compile(r"(\d+(?:[.,]\d+)?)\s*(km|m|mi|miles?)\s*(?:from|to|del|al|de la)\s*(?:the\s*)?(?:city\s*)?"
                         r"(?:centre|center|downtown|centro)", re.I)
REFUNDABLE_RE = re.compile(r"free cancell?ation|cancelaci[oó]n gratu?i?t?a?|fully refundable|totalmente reembolsable|"
                           r"reembolsable", re.I)
NON_REFUNDABLE_RE = re.compile(r"non-?refundable|no reembolsable", re.I)
BREAKFAST_RE = re.compile(r"breakfast included|desayuno incluido", re.I)
NIGHTS_RE = re.compile(r"\b(\d{1,2})\s*(?:nights?|noches?)\b", re.I)
NOISE_LINE = re.compile(
    r"^(sponsored|ad|anuncio|patrocinado|genius|getaway deal|see availability|show prices|view deal|ver disponibilidad|"
    r"ver oferta|select|seleccionar|book|reservar|best|cheapest|fastest|m[aá]s barato|el mejor|recommended|"
    r"recomendado|new to booking|nuevo|only \d+ left.*|solo quedan.*|limited.time.*|likely to sell out.*|"
    r"free cancell?ation|cancelaci[oó]n gratuita|breakfast included|desayuno incluido|no prepayment needed.*|"
    r"sin pago por adelantado.*|show on map|mostrar en el mapa|direct|nonstop|directo|economy|turista|guest favourite|"
    r"favorito entre hu[eé]spedes|superhost|price|precio|from|desde|total|per night|por noche|"
    r"[\d.,]+\s*(?:km|m|mi|reviews?|opiniones|comentarios|valoraciones|nights?|noches?|adults?|adultos?|stars?|"
    r"estrellas|changes?|cambios?|transbordos?|stops?|escalas?|%|x)\b.*)$",
    re.I,
)


def minutes_in(text: str) -> int | None:
    m = DURATION_RE.search(text)
    if m:
        return int(m.group(1)) * 60 + int(m.group(2) or 0)
    m = MINUTES_ONLY_RE.search(text)
    return int(m.group(1)) if m else None


def clock_times(text: str) -> list[tuple[str, int]]:
    out = []
    for m in TIME_RE.finditer(text):
        hour, minute, ampm, plus = int(m.group(1)), int(m.group(2)), (m.group(3) or "").lower(), m.group(4)
        if ampm.startswith("p") and hour < 12:
            hour += 12
        if ampm.startswith("a") and hour == 12:
            hour = 0
        out.append((f"{hour:02d}:{minute:02d}", int(plus[1:]) if plus else 0))
    return out


def stops_in(text: str) -> int | None:
    m = STOPS_RE.search(text)
    if not m:
        return None
    return 0 if m.group(1) else int(m.group(2))


def rating10(text: str) -> float | None:
    m = RATING_10_RE.search(text)
    if m:
        value = float((m.group(1) or m.group(2)).replace(",", "."))
        return value if 1 <= value <= 10 else None
    m = RATING_5_RE.search(text)
    if m:
        value = float((m.group(1) or m.group(2) or m.group(3)).replace(",", "."))
        return round(value * 2, 1) if 1 <= value <= 5 else None
    return None


def review_count(text: str) -> int | None:
    m = REVIEWS_RE.search(text)
    if not m:
        return None
    digits = re.sub(r"\D", "", m.group(1) or m.group(2) or "")
    return int(digits) if digits and len(digits) < 8 else None


def distance_km(text: str) -> float | None:
    m = DISTANCE_RE.search(text)
    if not m:
        return None
    value = float(m.group(1).replace(",", "."))
    unit = m.group(2).lower()
    return round(value / 1000, 2) if unit == "m" else round(value * 1.609, 2) if unit.startswith("mi") else value


def title_line(text: str, aria: str | None) -> str | None:
    for line in (text or "").splitlines():
        line = line.strip(" •·|-–—\t")
        if 3 <= len(line) <= 90 and re.search(r"[A-Za-zÀ-ÿ぀-ヿ一-鿿]{3}", line) and not NOISE_LINE.match(line):
            if not PRICE_RE.search(line) and not TIME_RE.search(line):
                return line
    if aria:
        first = re.split(r"[.,;]\s", aria, maxsplit=1)[0].strip()
        return first[:90] or None
    return None


# --- category parsers -------------------------------------------------------------------------------------------------


@dataclass
class Context:
    category: str
    provider: str
    label: str
    page_url: str
    currency: str | None
    checked_at: datetime
    adults: int | None = None
    nights: int | None = None
    origin: str | None = None
    destination: str | None = None
    depart: date | None = None
    return_date: date | None = None
    checkin: date | None = None
    checkout: date | None = None
    city: str | None = None


def _choose(prices: list[Price], ctx: Context, nights: int | None) -> tuple[Price | None, Decimal | None, str]:
    """Pick the item's current price and turn it into a whole-party, whole-stay total when the basis is explicit."""
    if not prices:
        return None, None, "none"
    totals = [p for p in prices if p.basis == "total"]
    if totals:
        return totals[-1], totals[-1].amount, "total"
    if ctx.category == "stay":
        per_night = [p for p in prices if p.basis == "per_night"]
        if per_night and nights:
            return per_night[0], per_night[0].amount * nights, "per_night"
        if len(prices) >= 2 and nights and nights > 1:  # "€120 … €360" where the larger is 3 nights of the smaller
            low, high = min(prices, key=lambda p: p.amount), max(prices, key=lambda p: p.amount)
            if abs(high.amount - low.amount * nights) <= low.amount * Decimal("0.12"):
                return high, high.amount, "total"
    per_person = [p for p in prices if p.basis == "per_person"]
    if per_person and ctx.adults:
        return per_person[0], per_person[0].amount * ctx.adults, "per_person"
    chosen = prices[-1] if ctx.category == "stay" else prices[0]
    return chosen, chosen.amount, chosen.basis


def parse_item(item: dict[str, Any], ctx: Context) -> OfferData | None:
    text = (item.get("text") or "")[:1500]
    aria = (item.get("aria") or "")[:800] or None
    full = f"{text}\n{aria}" if aria and aria not in text else text
    prices = find_prices(full, ctx.currency, item.get("struck") or [])
    nights = ctx.nights
    if ctx.category == "stay" and nights is None:
        m = NIGHTS_RE.search(full)
        nights = int(m.group(1)) if m else None
    price, total, basis = _choose(prices, ctx, nights)
    if price is None or total is None:
        return None
    if ctx.category == "stay" and basis == "as_shown" and NIGHTS_RE.search(full):
        basis = "total"  # "3 nights, 2 adults  €540": the price shown next to the stay length is for the whole stay
    taxes_included = True if TAX_INCLUDED.search(full) else None
    taxes = extra_taxes(full)
    if taxes is not None and basis in {"total", "as_shown"}:
        total += taxes
        taxes_included = True
    elif taxes is not None:
        taxes_included = False
    excerpt = re.sub(r"\s+", " ", (aria or text))[:220]
    data: dict[str, Any] = {
        "captured": True, "label": ctx.label, "source_page": clean_url(ctx.page_url),
        "price_as_shown": price.raw, "price_basis": basis, "excerpt": excerpt,
    }
    breakdown: dict[str, Any] = {"basis": basis, "as_shown": price.raw}
    if taxes is not None:
        breakdown["taxes_and_fees"] = str(taxes)
    title = title_line(text, aria)
    cancellation = None
    if REFUNDABLE_RE.search(full):
        cancellation = {"refundable": not NON_REFUNDABLE_RE.search(full)}
    elif NON_REFUNDABLE_RE.search(full):
        cancellation = {"refundable": False}

    if ctx.category == "flight":
        times = clock_times(full)
        codes = []
        for code in IATA_RE.findall(full):
            if code not in codes and code not in CODES.split("|") and (airports.get(code) or code in airports.METRO_CODES):
                codes.append(code)
        stops = stops_in(full)
        minutes = minutes_in(full)
        airline = None
        m = re.search(r"\b(?:with|con|operated by|operado por)\s+([A-Z][\w&'-]*(?:\s+[A-Z][\w&'-]*){0,3})", full)
        if m:
            airline = m.group(1)
        airline = airline or title
        if len(times) < 2 and minutes is None:
            return None  # not a flight result card
        origin = codes[0] if codes else ctx.origin
        destination = codes[1] if len(codes) > 1 else ctx.destination
        day = ctx.depart.isoformat() if ctx.depart else None
        dep = f"{day}T{times[0][0]}:00" if day and times else None
        arr = None
        if day and len(times) > 1:
            arr_day = date.fromordinal(ctx.depart.toordinal() + times[1][1]) if ctx.depart else None
            arr = f"{arr_day.isoformat()}T{times[1][0]}:00" if arr_day else None
        data.update(airline=airline, slices=[{
            "origin": origin, "destination": destination, "departing_at": dep, "arriving_at": arr,
            "duration_minutes": minutes, "stops": stops,
            "segments": [{"carrier_name": airline, "origin": origin, "destination": destination, "departing_at": dep,
                          "arriving_at": arr}],
        }])
        title = f"{airline or ctx.label} · {origin or '?'} → {destination or '?'}"
        if ctx.return_date:
            title += " (round trip)"
    elif ctx.category == "stay":
        if not title:
            return None
        data.update(rating=rating10(full), rating_scale=10, review_count=review_count(full),
                    distance_to_center_km=distance_km(full),
                    check_in=ctx.checkin.isoformat() if ctx.checkin else None,
                    check_out=ctx.checkout.isoformat() if ctx.checkout else None, city=ctx.city)
        if nights and basis in {"total", "per_night"}:
            breakdown.update(nights=nights, per_night=str(round(total / nights, 2)))
    elif ctx.category == "experience":
        if not title:
            return None
        data.update(rating=rating10(full), review_count=review_count(full), duration_minutes=minutes_in(full),
                    travel_date=ctx.depart.isoformat() if ctx.depart else None)
    else:  # transport (trains, buses)
        times = clock_times(full)
        if len(times) < 2:
            return None
        data.update(departure=times[0][0], arrival=times[1][0], duration_minutes=minutes_in(full),
                    changes=stops_in(full), operator=title)
        title = f"{title or ctx.label} · {times[0][0]} → {times[1][0]}"

    image = item.get("image")
    return OfferData(
        category=ctx.category,  # type: ignore[arg-type]
        provider=ctx.provider,
        title=title or ctx.label,
        url=clean_url(item.get("href"), ctx.page_url) or clean_url(ctx.page_url),
        price_total=total.quantize(Decimal("1.00")),
        currency=price.currency,
        price_breakdown=breakdown,
        taxes_included=taxes_included,
        party_size=ctx.adults,
        checked_at=ctx.checked_at,
        availability="available",
        verification="observed",
        cancellation=cancellation,
        inclusions={"board": "Breakfast included"} if BREAKFAST_RE.search(full) else None,
        data=data,
        images=[ImageRef(url=image, subject=title or ctx.label, attribution=ctx.label, source_url=clean_url(ctx.page_url))]
        if isinstance(image, str) and image.startswith("https://") else [],
    )


def parse(items: list[dict[str, Any]], ctx: Context, *, limit: int = 40) -> list[OfferData]:
    offers: list[OfferData] = []
    seen: set[tuple[Any, ...]] = set()
    for item in items:
        offer = parse_item(item, ctx)
        if offer is None:
            continue
        slices = offer.data.get("slices") or [{}]
        key = (offer.title.lower(), offer.price_total, slices[0].get("departing_at"), offer.data.get("departure"))
        if key in seen:
            continue
        seen.add(key)
        offers.append(offer)
        if len(offers) >= limit:
            break
    return offers
