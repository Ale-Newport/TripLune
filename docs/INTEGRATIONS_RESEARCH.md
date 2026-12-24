# TripLune: investigación de integraciones de datos y reservas

> Fecha de la investigación: **2026-11-29**. Fuentes: documentación oficial de cada proveedor (WebFetch/WebSearch) y llamadas reales con `curl` a los endpoints sin clave.
> Contexto: TripLune todavía **no tiene credenciales comerciales de ningún partner**. No se ha hecho ningún alta, no se ha introducido ninguna credencial y no se ha enviado ningún formulario.
> Leyenda: ✅ verificado hoy con una llamada real · 📄 verificado en la documentación oficial · ⚠️ dato de fuente secundaria o no verificable hoy.

---

## 0. Conclusiones clave (TL;DR)

1. **Vuelos: Duffel es la única API de reserva real con alta self-serve y modo test inmediato.** Amadeus Self-Service **se cerró el 17-jul-2026**, Kiwi Tequila funciona **solo por invitación** desde mayo de 2024, Expedia Travel Redirect **tiene las solicitudes nuevas en pausa**, Skyscanner exige más de 100k de tráfico mensual y **no existe una API pública de Google Flights** (QPX Express cerró el 10-abr-2018).
2. **Hoteles: LiteAPI (que ahora se presenta como "Nuitee Connect") es la opción self-serve.** La sandbox key es inmediata y gratuita. La key de producción se obtiene al añadir una tarjeta en el dashboard. Booking.com Demand API, Expedia Rapid y Duffel Stays requieren aprobación comercial. Hotelbeds da una key de evaluación self-serve (50 req/día) y exige certificación para producción.
3. **Experiencias: Viator Basic-access es self-serve** (cuenta de afiliado y key tras verificar el email). Full access y la reserva requieren aprobación y certificación. GetYourGuide entrega el token solo a partners.
4. **Tren y transporte terrestre: Transitous funciona hoy sin clave** y cubre Shinkansen (JR), AVE (Renfe), ICE (DB) y Frecciarossa (comprobado). **Prohíbe el uso comercial**, así que sirve para el prototipo. Para producción hay que montar nuestra propia instancia de MOTIS (o conseguir un partner), y el resto de proveedores de tren son comerciales.
5. **Fuentes gratuitas: cuidado con las licencias "no comerciales".**
   - **Gratis y con uso comercial permitido:** Frankfurter (FX), GOV.UK Content API (OGL v3), US State Dept (dominio público), OurAirports (dominio público), Wikipedia/Wikivoyage/Commons (CC BY-SA, con atribución y un User-Agent con contacto) y datos OSM (ODbL, con atribución).
   - **Solo no comercial o "fair use" en su instancia pública:** Open-Meteo gratuito, Transitous, servidor demo de OSRM, Nager.Date (el uso comercial exige patrocinio activo), Nominatim (máx. 1 req/s, sin autocompletado) y Overpass (se desaconseja usarlo como backend de una app).
   - **Cambio de 2026:** REST Countries ya **exige API key** (v1–v4 retiradas; v5 tiene un plan free de 1.000 req/mes).
6. **Scraping o automatización de navegador contra Google Flights, Booking.com, Airbnb o Skyscanner: no.** Los ToS de los cuatro lo prohíben de forma explícita. Booking.com menciona "AI-powered assistants" y Google remite a robots.txt, que bloquea `/travel/flights/search`. Playwright y compañía solo para E2E de nuestra propia app.

---

## 1. Tabla resumen

Tipos de acceso: **free/no-key** · **self-serve key** (alta propia, sin aprobación) · **aprobación comercial** (contrato, partner o umbral de tráfico).

| Proveedor | Categoría | Tipo de acceso | ¿Sandbox? | Auth | Endpoints clave | ToS / límites | Rol recomendado en TripLune |
|---|---|---|---|---|---|---|---|
| **Duffel Flights** | Vuelos | Self-serve key (test inmediato). Live tras activar la cuenta con datos de empresa | ✅ Test mode (`duffel_test_…`, aerolínea ficticia "Duffel Airways" `ZZ`, tarjetas de test) | `Authorization: Bearer <token>`, `Duffel-Version: v2` | `POST /air/offer_requests`, `GET /air/offers`, `GET /air/offers/{id}`, `POST /air/orders`, `POST /links/sessions` | Headers `ratelimit-*` (la doc pone de ejemplo 60 req/60 s). $3/order + 1 % "managed content", $2/ancillary, $0,005/búsqueda por encima de un ratio de 1500:1 | **Proveedor principal de vuelos** (búsqueda y reserva). Duffel Links como checkout hospedado en el MVP |
| **Duffel Stays** | Hoteles | Aprobación ("Request access") | Test hotels en test mode | Igual que Flights | Search, fetch all rates, quotes, bookings | Reparto de beneficio sobre la comisión | Opcional si ya usamos Duffel: pedir acceso |
| **Duffel Links** | Vuelos/estancias (UI hospedada) | Cuenta Duffel en un país soportado por Duffel Payments | Test mode | Bearer + `Duffel-Version` | `POST /links/sessions` → `url` | Sesión de 24 h, un solo usuario | Checkout hospedado para no construir el pago en v1 |
| **Expedia Travel Redirect API** | Vuelos/hoteles (redirect) | Aprobación comercial. **"we have paused all new API applications"** | `apim.sandbox.expedia.com` (solo partners) | `Key` + `Authorization: Basic base64(user:pass)` + `Partner-Transaction-Id` | `GET /flights/listings`, `GET /hotels/listings` | Uso solo para generar reservas en Expedia | **No disponible ahora.** Reevaluar |
| **Amadeus Self-Service** | Vuelos/hoteles | **Cerrado el 17-jul-2026** (keys desactivadas, GitHub `amadeus4dev` archivado). Solo Enterprise por contrato | — | — | — | — | **No usar** |
| **Travelpayouts / Aviasales Data API** | Precios de vuelos (caché) | Self-serve (alta de afiliado + conectar el programa Aviasales) | No (datos reales en caché) | `X-Access-Token` o `?token=` | `/aviasales/v3/prices_for_dates`, etc. | Datos de las últimas 48 h. Límite de `prices_for_dates` 600 (por minuto según los headers) ⚠️. La Flight Search API en tiempo real exige **≥50k MAU** | Opcional: "precio orientativo" con deeplink de afiliado. No sirve para reservar |
| **Kiwi Tequila** | Vuelos | **Solo por invitación** desde 30-may-2024 | — | — | — | — | **No** |
| **Skyscanner Travel API** | Vuelos/hoteles/coches (meta) | Aprobación (>100k de tráfico mensual y encaje de marca) | Solo partners | `x-api-key` ⚠️ | Live prices create/poll ⚠️ | Prohibido cachear, revender o redistribuir datos | No por ahora |
| **Google Flights** | Vuelos | **No hay API pública** (QPX Express cerró el 10-abr-2018) | — | — | — | ToS: prohibido automatizar contra robots.txt, que bloquea `/travel/flights/search` | **No usar.** Como mucho, un enlace para que el usuario abra Google Flights |
| **Booking.com Demand API** | Hoteles/coches/atracciones | Aprobación: "Managed Affiliate Partner" + contrato firmado + Account Manager | ✅ `demandapi-sandbox.booking.com/3.1` (con credenciales de partner) | `Authorization: Bearer <api_key>`, `X-Affiliate-Id: <aid>` | `/accommodations/search`, `/accommodations/availability`, `/accommodations/details`, `/orders/preview`, `/orders/create` | Máx. 2 keys activas, rotación cada 12 meses. ToS A15 prohíbe el scraping | Fase 2 si se firma la partnership |
| **Expedia Rapid** | Hoteles | Aprobación (solicitud de partner revisada caso a caso, más site review antes del go-live) | ✅ `test.ean.com` | `Authorization: EAN APIKey=…,Signature=sha512(apikey+secret+ts),timestamp=…` | `/v3/properties/availability`, content, price-check, itineraries ⚠️ | Rate limits pactados. La key queda en "restricted development mode" hasta el site review | Fase 2 |
| **LiteAPI (Nuitee Connect)** | Hoteles (también vuelos y experiencias bajo petición) | **Self-serve**: cuenta gratis con sandbox key inmediata. La key de producción se obtiene al añadir una tarjeta | ✅ Sandbox key (hoteles replica el flujo de producción) | `X-API-Key` | `POST api.liteapi.travel/v3.0/hotels/rates`, `GET /data/hotels`, `POST book.liteapi.travel/v3.0/rates/prebook`, `POST …/rates/book` | Sandbox 5 req/s. Comisión vía `margin`. Hay que respetar el SSP (o usar CUG). Pago semanal tras el checkout del huésped | **Proveedor principal de hoteles en el MVP** |
| **Hotelbeds APItude** | Hoteles/actividades/traslados | Self-serve **key de evaluación** (50 req/día). Producción requiere certificación y contrato ⚠️ | ✅ `api.test.hotelbeds.com` | `Api-key` + `X-Signature = sha256(apiKey+secret+unixTs)` | `/hotel-api/1.0/hotels`, `/checkrates`, `/bookings` ⚠️, `/hotel-api/1.0/status` | 50 req/día en evaluación (403 si se supera) | Segunda fuente B2B a medio plazo |
| **Airbnb** | Alojamiento | **Sin API pública** ("not accepting new access requests"). Solo partners de software (PMS) | — | OAuth (partners) | — | ToS §11.1: "Do not use bots, crawlers, scrapers…". robots.txt bloquea GPTBot y ClaudeBot | **No integrar.** Solo enlaces externos |
| **Viator Partner API v2** | Experiencias | Basic-access **self-serve** (afiliado). Full access y booking requieren **aprobación + certificación** | `api.sandbox.viator.com/partner` (la disponibilidad de sandbox key para Basic no está confirmada; la "golden path" usa la key de producción) | `exp-api-key`, `Accept: application/json;version=2.0`, `Accept-Language` | `POST /products/search`, `POST /search/freetext`, `GET /products/{code}`, `GET /availability/schedules/{code}`, `POST /availability/check` (Full), `GET /destinations`, `POST /locations/bulk` | Rate limit por endpoint en ventana móvil de 10 s (headers `RateLimit-*`). Cookie de 30 días. Los afiliados venden a RRP | **Proveedor principal de experiencias** (Basic → Full) |
| **GetYourGuide Partner API** | Experiencias | Token emitido por GYG (no hay alta self-serve verificada) | `api.gygtest.net` | `X-ACCESS-TOKEN` + `Accept: application/json` | `GET /1/tours`, `/1/tours/{id}`, `/1/tours/{id}/availability`, `/1/carts`, `/1/bookings` | 130 llamadas/min. Si se supera, bloqueo de 5 min. Vigilan el ratio de llamadas por reserva | Secundario, solicitar partnership |
| **Transitous (MOTIS 2)** | Transporte público y tren de larga distancia | **Free/no-key, pero SOLO no comercial / open source** | ✅ `staging.api.transitous.org` | `User-Agent` con nombre, versión y contacto | `GET /api/v5/plan` (v1–v6 responden), `/api/v1/geocode`, `/api/v1/reverse-geocode`, `/api/v6/stoptimes`, `/api/v6/trip` | Más de 720 req/día a `/plan` exige contactar antes. Atribución a la página de fuentes y a OSM. Best effort | **Solo prototipo y dev.** En producción, MOTIS propio con feeds GTFS licenciados |
| **Navitia** | Transporte público (FR+) | Token de registro. Free de unas 5.000 req/mes ⚠️. Comercial negociado | Cobertura "sandbox" | `Authorization: <token>` | `/v1/coverage/{region}/journeys` | Ver CGU | Opcional (Francia) |
| **OSRM demo** | Rutas coche/pie/bici | Free/no-key | — | — | `/route/v1/{profile}/{coords}` | **Máx. 1 req/s, solo no comercial**, sin SLA | Solo dev. Self-host en prod |
| **Trainline Partner Solutions** | Tren (EU/UK) | Aprobación comercial (sin docs públicas ni sandbox) ⚠️ | — | — | "Global API" | Integración de unas 12 semanas ⚠️ | Fase 3 |
| **Rail Europe** | Tren (EU) | Aprobación comercial (no verificado) | — | — | — | — | Fase 3 |
| **Rome2Rio** | Multimodal | Estado no verificable. Docs v1.4 heredadas y sin alta pública documentada (pertenece a Omio) ⚠️ | — | `key` en query | `/api/1.4/json/Search` | — | No contar con ello |
| **FlixBus** | Autobús | Afiliado (email al equipo o AWIN). API solo para partners de distribución. Hay feeds GTFS | — | — | — | AWIN: cookie de 60 días | Deeplink de afiliado. Horarios vía GTFS/MOTIS |
| **Open-Meteo** (forecast + geocoding) | Clima/geocoding | Free/no-key **solo no comercial**. Comercial = plan de pago | — | Comercial: `&apikey=` en `customer-api.open-meteo.com` | `/v1/forecast`, `geocoding-api…/v1/search` | Free: <10k/día, 5k/h, 600/min, 300k/mes. CC BY 4.0. Apps con suscripción o anuncios cuentan como comercial | Dev/prototipo. Prod: plan Standard (1M/mes) o WeatherKit |
| **Frankfurter** | Tipos de cambio | Free/no-key, **uso comercial permitido** | — | — | `/v1/latest` (BCE), `/v2/rates`, `/v2/rate/{b}/{q}` | Sin cuotas (solo anti-abuso), sin SLA. Self-host con Docker | **Usar directamente**, con caché |
| **REST Countries** | Datos de países | **Ahora self-serve key** (v1–v4 retiradas) | — | `Authorization: Bearer` | `api.restcountries.com/countries/v5/codes.alpha_2/JP` | Free 1.000 req/mes, 20 req/10 s | Importar una vez y guardar en local (o plan Free + caché) |
| **Nager.Date / Nager Holidays** | Festivos | Free/no-key, pero **el uso comercial exige patrocinio activo** | — | — | `date.nager.at/api/v3/PublicHolidays/{y}/{cc}` (sigue activo), `nagerholidays.com/api/v4/Holidays/{cc}/{y}` | No se puede montar un portal de festivos. El Docker self-host requiere licencia | Patrocinar o buscar alternativa |
| **Nominatim (OSMF)** | Geocoding | Free/no-key | — | UA o Referer identificable | `/search`, `/reverse` | **Máx. 1 req/s**, prohibido autocompletado y bulk, caché obligatoria. ODbL | Solo dev o volumen mínimo. En prod, Apple Maps Server API o self-host |
| **Overpass API** | POIs OSM | Free/no-key | — | UA recomendado | `POST /api/interpreter` | <10k req/día, <1 GB/día. Desaconsejado como backend de apps para usuarios finales | Jobs batch con caché. Self-host en prod |
| **Photon (komoot)** | Geocoding/autocompletado | Free/no-key, "fair use" | — | — | `/api/?q=`, `/reverse` | Throttling si el uso es extensivo, sin SLA | Autocompletado en dev. Self-host en prod |
| **Wikipedia REST (summary)** | Contexto de destino | Free/no-key | — | UA con contacto (obligatorio) | `/{lang}.wikipedia.org/api/rest_v1/page/summary/{title}` | 200 req/min con UA conforme y 10 req/min sin identificar. CC BY-SA 4.0. RESTBase se está deprecando por piezas | Fichas de destino con atribución |
| **Wikivoyage** | Guía de viaje | Free/no-key | — | Igual | `rest_v1/page/summary`, `w/api.php?action=parse` | CC BY-SA | Contenido de guía (secciones "Get in", "Get around"…) |
| **Wikimedia Commons** | Imágenes | Free/no-key | — | Igual | `w/api.php?action=query&prop=imageinfo&iiprop=url\|extmetadata` | Licencia por imagen (`LicenseShortName`, `Artist`, `AttributionRequired`) | Imágenes con atribución automática |
| **GOV.UK Content API** | Consejos de viaje y entrada | Free/no-key | — | — | `www.gov.uk/api/content/foreign-travel-advice/{slug}` | **10 req/s**. OGL v3.0 (uso comercial permitido con atribución) | Requisitos de entrada (punto de vista de pasaporte británico) |
| **US State Dept** | Avisos de viaje | Free/no-key | — | — | RSS `travel.state.gov/_res/rss/TAsTWs.xml`, JSON `cadataapi.state.gov/api/TravelAdvisories` | Dominio público (US Gov) | Nivel de riesgo 1–4 por país |
| **OurAirports** | Aeropuertos | Free (CSV) | — | — | `davidmegginson.github.io/ourairports-data/airports.csv` | **Dominio público**, se regenera a diario. "No apto para navegación" | Catálogo IATA/ICAO local |
| **Apple WeatherKit** | Clima | Apple Developer Program (de pago) | — | Swift: capability en el App ID. REST: JWT ES256 | `GET weatherkit.apple.com/api/v1/weather/{lang}/{lat}/{lon}?dataSets=` | 500k llamadas/mes incluidas, tramos de pago. Atribución obligatoria (marca Apple Weather + enlace legal) | **Clima en producción** (apto para uso comercial) |
| **MapKit (SwiftUI)** | Mapas en el cliente | Incluido en iOS | — | — | `MKDirections`, `MKLookAroundSceneRequest` | Transit **solo ETA** (sin indicaciones paso a paso). Look Around desde iOS 16 | Mapa, ETA a pie, en coche y en transporte público en la app |
| **Apple Maps Server API / MapKit JS** | Geocoding/ETA en servidor | Apple Developer Program | — | JWT (Maps ID + key) → `GET /v1/token` → access token | `/v1/geocode`, `/v1/search`, `/v1/searchAutocomplete`, `/v1/etas`, `/v1/directions` | **25.000 llamadas/día por equipo** (compartidas con MapKit JS). HTTP 429 si se superan | Sustituto de Nominatim y Photon en prod |
| **Playwright / Browser Use / Stagehand / OpenAI computer use** | Automatización de navegador | Open source (Apache-2.0/MIT) o API de pago | — | — | — | Los ToS de Google, Booking, Airbnb y Skyscanner prohíben automatizar | **Solo E2E de nuestra propia app** |

---

## 2. Vuelos

### 2.1 Duffel (recomendado) 📄✅

- **Acceso:** alta self-serve en el dashboard ("Sign up… in less than 1 minute", pricing pay-as-you-go). En **"Developer test mode"** se crean tokens `duffel_test_…` al instante. **Live mode** exige "activar la cuenta" (información de la empresa, por requisitos regulatorios y de partners financieros) y elegir cómo se cobra (Duffel Payments o balance). Los tokens live tienen otro prefijo.
- **Base URL:** `https://api.duffel.com`. Sin auth responde `401 missing_authorization_header` (✅ comprobado).
- **Headers obligatorios:**
  - `Authorization: Bearer <token>`
  - `Duffel-Version: v2`
  - `Accept: application/json`
  - `Content-Type: application/json` (en POST/PUT)
  - Recomendado: `Accept-Encoding: gzip` (las respuestas son grandes)
  - Opcionales: `x-client-correlation-id` y, para antifraude, `x-duffel-device-ip` y `x-duffel-device-user-agent`.
  - En la respuesta: guardar `x-request-id`.
- **Rate limit:** `429` con `type: rate_limit_error` y `code: rate_limit_exceeded`. Headers `ratelimit-limit` (ejemplo de la doc: 60), `ratelimit-remaining` y `ratelimit-reset` (fecha RFC 2616). El intervalo actual es de 60 s y "puede cambiar sin aviso".
- **Formato de error:** `{"errors":[{"type","code","title","message","documentation_url","source":{"field","pointer"}}],"meta":{"request_id","status"}}`.
- **Test mode:**
  - Aerolínea ficticia **Duffel Airways (`owner.iata_code = "ZZ"`)** con fare brands, servicios (maletas), seat maps, órdenes, cancelaciones y cambios.
  - Tarjetas de test de Duffel Payments: `4242 4242 4242 4242` (éxito), `4000 0000 0000 3220` (3DS2) y `4000 0000 0000 9995` (fondos insuficientes). Cualquier CVC y fecha futura.
  - Los sandboxes de aerolíneas reales pueden estar caídos.
- **Búsqueda:** `POST /air/offer_requests?return_offers=false&supplier_timeout=10000`. Otras opciones de query: `supplier_timeout` (2.000–60.000 ms, por defecto 20.000) y `view=offers|itineraries`.
  ```json
  {"data":{
    "slices":[{"origin":"MAD","destination":"NRT","departure_date":"2027-03-10",
               "departure_time":{"from":"09:00","to":"17:00"}}],
    "passengers":[{"type":"adult"},{"age":14}],
    "cabin_class":"economy","max_connections":1}}
  ```
  - Por pasajero se indica `type` **o** `age`, nunca los dos.
  - Opcionales: `private_fares`, `include_split_ticket` y `airline_credit_ids`.
  - La respuesta es `data.id = "orq_…"` más `offers[]` (si `return_offers=true`).
  - Con `return_offers=false`, las ofertas se listan con `GET /air/offers?offer_request_id=orq_…&sort=total_amount` (paginado por cursor).
- **Campos de la oferta:**
  - `id` ("off_…"), `total_amount` y `total_currency` (strings), `base_amount`, `tax_amount`, `total_emissions_kg`.
  - `expires_at`, `payment_requirements.{payment_required_by, price_guarantee_expires_at}`.
  - `owner.{iata_code,name}`.
  - `slices[].{origin.iata_code, destination.iata_code, duration (ISO-8601, p. ej. "PT02H26M"), segments[]}`.
  - `segments[].{departing_at, arriving_at, marketing_carrier.iata_code, marketing_carrier_flight_number, operating_carrier, duration, passengers[].{passenger_id, cabin_class, baggages[].{type,quantity}}}`.
  - `conditions.{refund_before_departure, change_before_departure}.{allowed, penalty_amount, penalty_currency}`.
- **Reservar:**
  1. `GET /air/offers/{id}` para refrescar el precio.
  2. `POST /air/orders` con `data.selected_offers=["off_…"]`, `payments=[{"type":"balance","currency":<total_currency>,"amount":<total_amount>}]` (solo un pago; `type` puede ser `balance` o `arc_bsp_cash`) y `passengers[].{id (el pas_… de la oferta), given_name, family_name, gender, title, born_on, email, phone_number, infant_passenger_id}`.
  3. La respuesta incluye `id` ("ord_…"), `booking_reference` (PNR), `total_amount` y `documents[].{type:"electronic_ticket", unique_identifier}`.
  4. Para tarjeta del cliente se usa Duffel Payments (`/payments/payment_intents`).
- **Duffel Links:** `POST /links/sessions` con `data.{reference, success_url, failure_url, abandonment_url, traveller_currency, markup_amount|markup_rate, logo_url, primary_color, flights.enabled, stays.enabled}`.
  - Devuelve una URL hospedada que caduca a las 24 h y es para un solo usuario.
  - Requisito: organización en un país soportado por Duffel Payments.
  - Al terminar, redirige a `success_url?order_id=…&reference=…`.
- **Duffel Stays:** hay que "Request access to Duffel Stays" (no es self-serve). Flujo: search (`rooms`, `location.geographic_coordinates{latitude,longitude}`, `radius` en km, `check_in_date`, `check_out_date`, `guests[]`) → fetch all rates (`search_result_id`) → quote (`rate_id`) → booking (`quote_id`, guests, email, phone).
- **Precio (pay-as-you-go):** $3/order, 1 % de "managed content", $2 por ancillary de pago, $0,005 por búsqueda por encima de un ratio de 1500:1 y 2 % de FX. **Implicación para TripLune:** la IA no debe lanzar búsquedas en Duffel sin control. Hay que cachear y deduplicar las offer requests (por ejemplo, buscar en Duffel solo cuando el usuario concreta las fechas).

### 2.2 Expedia Travel Redirect API 📄
- Productos: Lodging Listings (Expedia, Hotels.com, Vrbo) y Flight Listings (solo Expedia). Reserva siempre en la web de Expedia.
- **Estado: "we have paused all new API applications".**
- Auth: header `Key` + `Authorization: Basic base64(username:password)` (credenciales emitidas por Expedia) + `Partner-Transaction-Id`.
- Endpoints: `GET https://apim.expedia.com/flights/listings` y `/hotels/listings`. Sandbox `apim.sandbox.expedia.com`.
- ToS: el acceso es "for the sole purpose of procuring a booking on the Expedia website(s)".

### 2.3 Amadeus Self-Service: CERRADO 📄
- Febrero de 2026: Amadeus confirma el decommissioning y pausa los registros. **17-jul-2026:** keys self-service desactivadas, portal inaccesible y organización GitHub `amadeus4dev` archivada.
- Su comunicado oficial dice: "Enterprise Portal and Enterprise APIs remain fully available". Esas APIs Enterprise van con contrato, términos no públicos.
- Conclusión: **descartado** para TripLune sin contrato Enterprise.

### 2.4 Travelpayouts / Aviasales ⚠️ (el soporte está tras Cloudflare; dato tomado de resúmenes de búsqueda)
- **Data API:** self-serve al darse de alta en Travelpayouts y conectar el programa Aviasales. El token va en `X-Access-Token` o en `?token=` (sin token responde `401 Unauthorized`, ✅).
  - Endpoint principal: `GET https://api.travelpayouts.com/aviasales/v3/prices_for_dates?origin=MAD&destination=BCN&departure_at=2027-03&currency=eur&sorting=price&limit=30`.
  - Son los precios más baratos que encontraron usuarios de Aviasales en las últimas 48 h, es decir, un **precio indicativo, no reservable**.
  - Límite de `prices_for_dates`: 600 (los headers informan del cupo por minuto).
- **Flight Search API (tiempo real):** **≥50.000 MAU confirmados**. No cuentan proyecciones ni proyectos pre-lanzamiento. Límite de 100 req/h por IP de usuario. Prohíbe extraer resultados en bloque y combinarla con otras metabúsquedas.
- Rol: opcional, para "desde X €" con deeplink de afiliado.

### 2.5 Kiwi.com Tequila 📄
- Kiwi.com, 30-may-2024: "Any new partnerships on the Tequila platform will be on an invitation only basis." **No hay alta pública.**

### 2.6 Skyscanner 📄⚠️
- Su soporte de partners revisa solicitudes de "established businesses with a large audience (>100k monthly traffic)". Prohíbe cachear, revender o redistribuir datos.
- Sus ToS prohíben bots y spiders y Skyscanner se reserva "technical or legal action" contra el acceso automatizado.
- robots.txt (`User-agent: *`): `Disallow: /transport/*`, `/hotels/search*`, `/carhire/results/*`, `/g/*`, `/dataservices/*`.

### 2.7 Google Flights 📄✅
- **No existe una API pública.** QPX Express cerró el 10-abr-2018 (QPX Enterprise siguió solo para grandes clientes).
- **ToS de Google ("Don't abuse our services"):** prohíbe "using automated means to access content from any of our services in violation of the machine-readable instructions (for example, robots.txt files…)".
- **robots.txt (✅ descargado hoy)** para `User-agent: *`: `Disallow: /travel/flights/search`, `/travel/flights/s/`, `/travel/flights/booking`, `/travel/search`, `/travel/clk`, `/search`. **Automatizar búsquedas en Google Flights viola los ToS.**

---

## 3. Hoteles y alojamiento

### 3.1 LiteAPI / Nuitee Connect (recomendado para el MVP) 📄✅
- **Rebranding:** `docs.liteapi.travel` redirige con 301 a `docs.nuitee.com`. La API sigue en los dominios `liteapi.travel`. Además de hoteles ofrece vuelos (hay que pedir que se activen; su sandbox no refleja inventario real) y experiencias (bajo petición).
- **Acceso (FAQ oficial):**
  1. Crear una cuenta gratis en `connect.nuitee.com`.
  2. Copiar la **sandbox key** en Developer tools → API Keys.
  3. Probar el flujo search → prebook → book.
  4. **Añadir una tarjeta para desbloquear la production key.**
  - Sin aprobación comercial.
- **Auth:** `X-API-Key: <key>`. Sin key responde `401 {"error":{"code":401,"message":"unauthorized"}}` (✅).
- **Hosts:** búsqueda y datos en `https://api.liteapi.travel/v3.0`. Reserva en `https://book.liteapi.travel/v3.0`. Pago PCI directo en `https://pci-book.liteapi.travel` (hay que pedir que lo activen).
- **Rates:** `POST https://api.liteapi.travel/v3.0/hotels/rates`
  ```json
  {"cityName":"Kyoto","countryCode":"JP","checkin":"2027-04-01","checkout":"2027-04-03",
   "currency":"EUR","guestNationality":"ES","occupancies":[{"adults":2,"children":[]}],
   "timeout":6,"maxRatesPerHotel":1,"margin":10}
  ```
  - Ubicación, una de estas opciones: `hotelIds[]` · `cityName`+`countryCode` · `latitude`+`longitude`+`radius` (en metros) · `placeId` · `iataCode` · `aiSearch`.
  - Otros parámetros: `boardType`, `refundableRatesOnly`, `limit`, `offset`, `includeHotelData`, `sessionId`.
  - **Respuesta:**
    - `data[].hotelId`
    - `data[].roomTypes[].offerId`
    - `…rates[].name`, `boardName`, `boardType`
    - `…rates[].retailRate.total[].{amount,currency}`
    - `…rates[].cancellationPolicies.refundableTag` (`RFN`/`NRFN`)
    - `hotels[]` (nombre, fotos, dirección, rating), que solo se incluye en búsquedas por filtro o si se pasa `includeHotelData:true`.
- **Prebook:** `POST book.liteapi.travel/v3.0/rates/prebook {"offerId":"…","usePaymentSdk":false}` devuelve `prebookId`.
  - Puede tardar hasta 2 min.
  - Código `2001`: sin disponibilidad. Hay que volver a buscar y no reintentar el mismo `offerId`.
  - Código `4016`: timeout.
- **Book:** `POST …/rates/book` con `prebookId`, `holder{firstName,lastName,email}`, `guests[]` y `payment{method}`. En sandbox se usa `ACC_CREDIT_CARD` para simular sin cargo. Otros métodos: `TRANSACTION` (Payment SDK), `WALLET`, `CREDIT` y `CREDIT_CARD`.
- **Límites y negocio:**
  - Sandbox: 5 req/s. Producción: según el dashboard.
  - El margen se fija con `margin` (%), y `margin=0` devuelve tarifa neta.
  - Nuitee es merchant of record si se usa su SDK de pago o el whitelabel.
  - **No vender por debajo del SSP en público** (si no, usar un Closed User Group).
  - Las comisiones se pagan semanalmente tras el checkout del huésped.

### 3.2 Booking.com Demand API 📄
- Prerrequisitos oficiales: ser "**Managed Affiliate Partner**". Partner Centre "provided by your Booking.com Account Manager **after signing the agreed contract**". **No hay alta self-serve.**
- Auth: `Authorization: Bearer <api_key>` + `X-Affiliate-Id: <aid>`. Máximo 2 keys activas; se recomienda rotarlas a los 12 meses. Errores: 401 si la key no es válida, 403 si falta permiso para el endpoint.
- Sandbox: `https://demandapi-sandbox.booking.com/3.1/accommodations/search` (necesita credenciales de partner). Versiones 3.1 y 3.2 (con 3.2 beta para pilotos).
- ToS (booking.com/content/terms.html):
  - **A15.2** prohíbe usar "automated tools" para acceder al contenido o copiarlo "whether or not you have a commercial purpose", incluye "scrape/crawl" y "AI-powered assistants", y exige permiso escrito para reservar de forma automatizada.
  - **A15.3** permite bloquear software que "gather prices or other information".
  - **A18.3** permite pedir medidas cautelares.

### 3.3 Expedia Rapid 📄
- Hay que ser partner de Expedia: solicitud revisada "case by case". Tras la aprobación llega la API key. El go-live exige un site review con el business development manager y, hasta entonces, la key queda en "restricted development mode".
- Hosts: `https://test.ean.com` (las reservas de test no reservan ni cobran; requieren el header de test) y `https://api.ean.com`. Versión `/v3/`.
- Auth: `Authorization: EAN APIKey=<key>,Signature=<sha512(apiKey+sharedSecret+unixTs)>,timestamp=<unixTs>`.

### 3.4 Hotelbeds APItude 📄
- Self-registro con keys de evaluación (Hotel, Activities y Transfers por separado) en el dashboard. **Límite de 50 req/día** (403 al superarlo). Para subir de nivel hay que pasar al entorno de certificación desde el dashboard. Producción requiere contrato y certificación ⚠️.
- Auth: `Api-key: <key>` + `X-Signature: hex(sha256(apiKey + secret + unixTimestampSeconds))`. Host de test `https://api.test.hotelbeds.com` (comprobación: `GET /hotel-api/1.0/status`).

### 3.5 Airbnb 📄✅
- No hay API pública. La página de partners dice "At this time, we are not accepting new access requests for our API". Solo PMS y channel managers aprobados.
- **ToS §11.1:** "Do not use bots, crawlers, scrapers or other automated means to access or collect data", "Do not scrape…", "Do not… mirror or frame the Airbnb Platform".
- robots.txt (✅): `GPTBot`, `ClaudeBot`, `Applebot-Extended` y otros tienen `Disallow: /`. `User-agent: *` tiene `Disallow: /s/*/*` (resultados de búsqueda), `/rooms/*/photos|reviews|location…` y `/api/v3/…`.

---

## 4. Experiencias

### 4.1 Viator Partner API v2 📄 (spec OpenAPI 3.0.2 extraída de docs.viator.com, versión "2.0")
- **Niveles:**
  - **Basic-access Affiliate:** se obtiene automáticamente al crear la cuenta de afiliado. Key en Tools → Affiliate API → "Start your development", tras verificar el email. Es la misma key que se usa en vivo.
  - **Full-access Affiliate:** todos los endpoints no transaccionales. **Requiere autorización de Viator** y cumplir unas calificaciones mínimas.
  - **Full-access + Booking:** añade cart hold/book y cancelaciones. Requiere **certificación**, que se hace con logs de reservas en sandbox.
  - **Merchant:** todo.
- **Servidores:** prod `https://api.viator.com/partner` y sandbox `https://api.sandbox.viator.com/partner`.
- **Headers:**
  - `exp-api-key: <key>`
  - `Accept: application/json;version=2.0` (sin la versión responde **400**)
  - `Accept-Language: es` (o `en-US`, …)
  - `Content-Type: application/json` en POST
  - En sandbox, `exp-demo: false` simula productos de confirmación manual.
- **Matriz de acceso de Basic (spec):** ✅ `/products/search`, `/search/freetext`, `/products/{code}`, `/products/tags`, `/availability/schedules/{code}`, `/attractions/search`, `/attractions/{id}`, `/destinations`, `/locations/bulk`, `/exchange-rates`, `/bookings/modified-since`. ❌ `/availability/check`, `/products/bulk`, `/products/modified-since`, `/availability/schedules/bulk` y todo lo de booking.
- **`POST /products/search`:**
  ```json
  {"filtering":{"destination":"732","tags":[21972],"flags":["FREE_CANCELLATION"],
                "lowestPrice":5,"highestPrice":500,"startDate":"2027-04-01","endDate":"2027-04-03",
                "rating":{"from":3,"to":5},"durationInMinutes":{"from":20,"to":360},
                "confirmationType":"INSTANT","includeAutomaticTranslations":true},
   "sorting":{"sort":"TRAVELER_RATING","order":"DESCENDING"},
   "pagination":{"start":1,"count":20},"currency":"EUR"}
  ```
  - Obligatorios: `filtering.destination` (ID de destino Viator, sacado de `GET /destinations`) y `currency`. `pagination.start` empieza en 1.
  - **Respuesta:**
    - `totalCount`
    - `products[].productCode`, `title`, `description`
    - `images[].{isCover, variants[].{url,width,height}}`
    - `reviews.{totalReviews, combinedAverageRating}`
    - `duration.{fixedDurationInMinutes | variableDurationFromMinutes/ToMinutes}`
    - `pricing.{currency, summary.{fromPrice, fromPriceBeforeDiscount}}` (precio RRP, que **el afiliado debe respetar**)
    - `productUrl` (deeplink con atribución)
    - `destinations[].{ref,primary}`, `tags[]`, `flags[]`, `confirmationType`, `translationInfo`
- **`POST /search/freetext`** (Basic): `{searchTerm, searchTypes:[{searchType:"PRODUCTS",…}], currency, productFiltering, productSorting}`.
- **`POST /availability/check`** (Full): `{productCode, productOptionCode?, startTime?, travelDate, currency, paxMix:[{ageBand:"ADULT",numberOfTravelers:2}]}` devuelve `bookableItems[].{productOptionCode,startTime,available,lineItems,totalPrice}`.
- **Rate limiting:** cada endpoint tiene su cupo en una ventana móvil de 10 s, contado **por cuenta de partner** (no por key), y además hay un tope global por IP. Headers `RateLimit-Limit` (ejemplo: 150), `RateLimit-Remaining`, `RateLimit-Reset` y `Retry-After`. Un 429 sin headers `RateLimit-*` significa que se alcanzó el tope global y toca backoff exponencial.
- **Afiliado:** cookie de 30 días. Las tarjetas de producto deben mostrar título, imagen, descripción corta, rating, número de reviews y precio, y enlazar a la página de viator.com.

### 4.2 GetYourGuide Partner API 📄
- Spec pública (Apache-2.0) en `github.com/getyourguide/partner-api-spec`. Servidores: prod `https://api.getyourguide.com` y testing `https://api.gygtest.net`.
- Headers: `X-ACCESS-TOKEN` ("provided by GetYourGuide") y `Accept: application/json`. En cada GET van `currency` y `cnt_language`.
- Endpoints: `/1/tours`, `/1/tours/{id}`, `/1/tours/{id}/availability`, `/1/tours/{id}/options`, `/1/tours/{id}/price-breakdown`, `/1/categories`, `/1/reviews/tour/{id}`, `/1/carts`, `/1/bookings` y `/configuration/1`.
- Límite: **130 llamadas/min**. Si se supera, todas las llamadas quedan bloqueadas 5 min. GYG vigila el uso "excesivo en relación con las reservas".
- No hay un alta self-serve verificada para obtener el token: hay que pedirlo como partner o afiliado.

---

## 5. Tren y transporte terrestre

### 5.1 Transitous (MOTIS 2) ✅📄
- **Política (transitous.org/api):**
  - Solo para proyectos **open source y no comerciales**, ligeros y que cumplan la política. **"Commercial use: not allowed."**
  - Se permite probar prototipos ligeros antes de publicar el código.
  - Más de 720 req/24 h a `/plan`, `/one-to-many` o `/one-to-all` exige contactar antes.
  - Header `User-Agent` obligatorio con app, versión y contacto.
  - Atribución: enlazar la página de fuentes y cumplir las condiciones de cada feed y la atribución de OSM.
  - Best effort: el acceso puede cortarse en cualquier momento.
  - Staging: `https://staging.api.transitous.org/api/`.
- **Cobertura comprobada hoy (✅, consultas para viajar el 3-dic-2026, `/api/v5/plan`):**
  - Tokio → Kioto: のぞみ245号 (JR, HIGHSPEED_RAIL), 138 min.
  - Madrid Atocha → Barcelona Sants: AVE 03083 (RENFE), 205 min.
  - Berlín Hbf → Múnich: ICE 1005 (DB Fernverkehr), 289 min.
  - París Gare de Lyon → Lyon Part-Dieu: FR 6647 (Trenitalia), con `reservation: COMPULSORY`.
- **Endpoints (OpenAPI de MOTIS master, versión v6):** `/api/v6/plan` (v1–v6 responden 200), `/api/v1/geocode`, `/api/v1/reverse-geocode`, `/api/v6/stoptimes`, `/api/v6/trip`, `/api/v6/stop`, `/api/v1/one-to-many` y `/api/v6/one-to-all`. `/api/v5/geocode` da 404: geocode sigue en v1.
- **`GET /api/v5/plan`:**
  - Parámetros principales:
    - `fromPlace`, `toPlace`: "lat,lon" o un stopId
    - `time` (ISO-8601) y `arriveBy`
    - `numItineraries`, `maxItineraries`, `pageCursor`, `searchWindow`
    - `transitModes`, `directModes`, `maxTransfers`
    - `language`, `withFares`, `noCompulsoryReservation`, `detailedLegs`, `timeout`
  - Respuesta: `{from,to,direct[],itineraries[],nextPageCursor,previousPageCursor,debugOutput,requestParameters}`.
  - `itineraries[].{duration (s), startTime, endTime (UTC "Z"), transfers, legs[]}`.
  - `legs[]`:
    - `mode` (WALK, HIGHSPEED_RAIL, LONG_DISTANCE, REGIONAL_RAIL, SUBWAY, BUS…)
    - `from`/`to`: `{name, stopId, lat, lon, tz, departure/arrival, scheduledDeparture/Arrival}`
    - `startTime`, `endTime`, `realTime`, `headsign`, `agencyName`
    - `routeShortName`, `tripShortName`, `displayName` ("ICE 1005"), `routeLongName`, `routeType`, `tripId`
    - `reservation`, `cancelled`, `intermediateStops`
    - `legGeometry.{points (polyline codificada), precision, length}`: precisión **7 en v1 y 6 en v5 y posteriores**
  - Diferencia entre v1 y v5: en v1 `routeShortName` incluye el número ("FR 6647"). En v5 se separa en `routeShortName` "FR" y `tripShortName` "6647"; `displayName` sirve para mostrar en ambos.
- **Estrategia:** usar la API pública solo en desarrollo. Para producción comercial, desplegar nuestra propia instancia de MOTIS (open source) con feeds GTFS cuya licencia permita uso comercial (revisar feed a feed en `transitous.org/sources`).

### 5.2 Otros
- **Navitia:**
  - Token de registro. Las CGU hablan de acceso "free and open… commercial and non-commercial" con 0–5.000 req/mes gratis (500 de isócronas). Más volumen se negocia con Kisio/Hove ⚠️.
  - Cobertura muy centrada en Francia. Las autoridades de transporte entregan tokens por cobertura.
- **OSRM demo (`router.project-osrm.org`):** "Do not exceed 1 request per second", "reasonable, non-commercial use-cases", sin garantías.
- **Trainline Partner Solutions:** Global API B2B para TMC y OTA (Amadeus Cytric y Spotnana la usan). Sin docs públicas ni sandbox. Contacto comercial; integración de unas 12 semanas ⚠️.
- **Rail Europe:** solo B2B y comercial (no he podido verificar detalles hoy).
- **Rome2Rio:** propiedad de Omio. La doc de la API v1.4 está en `rome2rio.com/documentation/1-4/search/` y usa un parámetro `key`, pero no hay alta pública verificable y algunas páginas de doc devuelven 403/404. **No contar con ello.**
- **FlixBus:** programa de afiliados por email (con dominio y visitas mensuales) o por AWIN (cookie de 60 días). API, white label y metasearch solo para partners de distribución. Publica feeds GTFS, que se pueden usar en MOTIS si la licencia lo permite.

---

## 6. Fuentes gratuitas y sin clave (verificadas hoy)

> **User-Agent recomendado para todos:** `TripLune/0.1 (+https://<web-del-proyecto>; <email-de-contacto>)`. Wikimedia **respondió 429** a una petición de `extmetadata` cuyo UA no tenía email. Con UA y contacto respondió 200 (el límite es de 10 req/min sin identificar y 200 req/min identificado).

### 6.1 Open-Meteo ✅📄
- Forecast: `GET https://api.open-meteo.com/v1/forecast?latitude=35.68&longitude=139.69&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max,weather_code&current=temperature_2m,weather_code&timezone=auto&forecast_days=3`
- Geocoding: `GET https://geocoding-api.open-meteo.com/v1/search?name=Kyoto&count=2&language=es&format=json`
- **Términos:** el uso gratuito es **solo no comercial** (<10.000/día, 5.000/h, 600/min, 300.000/mes). Apps con suscripción o anuncios cuentan como comerciales.
- **Planes comerciales:** Standard 1M/mes, Professional 5M/mes y Enterprise 50M+/mes. Usan `https://customer-api.open-meteo.com/...&apikey=…` con la misma sintaxis. Una llamada con más de 10 variables o más de 2 semanas computa como varias.
- Licencia de los datos: CC BY 4.0 (atribución "Weather data by Open-Meteo.com").

### 6.2 Frankfurter ✅📄
- `api.frankfurter.app` redirige con 301 a `api.frankfurter.dev/v1/...`.
- **v1 (solo BCE):**
  - `GET https://api.frankfurter.dev/v1/latest?base=EUR&symbols=USD,JPY,GBP`
  - Serie temporal: `/v1/2026-11-01..2026-11-05?base=EUR&symbols=USD`
  - Divisas: `/v1/currencies`
  - v1 está "deprecated in favor of v2, but remains available indefinitely".
- **v2:**
  - `GET /v2/rates?base=EUR&quotes=USD,JPY`: tasa **mezclada** de más de 100 bancos centrales.
  - `&providers=ecb`: solo BCE.
  - `&expand=providers`: añade el desglose por proveedor.
  - `GET /v2/rate/EUR/JPY`: un solo par.
  - Admite `date`, `from`/`to` y `group=week|month`, y salida CSV o NDJSON.
- Sin key y sin cuotas (solo rate limiting anti-abuso). **Uso comercial permitido.** Sin SLA, aunque se puede autoalojar con Docker. Para auditoría, guardar la tasa, su fecha y la salida de `expand=providers`.

### 6.3 REST Countries ✅ (cambio importante)
- `restcountries.com/v3.1/...` redirige con 301 a un JSON con el error `countries.version_deprecated`: **v1–v4 se han retirado**.
- v5: `https://api.restcountries.com/countries/v5/codes.alpha_2/JP` con `Authorization: Bearer <key>`. Sin key responde `401 general.auth_key_missing`.
- Plan Free: 1.000 req/mes y 20 req/10 s. Personal: 50k/mes por $15.
- Recomendación: importar una vez (unos 250 países) a nuestra base de datos y refrescar de forma ocasional.

### 6.4 Nager.Date ✅📄
- `GET https://date.nager.at/api/v3/PublicHolidays/2026/JP` responde 200 (la home redirige a `nagerholidays.com`). La API nueva es `GET https://nagerholidays.com/api/v4/Holidays/JP/2026` (también 200).
- Respuesta v3: `[{date, localName, name, countryCode, fixed, global, counties, launchYear, types[]}]`. Respuesta v4: `[{date, name, countryCode, nationalHoliday, subdivisionCodes, holidayTypes[]}]`.
- **ToS:** gratis para proyectos privados o sin ánimo de lucro. **"For commercial purposes we require active sponsorship."** Prohibido montar un portal de festivos. Sin garantías.
- La librería es MIT, pero el self-host en Docker o NuGet requiere licence key.

### 6.5 OpenStreetMap: Nominatim, Overpass y Photon ✅📄
- **Nominatim:**
  - `GET https://nominatim.openstreetmap.org/search?q=…&format=jsonv2&limit=1&addressdetails=1&accept-language=es`
  - Política: **máx. 1 req/s** (scripts periódicos, 4/min). UA o Referer identificable obligatorio.
  - **Prohibido el autocompletado**, el bulk sistemático y revender resultados. Caché obligatoria. Atribución ODbL.
  - OSMF puede cortar el acceso en cualquier momento; los negocios cuyo uso principal sea el geocoding deben autoalojarlo.
- **Overpass:**
  - `POST https://overpass-api.de/api/interpreter` con `data=<QL>`.
  - Guía de uso: **<10.000 req/día y <1 GB/día**. Sistema de slots (429 si se excede, 504 por falta de recursos).
  - Se desaconseja "using the public servers as the backend for apps serving non-OSM users". Para eso: instancia propia.
- **Photon:** `GET https://photon.komoot.io/api/?q=…&limit=…&lang=en&lat=…&lon=…`, `/reverse?lat=&lon=`. Devuelve GeoJSON. "Extensive usage will be throttled", sin SLA. Para producción: autoalojar (open source).

### 6.6 Wikipedia, Wikivoyage y Commons ✅📄
- **Summary:** `GET https://{lang}.wikipedia.org/api/rest_v1/page/summary/{Title}`. Content-Type `…profile="https://www.mediawiki.org/wiki/Specs/Summary/1.5.0"` y `cache-control: s-maxage=1209600, max-age=300`. Funciona igual en `en.wikivoyage.org`.
- **Secciones de Wikivoyage:** `GET https://en.wikivoyage.org/w/api.php?action=parse&page=Kyoto&prop=sections&format=json&formatversion=2` devuelve Districts, Understand, Get in, Get around…
- **Commons:** `GET https://commons.wikimedia.org/w/api.php?action=query&titles=File:<name>&prop=imageinfo&iiprop=url|extmetadata|size|mime&iiurlwidth=800&iiextmetadatafilter=LicenseShortName|LicenseUrl|Artist|Credit|AttributionRequired|UsageTerms|ImageDescription&format=json&formatversion=2`.
- **Límites (nuevos en 2026):** sin identificar (solo IP), 10 req/min. Navegador o bot con UA conforme, 200 req/min. Concurrencia ≤3. 429 con `Retry-After`. Para alto volumen comercial: **Wikimedia Enterprise**.
- **RESTBase se está deprecando por partes** (`page/related` y `page/data-parsoid` ya están retirados). `page/summary` sigue activo hoy, pero conviene aislarlo detrás de un adapter.
- **Licencias:** el texto es CC BY-SA 4.0. Si la IA reescribe un extracto, el resultado es una obra derivada y debe llevar atribución y share-alike. Las imágenes tienen su propia licencia (`extmetadata`).

### 6.7 Avisos de viaje ✅📄
- **GOV.UK Content API:** `GET https://www.gov.uk/api/content/foreign-travel-advice/{slug}`. Índice de los 226 países: `GET https://www.gov.uk/api/content/foreign-travel-advice` (`links.children[].{api_url, base_path, details.country}`).
  - Sin auth. **10 req/s por cliente.** OGL v3.0, así que se permite el uso comercial con atribución ("Contains public sector information licensed under the Open Government Licence v3.0").
  - Ojo: el contenido está escrito para **pasaportes británicos**.
- **US State Dept:**
  - RSS `https://travel.state.gov/_res/rss/TAsTWs.xml`.
  - JSON `https://cadataapi.state.gov/api/TravelAdvisories`: 218 entradas `{Title, Link, Category[], Summary (HTML), id, Published, Updated}`.
  - El nivel se extrae del `Title` ("Japan - Level 1: Exercise Normal Precautions").
  - **`Category` usa códigos tipo FIPS 10-4 ("JA" = Japón, "AF" = Afganistán), no ISO.** Hay que mapearlos.
  - Dominio público.

### 6.8 OurAirports ✅📄
- CSV diarios: `https://davidmegginson.github.io/ourairports-data/{airports,airport-frequencies,runways,navaids,countries,regions}.csv`. `airports.csv` pesa unos 12,8 MB (Last-Modified: 2026-11-29).
- Columnas: `id, ident, type, name, latitude_deg, longitude_deg, elevation_ft, continent, iso_country, iso_region, municipality, scheduled_service, icao_code, iata_code, gps_code, local_code, home_link, wikipedia_link, keywords`.
- **Dominio público.** La atribución se agradece pero no es obligatoria. Sin garantía de exactitud.

---

## 7. Apple

### 7.1 WeatherKit 📄✅
- Incluido en el **Apple Developer Program** (de pago): **500.000 llamadas/mes**. Tramos extra: 1M por $49,99/mes, 2M por $99,99, 5M por $249,99… hasta 200M por $9.999,99. Solo el Account Holder puede suscribir. Las llamadas no usadas no se acumulan.
- **API Swift** (iOS 16+): activar la capability WeatherKit en el App ID (Certificates, Identifiers & Profiles → App Services) y en el target de Xcode. Uso: `WeatherService.shared.weather(for: CLLocation)`.
- **REST:**
  - Crear una **WeatherKit key** (.p8) y un **Service ID**.
  - Firmar un JWT con **ES256**. Header `{alg:"ES256", kid:<KeyID 10 chars>, id:"<TeamID>.<ServiceID>"}` y claims `{iss:<TeamID>, iat, exp, sub:<ServiceID>}`.
  - Enviar `Authorization: Bearer <JWT>`. Sin JWT responde 401 (✅).
  - Endpoint: `GET https://weatherkit.apple.com/api/v1/weather/{language}/{latitude}/{longitude}?dataSets=currentWeather,forecastDaily,forecastHourly,weatherAlerts&timezone=…&countryCode=…`. También `GET /api/v1/availability/{lat}/{lon}` y `GET /attribution/{language}`.
  - No distribuir nunca la clave privada: el JWT se firma en el backend.
- **Atribución obligatoria:** marca Apple Weather ("Weather") y enlace legal a las fuentes de datos (`/weatherkit/data-source-attribution/`).
  - Alertas: enlace a la página de detalle, nombre completo de la agencia emisora y texto sin modificar.
  - Datos transformados ("value-added"): atribuir a "Weather" e indicar que se han modificado.

### 7.2 MapKit para SwiftUI 📄
- `MKDirections`: indicaciones a pie y en coche. **`MKDirectionsTransportType.transit` "is only supported for estimating time of arrival"**: con `calculateETA()` sí; con `calculate()` no hay rutas paso a paso de transporte público.
- Look Around: `MKLookAroundSceneRequest` (iOS 16+, iPadOS 16, macOS 13, visionOS 1). MapKit puede devolver `loadingThrottled` si hay demasiadas peticiones.

### 7.3 Apple Maps Server API y MapKit JS 📄
- Auth: Maps ID y private key en la cuenta de desarrollador → JWT → `GET https://maps-api.apple.com/v1/token` → access token, que se usa como `Authorization: Bearer`.
- Endpoints: `/v1/geocode`, `/v1/reverseGeocode`, `/v1/search`, `/v1/searchAutocomplete`, `/v1/place/{id}`, `/v1/etas` (`origin`, `destinations`, `transportType`=Automobile|**Transit**|Walking|Cycling, `departureDate`/`arrivalDate`) y `/v1/directions` (mismos `transportType`).
- **Cuota:** "up to 25,000 service calls per day per team between Apple Maps Server API and MapKit JS". Al superarla, 429. Se puede solicitar más.
- Rol: geocoding y ETA en el servidor (incluido transit) en producción, en lugar de Nominatim o Photon.

---

## 8. Automatización de navegador y scraping

| Herramienta | Licencia / estado (verificado en GitHub hoy) | Notas |
|---|---|---|
| Playwright | Apache-2.0. v1.65.1 (13-nov-2026). Más de 100k estrellas | Estándar maduro para E2E |
| Browser Use | MIT. 1.0.9 (26-nov-2026). Más de 120k estrellas | Agente LLM sobre Playwright/CDP (Python) |
| Stagehand (Browserbase) | MIT. v3.7.4 (18-nov-2026) | Primitivas `act`/`extract`/`observe` (TypeScript) |
| OpenAI computer use | Herramienta integrada `computer` en la Responses API (la variante preview está deprecada ⚠️) | De pago por tokens. Loop de screenshots |

**Postura legal y de ToS (fuentes oficiales):**
- **Google:** prohíbe acceder de forma automatizada en contra de robots.txt, y robots.txt bloquea `/travel/flights/search`, `/travel/flights/s/` y `/travel/flights/booking`.
- **Booking.com:** A15.2 prohíbe las herramientas automatizadas, también los "AI-powered assistants", aunque no haya fin comercial. Las reservas automatizadas necesitan permiso escrito. Remedios por vía judicial (A18.3) fuera del arbitraje (A20.1(iv)).
- **Airbnb:** §11.1 prohíbe bots, crawlers y scrapers. robots.txt bloquea por completo a GPTBot y ClaudeBot.
- **Skyscanner:** prohíbe bots y spiders y se reserva acciones técnicas y legales. robots.txt bloquea `/transport/*`, `/hotels/search*` y `/g/*` para `*`.
- **Conclusión:** **no usar automatización de navegador contra terceros.** Usarla solo para tests E2E de nuestra app y del backend. Enviar a los usuarios a esas webs con un deeplink normal (o de afiliado) es legítimo.

---

## 9. Muestras de respuesta (capturadas el 2026-11-29)

**Open-Meteo forecast** (Tokio):
```json
{"latitude":35.7,"longitude":139.6875,"utc_offset_seconds":32400,"timezone":"Asia/Tokyo",
 "current_units":{"time":"iso8601","interval":"seconds","temperature_2m":"°C","weather_code":"wmo code"},
 "current":{"time":"2026-11-30T06:45","interval":900,"temperature_2m":3.9,"weather_code":1},
 "daily_units":{"time":"iso8601","temperature_2m_max":"°C","precipitation_probability_max":"%"},
 "daily":{"time":["2026-11-30","2026-12-01","2026-12-02"],"temperature_2m_max":[13.3,19.1,16.7],
          "temperature_2m_min":[3.9,6.1,8.9],"precipitation_probability_max":[0,0,29],"weather_code":[1,0,1]}}
```
**Open-Meteo geocoding** (`language=es`):
```json
{"results":[{"id":1857910,"name":"Kioto","latitude":35.02107,"longitude":135.75385,"feature_code":"PPLA",
  "country_code":"JP","timezone":"Asia/Tokyo","population":1463723,"country":"Japón","admin1":"Prefectura de Kioto"}]}
```
**Frankfurter v1 / v2:**
```json
{"amount":1.0,"base":"EUR","date":"2026-11-27","rates":{"GBP":0.83504,"JPY":174.81,"USD":1.0957}}
[{"date":"2026-11-30","base":"EUR","quote":"JPY","rate":174.89},{"date":"2026-11-30","base":"EUR","quote":"USD","rate":1.0969}]
{"date":"2026-11-30","base":"EUR","quote":"JPY","rate":174.88}            // /v2/rate/EUR/JPY
[{"date":"2026-11-27","base":"EUR","quote":"JPY","rate":174.81}]           // /v2/rates?...&providers=ecb
```
**Transitous `/api/v5/plan`** (París Gare de Lyon → Lyon Part-Dieu, recortado):
```json
{"from":{...},"to":{...},"direct":[],"nextPageCursor":"…","previousPageCursor":"…",
 "itineraries":[{"duration":7380,"startTime":"2026-12-03T08:25:00Z","endTime":"2026-12-03T10:28:00Z","transfers":0,
  "legs":[{"mode":"WALK","from":{"name":"START"},"to":{"name":"PARIS GARE DE LYON"}},
          {"mode":"HIGHSPEED_RAIL","startTime":"2026-12-03T08:30:00Z","endTime":"2026-12-03T10:26:00Z",
           "from":{"name":"PARIS GARE DE LYON","stopId":"it-trenitalia_870068600","lat":48.8436,"lon":2.3744,
                   "tz":"Europe/Paris","departure":"2026-12-03T08:30:00Z","scheduledDeparture":"2026-12-03T08:30:00Z"},
           "to":{"name":"LYON-PART-DIEU"},"headsign":"LYON PERRACHE","agencyName":"TRENITALIA",
           "routeShortName":"FR","tripShortName":"6647","displayName":"FR 6647","routeLongName":"Frecciarossa",
           "routeType":101,"realTime":false,"reservation":"COMPULSORY",
           "legGeometry":{"points":"<polyline>","precision":6,"length":…}},
          {"mode":"WALK"}]}]}
```
**Transitous `/api/v1/geocode?text=Paris Gare de Lyon`:**
```json
[{"type":"STOP","name":"Gare de Lyon","id":"fr-…_IDFM:73626","lat":48.84457,"lon":2.37514,"country":"FR",
  "tz":"Europe/Paris","modes":["REGIONAL_RAIL","SUBWAY","BUS"],"areas":[{"name":"Paris","adminLevel":8,…}],"score":-30.97},
 {"type":"PLACE","name":"Paris Gare-de-Lyon","id":"node/251774784",…}]
```
**Overpass** (`node["tourism"="museum"](around:500,41.4036,2.1744);out tags center 3;`):
```json
{"version":0.6,"generator":"Overpass API 0.7.62.11","osm3s":{"timestamp_osm_base":"2026-11-29T21:46:51Z",
 "copyright":"The data included in this document is from www.openstreetmap.org. The data is made available under ODbL."},
 "elements":[{"type":"node","id":4553142274,"lat":41.4031293,"lon":2.1742612,
   "tags":{"name":"Museu de la Sagrada Família","name:es":"Museo de la Sagrada Família","tourism":"museum","fee":"yes","website":"…"}}]}
```
**Nominatim `/search` (jsonv2):**
```json
[{"place_id":83613089,"licence":"Data © OpenStreetMap contributors, ODbL 1.0. http://osm.org/copyright",
  "osm_type":"relation","osm_id":9194723,"lat":"41.4035046","lon":"2.1744283","category":"amenity","type":"place_of_worship",
  "name":"Basílica de la Sagrada Familia","display_name":"…, Barcelona, …, España",
  "address":{"road":"Carrer de Mallorca","city":"Barcelona","postcode":"08013","country":"España","country_code":"es"},
  "boundingbox":["41.4030422","41.4039672","2.1735675","2.1749928"]}]
```
**Photon:**
```json
{"type":"FeatureCollection","features":[{"type":"Feature","geometry":{"type":"Point","coordinates":[135.7797,34.9675]},
 "properties":{"osm_type":"W","osm_id":96291583,"osm_key":"landuse","osm_value":"religious","name":"Fushimi Inari-taisha",
               "city":"Kyoto","country":"Japan","countrycode":"JP","postcode":"612-0882","extent":[…]}}]}
```
**Wikipedia summary** (`es.wikipedia.org/api/rest_v1/page/summary/Kioto`):
```json
{"type":"standard","title":"Kioto","displaytitle":"…","pageid":…,"wikibase_item":"Q34600","lang":"es",
 "description":"ciudad en la prefectura de Kyoto, Japón","extract":"Kioto es una ciudad de Japón…","extract_html":"<p>…</p>",
 "thumbnail":{"source":"https://thumb.wikimedia.org/…/330px-Kyoto_montage.jpg?…","width":330,"height":450},
 "originalimage":{"source":"https://upload.wikimedia.org/…/Kyoto_montage.jpg?…","width":1216,"height":1660},
 "coordinates":{"lat":35.01161111,"lon":135.76811111},
 "content_urls":{"desktop":{"page":"https://es.wikipedia.org/wiki/Kioto",…},"mobile":{…}},"timestamp":"2026-11-13T23:25:19Z"}
```
**Commons imageinfo + extmetadata** (`formatversion=2`):
```json
{"query":{"pages":[{"title":"File:Kyoto montage.jpg","imageinfo":[{
  "url":"https://upload.wikimedia.org/…/Kyoto_montage.jpg?…","thumburl":"https://thumb.wikimedia.org/…/960px-…","thumbwidth":800,
  "descriptionurl":"https://commons.wikimedia.org/wiki/File:Kyoto_montage.jpg","width":1216,"height":1660,"mime":"image/jpeg",
  "extmetadata":{"LicenseShortName":{"value":"CC BY-SA 3.0"},"LicenseUrl":{"value":"https://creativecommons.org/licenses/by-sa/3.0"},
    "Artist":{"value":"<ul><li><a …>…</a> by <a …>User:…</a></li>…</ul>"},"Credit":{"value":"<ul>…</ul>"},
    "AttributionRequired":{"value":"true"},"UsageTerms":{"value":"Creative Commons Attribution-Share Alike 3.0"},
    "ImageDescription":{"value":"From top left: To-ji, Gion Matsuri, …"},"Copyrighted":{"value":"True"}}}]}]}}
```
> Los `value` de `Artist` y `Credit` son **HTML**: hay que quitar las etiquetas antes de mostrarlos. Para pasar de un summary de Wikipedia a un archivo de Commons, se toma el nombre del fichero de `originalimage.source`.

**GOV.UK travel advice** (`/api/content/foreign-travel-advice/japan`, unos 95 KB):
```json
{"title":"Japan travel advice","base_path":"/foreign-travel-advice/japan","document_type":"travel_advice","schema_name":"travel_advice",
 "locale":"en","public_updated_at":"2026-08-28T16:22:35+01:00","updated_at":"2026-11-26T13:37:29+00:00",
 "details":{"country":{"name":"Japan","slug":"japan","synonyms":[]},"alert_status":[],
   "change_description":"Addition of information about flooding and heavy rain ('Safety and security' page).",
   "reviewed_at":"2026-08-28T15:22:35Z","updated_at":"2026-10-07T10:45:59Z","max_cache_time":10,
   "email_signup_link":"/foreign-travel-advice/japan/email-signup","change_history":[{"note":"…","public_timestamp":"…"}],
   "parts":[{"slug":"warnings-and-insurance","title":"Warnings and insurance","body":"<p>…</p>"},
            {"slug":"entry-requirements","title":"Entry requirements","body":"<p>…</p><h2 id=\"passport-validity-requirements\">…"},
            {"slug":"safety-and-security",…},{"slug":"regional-risks",…},{"slug":"health",…},{"slug":"getting-help",…}]},
 "links":{"parent":[…],"organisations":[…],"available_translations":[…],…}}
```
> **Estructura de "Entry requirements":** `details.parts[slug="entry-requirements"].body` es HTML con secciones `<h2 id=…>`. Para Japón son `passport-validity-requirements`, `dual-nationals`, `visa-requirements`, `vaccine-requirements`, `customs-rules`, "Taking food into Japan" y "Taking money into Japan". El parser debe dividir por `<h2>`, guardar el `id` como clave, conservar el HTML o texto de cada sección y almacenar `updated_at`/`public_updated_at` para invalidar la caché. `alert_status[]` contiene los avisos FCDO activos (vacío en Japón).

**US State Dept (`cadataapi.state.gov/api/TravelAdvisories`):**
```json
[{"Title":"Japan - Level 1: Exercise Normal Precautions","Link":"https://travel.state.gov/…/destination.jpn.html",
  "Category":["JA"],"Summary":"Exercise normal precaution<p>in <b>Japan.</b></p>…","id":"https://travel.state.gov/…",
  "Published":"2025-05-14T20:00:00-04:00","Updated":"2025-05-14T20:00:00-04:00"}]
```
**Nager.Date v3:**
```json
[{"date":"2026-01-01","localName":"元日","name":"New Year's Day","countryCode":"JP","fixed":false,"global":true,
  "counties":null,"launchYear":null,"types":["Public"]}]
```
**Duffel sin auth (forma de error):**
```json
{"errors":[{"documentation_url":"https://duffel.com/docs/api/overview/response-handling","title":"Missing authorization header",
  "type":"authentication_error","message":"The 'Authorization' header needs to be set and contain a valid API token.",
  "code":"missing_authorization_header"}],"meta":{"request_id":"…","status":401}}
```

---

## 10. Recomendaciones de arquitectura para el backend FastAPI

1. **Un adapter por proveedor** con una interfaz común: `FlightSearchProvider`, `HotelRatesProvider`, `ExperienceProvider`, `RoutingProvider`, `WeatherProvider`, `FxProvider` y `AdvisoryProvider`. Los proveedores con licencia no comercial (Open-Meteo free, Transitous, OSRM demo, Nager) se activan con un *feature flag* `ENV=dev` para que no lleguen a producción por accidente.
2. **Caché obligatoria**, con estos TTL orientativos:

   | Fuente | TTL | Nota |
   |---|---|---|
   | Frankfurter | 1–6 h | |
   | Open-Meteo / WeatherKit | 30–60 min | |
   | GOV.UK | 1 h | `max_cache_time`=10 s es para su propio CDN |
   | State Dept | 6 h | |
   | Wikipedia | 24 h–14 días | Su CDN usa `s-maxage` de 14 días |
   | Commons metadata | 30 días | |
   | Nominatim / Overpass | Persistente | |
   | OurAirports / REST Countries | Ingesta diaria o semanal | |

3. **Cliente HTTP único** (httpx) con UA `TripLune/<ver> (+url; email)`, backoff exponencial, respeto de `Retry-After` y `RateLimit-*` y límites de concurrencia por host (Wikimedia ≤3, Nominatim 1 req/s).
4. **Atribuciones en la UI:** "© OpenStreetMap contributors" (ODbL), "Weather data by Open-Meteo.com" (CC BY 4.0) o la marca Apple Weather más su enlace, CC BY-SA con enlace a la página para Wikipedia y Wikivoyage, autor y licencia por imagen de Commons, OGL v3 para GOV.UK y la página de fuentes de Transitous.
5. **Costes de Duffel:** limitar las offer requests generadas por la IA. Hay un cargo de $0,005 por búsqueda por encima del ratio 1500:1, así que conviene deduplicar por (ruta, fechas, pasajeros, cabina) y usar `return_offers=false` con paginación.
6. **Secretos:** las keys de Duffel, LiteAPI, Viator y Apple (.p8) viven solo en el backend. Nunca en la app iOS.

## 11. Qué se puede hacer HOY sin ninguna credencial

- **Funciona hoy con uso comercial permitido:** Frankfurter, GOV.UK Content API, US State Dept (RSS/JSON), OurAirports (CSV), Wikipedia, Wikivoyage y Commons (con UA y contacto, CC BY-SA) y datos OSM (ODbL) a bajo volumen. Nominatim y Overpass tienen sus límites estrictos y no deben usarse como backend de producción.
- **Funciona hoy, pero solo no comercial o en desarrollo:** Open-Meteo (forecast y geocoding), Transitous (plan y geocode), OSRM demo, Photon (fair use) y Nager.Date (el uso comercial exige patrocinio).
- **Requieren un alta self-serve (la tiene que hacer una persona del equipo, no se ha hecho):**
  - Duffel: test mode inmediato.
  - LiteAPI / Nuitee: sandbox inmediato.
  - Viator: Basic affiliate.
  - Hotelbeds: evaluación, 50 req/día.
  - Travelpayouts: Data API.
  - REST Countries v5: Free.
  - Navitia: token.
  - Apple Developer Program (de pago): WeatherKit y Maps Server API.
- **Requieren aprobación comercial:** Booking.com Demand, Expedia Rapid, Expedia Travel Redirect (pausado), Duffel Stays, Viator Full/Booking, GetYourGuide, Skyscanner, Trainline, Rail Europe, FlixBus API y Amadeus Enterprise.
- **No disponibles:** Amadeus Self-Service (cerrado), Kiwi Tequila (solo invitación), Google Flights API (no existe) y API pública de Airbnb (no existe).

---

## 12. Fuentes principales

- **Duffel:**
  - https://duffel.com/docs/api/v2/offer-requests/create-offer-request
  - https://duffel.com/docs/api/overview/making-requests
  - https://duffel.com/docs/api/overview/test-mode
  - https://duffel.com/docs/api/overview/errors
  - https://duffel.com/pricing
  - https://duffel.com/docs/guides/duffel-links
  - https://duffel.com/docs/guides/getting-started-with-stays
  - https://duffel.com/docs/guides/quick-start
- **Amadeus:**
  - https://amadeus.com/en/industry-messaging/statement-regarding-amadeus-for-developers-portal
  - https://skift.com/2026/09/03/amadeus-brings-travel-tech-into-claude/
  - https://github.com/amadeus4dev
- **Kiwi:** https://media.kiwi.com/articles-and-interviews/better-for-business-kiwi-com-takes-a-new-approach-to-partnerships/
- **Expedia:**
  - https://developers.expediagroup.com/travel-redirect-api/api
  - https://developers.expediagroup.com/travel-redirect-api/api/integration-guide/authentication-and-authorization
  - https://developers.expediagroup.com/rapid/setup
  - https://partner.expediagroup.com/en-us/join-us/rapid-api
- **Skyscanner:**
  - https://skyscannerpartnersupport.zendesk.com/hc/en-us/articles/10881149122717-What-is-the-acceptance-criteria-for-the-Travel-API
  - https://www.skyscanner.com/terms-of-service
- **Travelpayouts:**
  - https://support.travelpayouts.com/hc/en-us/articles/203956163
  - https://support.travelpayouts.com/hc/en-us/articles/4402565416594
  - https://support.travelpayouts.com/hc/en-us/articles/30565016140434
- **Google:**
  - https://policies.google.com/terms
  - https://www.google.com/robots.txt
  - https://www.pymnts.com/news/2017/google-ends-flight-api-airfare-data-search/
- **Booking.com:**
  - https://developers.booking.com/demand/docs/getting-started/prerequisites
  - https://developers.booking.com/demand/docs/development-guide/authentication
  - https://www.booking.com/content/terms.html
  - https://www.booking.com/robots.txt
- **LiteAPI / Nuitee:**
  - https://docs.nuitee.com/docs/faq.md
  - https://docs.nuitee.com/docs/getting-a-sandbox-key.md
  - https://docs.nuitee.com/reference/post_hotels-rates
  - https://docs.nuitee.com/docs/revenue-management-and-commission.md
- **Hotelbeds:** https://developer.hotelbeds.com/documentation/getting-started/
- **Airbnb:**
  - https://www.airbnb.com/help/article/2908
  - https://www.airbnb.com/robots.txt
- **Viator:**
  - https://docs.viator.com/partner-api/technical/
  - https://partnerresources.viator.com/travel-commerce/affiliate/basic-access/golden-path/
  - https://partnerresources.viator.com/travel-commerce/certification/
- **GetYourGuide:**
  - https://github.com/getyourguide/partner-api-spec
  - https://github.com/getyourguide/partner-api-spec/wiki/Getting-started
- **Transitous / MOTIS:**
  - https://transitous.org/api/
  - https://transitous.org/sources/
  - https://raw.githubusercontent.com/motis-project/motis/master/openapi.yaml
- **Ground transport:**
  - https://github.com/Project-OSRM/osrm-backend/wiki/Demo-server
  - https://doc.navitia.io
  - https://tps.thetrainline.com/
  - https://www.flixbus.com/company/partners/affiliate-partners
- **Fuentes gratuitas:**
  - https://open-meteo.com/en/terms
  - https://open-meteo.com/en/pricing
  - https://frankfurter.dev/
  - https://restcountries.com/docs/countries/legacy-api-deprecation
  - https://restcountries.com/plans
  - https://nagerholidays.com/legal/termsofservice
  - https://github.com/nager/Nager.Date
- **OSM:**
  - https://operations.osmfoundation.org/policies/nominatim/
  - https://dev.overpass-api.de/overpass-doc/en/preface/commons.html
  - https://photon.komoot.io/
- **Wikimedia:**
  - https://www.mediawiki.org/wiki/Wikimedia_APIs/Rate_limits
  - https://foundation.wikimedia.org/wiki/Policy:Wikimedia_Foundation_User-Agent_Policy
  - https://www.mediawiki.org/wiki/RESTBase/deprecation
- **Avisos de viaje:**
  - https://content-api.publishing.service.gov.uk/reference.html
  - https://travel.state.gov/_res/rss/TAsTWs.xml
- **OurAirports:**
  - https://ourairports.com/data/
  - https://github.com/davidmegginson/ourairports-data
- **Apple:**
  - https://developer.apple.com/weatherkit/get-started/
  - https://developer.apple.com/documentation/weatherkitrestapi/request-authentication-for-weatherkit-rest-api
  - https://developer.apple.com/documentation/applemapsserverapi
  - https://developer.apple.com/documentation/mapkit/mkdirectionstransporttype/transit
- **Automatización:**
  - https://github.com/microsoft/playwright
  - https://github.com/browser-use/browser-use
  - https://github.com/browserbase/stagehand
  - https://developers.openai.com/api/docs/guides/tools-computer-use
