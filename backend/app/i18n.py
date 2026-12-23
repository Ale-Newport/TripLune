"""Tiny message catalogue for user-facing notes produced by the backend (English and Spanish)."""

from __future__ import annotations

from typing import Any

MESSAGES: dict[str, dict[str, str]] = {
    "no_destination": {
        "en": "No destination given: picked from TripLune's editorial shortlist matching your interests and season. "
              "Ask for alternatives to compare others.",
        "es": "No indicaste destino: lo he elegido de la selección editorial de TripLune según tus intereses y la "
              "temporada. Pide alternativas para comparar otros.",
    },
    "place_not_found": {"en": "Couldn't find a place called “{name}”.", "es": "No he encontrado ningún lugar llamado «{name}»."},
    "country_route": {
        "en": "{country} is a country: suggested route {route} (editorial picks, about 3–4 nights each). "
              "Ask to change the cities if you prefer others.",
        "es": "{country} es un país: ruta sugerida {route} (selección editorial, unas 3–4 noches en cada una). "
              "Pide cambiar las ciudades si prefieres otras.",
    },
    "country_ask_cities": {
        "en": "{country} is a country — tell me which cities you'd like to visit.",
        "es": "{country} es un país: dime qué ciudades quieres visitar.",
    },
    "over_budget": {
        "en": "The best priced combination is {gap:.0f} {currency} over budget. Try other dates, fewer nights or a cheaper area.",
        "es": "La mejor combinación con precio supera el presupuesto en {gap:.0f} {currency}. Prueba otras fechas, menos "
              "noches o una zona más económica.",
    },
    "budget_pending": {
        "en": "The priced part fits the budget, but {count} item(s) still have no checked price or may add taxes, so the "
              "full cost isn't known yet.",
        "es": "La parte con precio cabe en el presupuesto, pero {count} partida(s) aún no tienen precio comprobado o pueden "
              "sumar impuestos, así que el coste total todavía no se conoce.",
    },
    "budget_note": {
        "en": "Only prices checked with a provider or seen on a seller's page are added; nothing is estimated. Activities, "
              "food and local transport are not included.",
        "es": "Sólo se suman precios comprobados con un proveedor o vistos en la web del vendedor; nada es estimado. No "
              "incluye actividades, comida ni transporte local.",
    },
    "no_flight_prices": {
        "en": "No flight fares API returned prices{why}. Tap a site below to see its live fares inside TripLune and "
              "compare them here.",
        "es": "Ninguna API de tarifas devolvió precios{why}. Pulsa una web de abajo para ver sus tarifas en vivo dentro "
              "de TripLune y compararlas aquí.",
    },
    "no_flight_api": {"en": " (no flight API configured)", "es": " (no hay API de vuelos configurada)"},
    "no_stay_prices": {
        "en": "No priced accommodation source is configured; real stays from OpenStreetMap are shown without prices, with "
              "links to check availability.",
        "es": "No hay fuente de alojamiento con precios configurada; se muestran alojamientos reales de OpenStreetMap sin "
              "precio y enlaces para consultar disponibilidad.",
    },
    "stay_prices_live": {
        "en": "Hotel prices are live rates per room per night from booking sites (via Tripadvisor), checked {time} UTC; "
              "taxes and fees may be extra and the final price is confirmed on the booking site.",
        "es": "Los precios de hotel son tarifas en vivo por habitación y noche de webs de reservas (vía Tripadvisor), "
              "consultadas a las {time} UTC; los impuestos y tasas pueden ser aparte y el precio final se confirma en la "
              "web de reserva.",
    },
    "no_stay_prices_here": {
        "en": "No live hotel prices were found for this place and dates; real stays from OpenStreetMap are shown without "
              "prices. Use “Check live prices” to read prices on the booking site.",
        "es": "No encontré precios de hotel en vivo para este lugar y fechas; se muestran alojamientos reales de "
              "OpenStreetMap sin precio. Usa «Ver precios en vivo» para leerlos en la web de reservas.",
    },
    "sandbox_offers": {
        "en": "Results marked “Test price” come from {source}'s test environment: their prices and availability are not "
              "real, they never count in the budget and booking them creates a test booking only.",
        "es": "Los resultados marcados «Precio de prueba» vienen del entorno de pruebas de {source}: sus precios y "
              "disponibilidad no son reales, nunca cuentan en el presupuesto y reservarlos solo crea una reserva de prueba.",
    },
    "flight_prices_live": {
        "en": "Flight fares are live from {source}, checked {time} UTC; the airline or agency confirms the final price.",
        "es": "Las tarifas de vuelo son en vivo de {source}, consultadas a las {time} UTC; la aerolínea o agencia confirma "
              "el precio final.",
    },
    "capture_note": {
        "en": "Prices as shown on {site} at {time} UTC, read from the page you opened. They can change: the site "
              "confirms the final price before you pay.",
        "es": "Precios tal y como aparecían en {site} a las {time} UTC, leídos de la página que abriste. Pueden cambiar: "
              "la web confirma el precio final antes de pagar.",
    },
    "capture_none": {
        "en": "I couldn't read any prices on this {site} page. Wait for the results to load (or scroll to them) and tap "
              "“Read prices” again.",
        "es": "No pude leer precios en esta página de {site}. Espera a que carguen los resultados (o desplázate hasta "
              "ellos) y vuelve a pulsar «Leer precios».",
    },
    "flying_faster": {
        "en": "Flying may be faster: nearest airports {a} → {b}.",
        "es": "Volar puede ser más rápido: aeropuertos más cercanos {a} → {b}.",
    },
    "estimate_note": {
        "en": "Straight-line {km:.0f} km; time estimated for {mode}.",
        "es": "{km:.0f} km en línea recta; tiempo estimado en {mode}.",
    },
}


def t(lang: str | None, key: str, **kwargs: Any) -> str:
    table = MESSAGES[key]
    text = table.get((lang or "en")[:2], table["en"])
    return text.format(**kwargs)
