"""Rule-based request interpreter (English and Spanish) used when no AI model is connected.

It understands the common structured travel requests — origin, destinations, dates/month, duration, party size,
budget, style, pace and a few intents — and drives the same tools as the AI orchestrator, so the app stays useful in
"manual mode". It is deliberately conservative: when unsure it asks the user rather than guessing.
"""

from __future__ import annotations

import re
import unicodedata
from datetime import date, timedelta
from typing import Any

from app.agents.research import TripRequest

NUMBERS = {
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
    "eleven": 11, "twelve": 12, "fourteen": 14, "a": 1, "an": 1, "couple": 2,
    "un": 1, "uno": 1, "una": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8,
    "nueve": 9, "diez": 10, "once": 11, "doce": 12, "catorce": 14, "par": 2,
}
MONTHS = {
    "january": 1, "february": 2, "march": 3, "april": 4, "may": 5, "june": 6, "july": 7, "august": 8,
    "september": 9, "october": 10, "november": 11, "december": 12,
    "enero": 1, "febrero": 2, "marzo": 3, "abril": 4, "mayo": 5, "junio": 6, "julio": 7, "agosto": 8,
    "septiembre": 9, "setiembre": 9, "octubre": 10, "noviembre": 11, "diciembre": 12,
}
STYLE_WORDS = {
    "romantic": ["romantic", "romantica", "romantico", "honeymoon", "luna de miel", "pareja", "couple"],
    "family": ["family", "familia", "kids", "ninos", "children", "hijos"],
    "road_trip": ["road trip", "roadtrip", "en coche", "by car", "conduciendo", "driving"],
    "ski": ["ski", "esqui", "skiing", "snowboard"],
    "beach": ["beach", "playa"],
    "backpacking": ["backpack", "mochilero", "mochila"],
    "interrail": ["interrail", "eurail"],
    "business": ["business", "negocios", "trabajo"],
    "adventure": ["adventure", "aventura"],
    "city_break": ["city break", "escapada urbana"],
}
INTEREST_WORDS = {
    "museums": ["museum", "museo"], "food": ["food", "comida", "gastronom", "restaurant", "foodie"],
    "nightlife": ["nightlife", "fiesta", "bares", "party", "noche"], "nature": ["nature", "naturaleza"],
    "hiking": ["hiking", "senderismo", "trek"], "history": ["history", "historia"], "art": ["art ", "arte"],
    "beach": ["beach", "playa"], "culture": ["culture", "cultura"], "shopping": ["shopping", "compras"],
    "relax": ["relax", "descanso", "descansar"],
}
CURRENCY = {"€": "EUR", "eur": "EUR", "euro": "EUR", "euros": "EUR", "£": "GBP", "gbp": "GBP", "libras": "GBP",
            "pounds": "GBP", "$": "USD", "usd": "USD", "dolares": "USD", "dollars": "USD", "¥": "JPY", "yen": "JPY"}
STOP_WORDS = {"the", "a", "an", "el", "la", "los", "las", "un", "una"}
# A fragment starting with one of these is an activity ("esquiar dos días"), not a place name.
ACTIVITY_VERBS = {
    "esquiar", "esquiando", "ski", "skiing", "snowboard", "snowboarding", "surf", "surfear", "surfing", "bucear",
    "diving", "dive", "hiking", "hike", "senderismo", "caminar", "andar", "ver", "see", "comer", "eat", "hacer", "do",
    "alojarnos", "alojarme", "dormir", "stay", "staying", "quedarnos", "descansar", "relax", "relajarnos", "disfrutar",
    "enjoy", "probar", "try", "conocer", "explore", "explorar", "pasear", "walk",
}
_PLACE = r"((?:[A-ZÁÉÍÓÚÑ][\w\u00c0-\u024f'\-]+)(?:\s+(?:de\s+|del\s+)?[A-ZÁÉÍÓÚÑ][\w\u00c0-\u024f'\-]+)*)"
_ACTIVITY = r"(?:esquiar|esquiando|ski|skiing|snowboard(?:ing)?|surf(?:ear|ing)?|bucear|diving|hiking|hacer senderismo)"
_COUNT = r"(\d+|[a-záéíóúñ]+)"
# "esquiar dos días en Laax", "ski 3 days in St Anton", "two days skiing in Laax" (place keeps its capitals)
ACTIVITY_AT = [
    re.compile(rf"(?i:\b{_ACTIVITY}\s+(?:{_COUNT}\s+(?:d[ií]as?|days?|noches?|nights?)\s+)?(?:en|in|at)\s+){_PLACE}"),
    re.compile(rf"(?i:\b{_COUNT}\s+(?:d[ií]as?|days?)\s+(?:of\s+|de\s+)?{_ACTIVITY}\s+(?:en|in|at)\s+){_PLACE}"),
]
STOP_AT = re.compile(
    r"\s+(?:in|en|for|para|durante|during|from|desde|with|con|under|por menos|menos|gastando|spending|on|el|this|next|"
    r"este|esta|proximo|the|de|del|and|y|avoiding|evitando|without|sin|organi[sz]ing|organizando|visiting|visitando|"
    r"around|alrededor|between|entre|by|travell?ing|viajando|using|usando|starting|leaving|saliendo|staying|"
    r"focusing|mainly|preferably|,|\.)\b.*$"
)


def fold(text: str) -> str:
    text = unicodedata.normalize("NFKD", text.lower())
    return "".join(c for c in text if not unicodedata.combining(c))


def _num(token: str) -> int | None:
    token = token.strip().lower()
    if token.isdigit():
        return int(token)
    return NUMBERS.get(fold(token))


def _clean_place(raw: str) -> str | None:
    raw = raw.strip(" ,.;:!?¿¡")
    raw = STOP_AT.sub("", " " + raw).strip() if raw else raw
    words = [w for w in raw.split() if fold(w) not in STOP_WORDS]
    place = " ".join(words).strip(" ,.;:")
    if not place or len(place) < 2 or place.lower() in MONTHS:
        return None
    return place[:1].upper() + place[1:]


def detect_language(text: str) -> str:
    t = fold(text)
    es = sum(w in t.split() for w in ["quiero", "busca", "viaje", "dias", "desde", "para", "semana", "cambia", "organiza", "donde", "que", "por", "un", "una"])
    en = sum(w in t.split() for w in ["want", "find", "trip", "days", "from", "for", "week", "change", "plan", "where", "what", "the", "a"])
    return "es" if es > en else "en"


def parse_trip_request(text: str, *, today: date | None = None, default_origin: str | None = None,
                       default_currency: str = "EUR") -> TripRequest:
    today = today or date.today()
    t = fold(text)
    req = TripRequest(raw_text=text, currency=default_currency, origin=default_origin)

    # Origin: "from London", "desde Londres", "saliendo de Madrid"
    m = re.search(r"\b(?:from|desde|saliendo de|leaving)\s+([^\d,.;]+?)(?=$|[,.;?!]|\s(?:to|a|hacia|for|para|in|en|on|el|gastando|spending|under|con|with|evitando|avoiding|durante|during)\b)", t)
    if m:
        req.origin = _clean_place(_restore(text, m.group(1)))

    # Destinations: "to Rome", "a Roma", "in Japan", "por Japón", "visit Paris and Rome", "estas cuatro ciudades: A, B, C"
    dests: list[str] = []
    for pattern in [
        r"\b(?:to|hacia|visit(?:ing)?|visitar|visitando)\s+((?:[a-zÀ-ɏ'\- ]+?)(?:(?:,|\s+and\s+|\s+y\s+)[a-zÀ-ɏ'\- ]+?)*)(?=$|[.;?!]|\s(?:from|desde|for|para|in|en|on|el|with|con|under|gastando|spending|evitando|avoiding|durante|during|by|travell?ing|viajando|using)\b|\s\d)",
        r"\b(?:in|en|por|around|alrededor de|through|recorriendo)\s+((?:[a-zÀ-ɏ'\- ]+?)(?:(?:,|\s+and\s+|\s+y\s+)[a-zÀ-ɏ'\- ]+?)*)(?=$|[.;?!]|\s(?:from|desde|for|para|on|with|con|under|gastando|spending|evitando|avoiding|durante|during|in|en|by|travell?ing|viajando|using)\b|\s\d)",
    ]:
        for match in re.finditer(pattern, t):
            chunk = match.group(1)
            for part in re.split(r",|\s+and\s+|\s+y\s+", chunk):
                if (part.split() or [""])[0] in ACTIVITY_VERBS:
                    continue
                place = _clean_place(_restore(text, part))
                if place and fold(place) not in MONTHS and not re.fullmatch(r"(march|marzo|weekend|fin de semana|summer|verano|winter|invierno|coche|car|tren|train)", fold(place)):
                    if fold(place) not in {fold(d) for d in dests} and fold(place) != fold(req.origin or ""):
                        dests.append(place)
        if dests:
            break
    if not dests:
        # Spanish "a Lisboa" / "al Algarve": only accept capitalised names to avoid the article "a".
        for match in re.finditer(r"\b(?:a|al|hacia|rumbo a)\s+((?:[A-ZÁÉÍÓÚÑ][\w\u00c0-\u024f'\-]+)(?:\s+(?:de\s+|del\s+)?[A-ZÁÉÍÓÚÑ][\w\u00c0-\u024f'\-]+)*)", text):
            place = _clean_place(match.group(1))
            if place and fold(place) not in MONTHS and fold(place) != fold(req.origin or ""):
                dests.append(place)
    colon = re.search(r":\s*([^.]+)$", text)
    if colon and "," in colon.group(1):
        dests = [p for p in (_clean_place(x) for x in re.split(r",|\s+and\s+|\s+y\s+", colon.group(1))) if p]
    for pattern in ACTIVITY_AT:
        for match in pattern.finditer(text):
            place = _clean_place(match.group(2))
            if not place or fold(place) == fold(req.origin or ""):
                continue
            if fold(place) not in {fold(d) for d in dests}:
                dests.append(place)
            if match.group(1) and (n := _num(match.group(1))):
                req.stop_nights[place] = n
    req.destinations = dests[:8]

    # Duration
    if m := re.search(r"\b(\d+|[a-z]+)\s+(?:days?|dias?)\b", t):
        if (n := _num(m.group(1))) is not None:
            req.nights = max(1, n - 1) if n > 1 else 1
    if m := re.search(r"\b(\d+|[a-z]+)\s+(?:nights?|noches?)\b", t):
        if (n := _num(m.group(1))) is not None:
            req.nights = n
    if m := re.search(r"\b(\d+|[a-z]+)\s+(?:weeks?|semanas?)\b", t):
        if (n := _num(m.group(1))) is not None:
            req.nights = 7 * n
    if re.search(r"\b(weekend|fin de semana|finde)\b", t) and req.nights is None:
        req.nights = 2
    if re.search(r"\b(escapada|getaway|break)\b", t) and req.nights is None:
        req.nights = 3

    # Month / explicit dates
    for name, number in MONTHS.items():
        if re.search(rf"\b{name}\b", t):
            req.month = number
            break
    months = "|".join(MONTHS)
    day = r"(\d{1,2})(?:st|nd|rd|th)?"
    sep = r"\s*(?:-|–|al|a|to|until|till|hasta(?:\s+el)?|and|y)\s*(?:el\s+)?"
    day_first = re.search(rf"\b(?:del?\s+|from\s+|between\s+|entre\s+(?:el\s+)?)?{day}\s*(?:(?:de\s+|of\s+)?({months})\s*)?"
                          rf"{sep}{day}\s+(?:de\s+|of\s+)?({months})\b", t)
    month_first = re.search(rf"\b({months})\s+{day}{sep}{day}\b", t)
    if day_first or month_first:
        if day_first:
            d1, m1, d2, m2 = day_first.group(1), day_first.group(2) or day_first.group(4), day_first.group(3), day_first.group(4)
        else:
            m1 = m2 = month_first.group(1)
            d1, d2 = month_first.group(2), month_first.group(3)
        try:
            sm, em = MONTHS[m1], MONTHS[m2]
            year = today.year if (sm, int(d1)) >= (today.month, today.day) else today.year + 1
            start = date(year, sm, int(d1))
            end = date(year if (em, int(d2)) >= (sm, int(d1)) else year + 1, em, int(d2))
        except ValueError:
            start = end = None
        if start and end and end > start:
            req.start_date, req.end_date, req.nights, req.month = start, end, (end - start).days, sm
    if req.start_date:
        pass  # an explicit range wins over single dates and durations
    elif m := re.search(r"\b(\d{4})-(\d{2})-(\d{2})\b", t):
        req.start_date = date(int(m.group(1)), int(m.group(2)), int(m.group(3)))
    elif m := re.search(r"\b(\d{1,2})\s+(?:de\s+)?(" + "|".join(MONTHS) + r")\b", t):
        month = MONTHS[m.group(2)]
        year = today.year if (month, int(m.group(1))) >= (today.month, today.day) else today.year + 1
        req.start_date = date(year, month, int(m.group(1)))
    if re.search(r"\b(next week|la semana que viene|proxima semana)\b", t):
        req.start_date = today + timedelta(days=7 - today.weekday())
    if re.search(r"\b(this weekend|este fin de semana)\b", t):
        req.start_date = today + timedelta(days=(4 - today.weekday()) % 7)
        req.nights = req.nights or 2

    # Party size
    for pattern in [r"\bfor\s+(\d+|[a-z]+)\s*(?:people|persons|adults|of us)?\b", r"\b(?:entre|para)\s+(\d+|[a-z]+)\b",
                    r"\b(\d+|[a-z]+)\s+(?:people|personas|adults|adultos|viajeros|travell?ers|friends|amigos)\b",
                    r"\bfamily of\s+(\d+|[a-z]+)\b", r"\bfamilia de\s+(\d+|[a-z]+)\b", r"\bgroup of\s+(\d+|[a-z]+)\b",
                    r"\bgrupo de\s+(\d+|[a-z]+)\b"]:
        if m := re.search(pattern, t):
            n = _num(m.group(1))
            if n and 0 < n < 20:
                req.adults = n
                break
    if re.search(r"\b(solo|alone|sola|yo solo)\b", t):
        req.adults = 1

    # Budget
    if m := re.search(r"(?:under|below|less than|max(?:imum)?|budget(?: of)?|menos de|por menos de|maximo|presupuesto(?: de)?|hasta)\s*([€£$]?)\s*(\d[\d.,]*)\s*(k|mil)?\s*([€£$]|eur|euros?|gbp|libras|pounds|usd|dolares|dollars)?", t):
        amount = float(m.group(2).replace(".", "").replace(",", "."))
        if m.group(3):
            amount *= 1000
        req.budget_total = amount
        sym = m.group(1) or m.group(4)
        if sym:
            req.currency = CURRENCY.get(sym, default_currency)
        if re.search(r"\b(per person|por persona|cada uno)\b", t):
            req.budget_total = amount * req.adults

    # Style, interests, pace, preferences
    for style, words in STYLE_WORDS.items():
        if any(w in t for w in words):
            req.style = style
            break
    req.interests = [i for i, words in INTEREST_WORDS.items() if any(w in t for w in words)]
    if req.style == "romantic" and "romantic" not in req.interests:
        req.interests.append("romantic")
    if re.search(r"\b(relaxed|relajad[oa]|tranquil[oa]|slow)\b", t):
        req.pace = "relaxed"
    elif re.search(r"\b(intense|intensiv[oa]|packed|aprovechar al maximo)\b", t):
        req.pace = "intense"
    if re.search(r"(no layovers|without layovers|direct|sin escalas|evitando escalas|vuelos? directos?|avoiding layovers|nonstop)", t):
        req.direct_only = True
    if re.search(r"\b(train|trains|tren|trenes|rail|railway|ferrocarril)\b", t) and not re.search(r"\b(fly|vuelo|flight)\b", t):
        req.transport = "train" if req.style != "road_trip" else "drive"
    if req.style == "road_trip":
        req.transport = "drive"
    if re.search(r"(without walking|walk less|sin caminar|caminar poco|andar poco|no caminar)", t):
        req.avoid_walking = True
    if re.search(r"(cheapest|mas barat[oa]|economic[oa])", t):
        req.rank_by = "cheapest"
    elif re.search(r"(better located|mejor situad|mejor ubicad|best location|central)", t):
        req.rank_by = "best_location"
    if req.style == "family" and req.adults >= 3 and re.search(r"(kids|ninos|children|hijos)", t):
        req.children_ages = [8] * max(0, req.adults - 2)
        req.adults = 2
    return req


def _restore(original: str, folded_fragment: str) -> str:
    """Recover original casing/accents for a fragment located in the folded string."""
    folded = fold(original)
    idx = folded.find(folded_fragment.strip())
    if idx < 0:
        return folded_fragment
    return original[idx: idx + len(folded_fragment.strip())]


def classify(text: str, *, has_trip: bool) -> str:
    t = fold(text)
    if has_trip and re.search(r"(lluvia|llueve|rain|raining|weather|tiempo|clima|interior|indoor)", t) and re.search(
            r"(cambia|change|replan|swap|alternativ|instead|en vez|interior|indoor)", t):
        return "replan_weather"
    if has_trip and re.search(r"(organiza|reorganiza|optimi[sz]e|reorder|resto del dia|rest of (the )?day|sin caminar|walk less)", t):
        return "optimize_day"
    if has_trip and re.search(r"(conflict|conflicto|problem|revisa|check (my|the) (trip|plan))", t):
        return "check_trip"
    if re.search(r"(visa|visado|pasaporte|passport|entry requirement|requisitos de entrada|travel advice)", t):
        return "advice"
    if re.search(r"(any weekend|cualquier fin de semana|algun fin de semana|flexible dates?|fechas flexibles|cheapest "
                 r"(dates?|weekend|week|day)|(fin de semana|semana|dia|fechas?) mas barat[oa]s?|cuando es mas barato|"
                 r"when is (it )?cheapest|any time in|en cualquier momento de)", t):
        return "flexible_flights"
    if re.search(r"(convert|convierte|cambio de moneda|how much is|cuanto es)\b", t) and re.search(r"\d", t):
        return "convert"
    if re.search(r"\b(weather|tiempo|clima|forecast|prevision|llover|lluvia)\b", t):
        return "weather"
    if re.search(r"\b(hotel|hoteles|alojamiento|apartment|apartamento|stay|accommodation|hostel)\b", t) and not re.search(
            r"\b(trip|viaje|itinerar|escapada|getaway)\b", t):
        return "stays"
    if re.search(r"\b(flight|flights|vuelo|vuelos)\b", t) and not re.search(r"\b(trip|viaje|itinerar|escapada|getaway|hotel)\b", t):
        return "flights"
    if re.search(r"\b(restaurant|restaurante|cenar|comer|eat|dinner|lunch|bar|cafe)\b", t) and not re.search(
            r"\b(trip|viaje|escapada)\b", t):
        return "food"
    if re.search(r"\b(things to do|que hacer|actividades|activities|tours?|excursion|excursiones|entradas|tickets)\b", t) and not re.search(
            r"\b(trip|viaje|escapada|getaway)\b", t):
        return "experiences"
    if re.search(r"\b(train|tren|trenes|bus|autobus|ferry|how to get|como llegar|transporte)\b", t) and not re.search(
            r"\b(trip|viaje|escapada|getaway|semana|days|dias)\b", t):
        return "transport"
    if re.search(r"\b(where|donde|ideas|inspir|suggest|sugier|recomienda|recommend)\b", t) and not re.search(
            r"\b(to|a|en|in)\s+[A-Z]", text):
        return "suggest"
    return "plan_trip"


def flexible_window(req: TripRequest, text: str, today: date | None = None) -> dict[str, Any]:
    """Window, length and weekday filter for a flexible-dates request ("any weekend in March", "cheapest week")."""
    today = today or date.today()
    t = fold(text)
    if req.month:
        year = req.year or (today.year if req.month >= today.month else today.year + 1)
        start = date(year, req.month, 1)
        end = (date(year + (req.month == 12), req.month % 12 + 1, 1) - timedelta(days=1))
    else:
        start, end = today + timedelta(days=14), today + timedelta(days=14 + 60)
    start = max(start, today + timedelta(days=1))
    weekend = bool(re.search(r"\b(weekend|fin de semana|finde)\b", t))
    week = bool(re.search(r"\b(week|semana)\b", t)) and not weekend
    nights = req.nights or (2 if weekend else 7 if week else 3)
    return {"window_start": start.isoformat(), "window_end": end.isoformat(), "nights": nights,
            "depart_weekdays": [4, 5] if weekend else [], "max_price": req.budget_total}


def parse_conversion(text: str) -> dict[str, Any] | None:
    t = fold(text)
    m = re.search(r"(\d[\d.,]*)\s*([€£$¥]|[a-z]{3}|euros?|libras|pounds|dolares|dollars|yen)\b.*?\b(?:to|a|en|in)\s+([€£$¥]|[a-z]{3}|euros?|libras|pounds|dolares|dollars|yen)\b", t)
    if not m:
        return None
    amount = float(m.group(1).replace(",", "."))
    src = CURRENCY.get(m.group(2), m.group(2).upper())
    dst = CURRENCY.get(m.group(3), m.group(3).upper())
    return {"amount": amount, "from_currency": src, "to_currency": dst}


MESSAGES = {
    "en": {
        "plan": "Here's a researched plan for {title}. Prices marked live were checked just now; everything else is labelled.",
        "plan_empty": "I couldn't identify a destination. Try “3 days in Lisbon from London in March for two”.",
        "flights": "Flight options {route}, ranked by value. Time to reach each airport is shown apart and never added to the fare.",
        "flexible": "I compared fares from {origin} to {count} destination(s) across your dates. Cheapest: {place} from "
                    "{amount:.0f} {currency} for everyone, leaving {date}. Re-check a date before booking.",
        "flexible_none": "No fares matched those dates and that price cap. Try a wider window or a higher cap.",
        "stays": "Places to stay in {place}.",
        "experiences": "Things to do in {place}.",
        "food": "Places to eat near {place} (from OpenStreetMap; check opening hours).",
        "weather": "Weather for {place}.",
        "advice": "Official travel advice for {place} (UK FCDO, written for British nationals).",
        "convert": "{amount:.2f} {src} is {value:.2f} {dst} at today's ECB reference rate.",
        "suggest": "A few ideas that match your request and the season:",
        "transport": "Ways to get from {a} to {b}:",
        "replan": "I found outdoor plans at risk from the forecast and prepared indoor swaps for you to approve.",
        "replan_none": "No outdoor plans look at risk in the current forecast.",
        "optimize": "I reordered the day to cut travel time — review and approve the changes.",
        "check": "I checked your trip for timing, opening hours and weather issues.",
        "need_trip": "Open a trip first so I can work on its itinerary.",
        "manual_mode": "Manual mode (no AI connected): I understood your request with built-in rules.",
    },
    "es": {
        "plan": "Este es un plan investigado para {title}. Los precios «en directo» se acaban de comprobar; el resto va etiquetado.",
        "plan_empty": "No he podido identificar un destino. Prueba con «3 días en Lisboa desde Londres en marzo para dos».",
        "flights": "Opciones de vuelo {route}, ordenadas por relación calidad-precio. El tiempo hasta cada aeropuerto se muestra aparte y nunca se suma a la tarifa.",
        "flexible": "He comparado tarifas desde {origin} a {count} destino(s) en esas fechas. La más barata: {place} desde "
                    "{amount:.0f} {currency} para todos, saliendo el {date}. Vuelve a comprobar la fecha antes de reservar.",
        "flexible_none": "Ninguna tarifa encaja con esas fechas y ese precio máximo. Prueba un periodo más amplio o un tope mayor.",
        "stays": "Alojamientos en {place}.",
        "experiences": "Qué hacer en {place}.",
        "food": "Sitios para comer cerca de {place} (OpenStreetMap; revisa los horarios).",
        "weather": "El tiempo en {place}.",
        "advice": "Consejos oficiales de viaje para {place} (FCDO del Reino Unido, redactados para ciudadanos británicos).",
        "convert": "{amount:.2f} {src} son {value:.2f} {dst} al tipo de referencia del BCE de hoy.",
        "suggest": "Algunas ideas que encajan con tu petición y la temporada:",
        "transport": "Formas de ir de {a} a {b}:",
        "replan": "He encontrado planes al aire libre en riesgo por la previsión y he preparado alternativas interiores para que las apruebes.",
        "replan_none": "Ningún plan al aire libre parece en riesgo con la previsión actual.",
        "optimize": "He reordenado el día para reducir desplazamientos; revisa y aprueba los cambios.",
        "check": "He revisado tu viaje: horarios, aperturas y clima.",
        "need_trip": "Abre primero un viaje para que pueda trabajar en su itinerario.",
        "manual_mode": "Modo manual (sin IA conectada): he interpretado tu petición con reglas integradas.",
    },
}


def message(lang: str, key: str, **kwargs: Any) -> str:
    table = MESSAGES.get(lang, MESSAGES["en"])
    return table[key].format(**kwargs)
