# Configuración de proveedores e IA

> **Atajo:** `scripts/setup_keys.sh` te guía por Duffel, LiteAPI, Viator, OpenAI, APNs y el entorno «live» de
> GitHub: abre cada web, comprueba cada clave con el proveedor y la guarda en `backend/.env` sin mostrarla.

Todas las credenciales van en `backend/.env` (ignorado por Git; plantilla en `backend/.env.example`) o en el gestor de
secretos del entorno de producción. Cada adaptador informa «not configured» cuando falta su clave y la app lo muestra;
nada falla en cascada. Comprueba el estado con `GET /v1/providers` (requiere sesión).

## 1. Estado de cada integración

| Proveedor | Uso en TripLune | Acceso | Estado en este repo |
|---|---|---|---|
| **Open-Meteo** | Previsión 16 días + climatología histórica | Libre (no comercial); clave para producción | ✅ Implementado y **probado en vivo** |
| **Frankfurter (BCE)** | Tipos de cambio | Libre | ✅ Probado en vivo |
| **Open-Meteo Geocoding / Photon / Nominatim** | Ciudades (zona horaria, población), direcciones, inversa | Libre con límites | ✅ Probado en vivo |
| **Wikipedia / Wikimedia Commons** | Guías, fotos reales con autor y licencia, lugares notables (geosearch + páginas vistas) | Libre con atribución | ✅ Probado en vivo |
| **Overpass (OpenStreetMap)** | POI con horarios, alojamientos sin precio, restaurantes | Libre; las instancias públicas piden autoalojar para uso automatizado | ✅ Implementado; instancias públicas saturadas durante las pruebas → cortacircuitos + fallback a Wikipedia |
| **Transitous (MOTIS)** | Trenes/buses/ferris reales (Eurostar, TGV, Shinkansen, AVE…) | Libre, **no comercial** | ✅ Probado en vivo (Londres→París, Tokio→Kioto) |
| **GOV.UK Content API** | Consejos oficiales (requisitos de entrada, seguridad) | Libre, OGL v3 | ✅ Probado en vivo |
| **OurAirports** | Aeropuertos (empaquetado) | Dominio público | ✅ |
| **Xotelo (tarifas de Tripadvisor)** | **Hoteles con precio real** por web de reservas (Booking.com, Agoda, Trip.com, Expedia, web del hotel…), disponibilidad y calendario de precios | Sin clave; sin SLA en los endpoints gratuitos (plan de pago en RapidAPI) | ✅ Implementado y **probado en vivo** (Lisboa: 12 hoteles con 3–4 webs cada uno; investigación real con presupuesto de alojamiento) |
| **Ignav** | **Vuelos con tarifa en vivo** (aerolíneas y agencias), fechas más baratas, dónde comprar cada itinerario | Clave self-serve gratuita (1.000 peticiones) | ✅ **Probado en vivo** (08-12-2026, con tu clave): tarifas, total del grupo, vendedores y enlace directo a la aerolínea |
| **«Ver precios en vivo» en la app** | Precios de **cualquier web** (Google Flights, Skyscanner, Booking.com, Airbnb, GetYourGuide, Trainline…) que el usuario abre dentro de TripLune | Sin clave: lee lo que el usuario ve en pantalla | ✅ Implementado; **probado con páginas sintéticas** en el simulador (no se ha automatizado ninguna web real). Pruébalo tú en webs reales |
| **Duffel** | Re-precio y reserva (modo test) | Clave self-serve | ✅ **Reserva de prueba verificada** (23-12-2026, con tu token test). En modo test los precios **no son reales**: se muestran como «Precio de prueba» y nunca cuentan en el presupuesto |
| **Viator Partner API** | Experiencias con precio «desde»; disponibilidad | Afiliado (Basic self-serve; Full requiere aprobación) | ⚠️ Implementado; sin probar en vivo (falta clave) |
| **LiteAPI** | Hoteles: prebook, reserva y cancelación | Sandbox self-serve | ✅ **Reserva simulada y cancelación verificadas** (23-12-2026, con tu clave sandbox). Precios de sandbox **no reales**; para precios reales hace falta clave de producción |
| **Booking.com Demand API** | Alojamiento | Requiere aprobación comercial | 🔒 Contrato preparado, desactivado |
| **GetYourGuide Partner API** | Experiencias | Requiere aprobación | 🔒 Enlace de búsqueda mientras tanto |
| **Google Flights / Airbnb / Skyscanner / Booking.com web** | — | Sin API pública; sus términos prohíben automatizar | 🚫 El servidor nunca las consulta. El usuario las abre dentro de la app y TripLune lee los precios que ya tiene en pantalla (ver §2.1) |
| **Amadeus Self-Service** | — | Cerrado el 17-07-2026 | 🚫 |
| **OpenAI Responses API** | Orquestador | Clave de la app o del usuario | ✅ **Probado en vivo** (23-12-2026, con tu clave): el viaje a Suiza en modo gestionado por 0,0006 $ |
| **Sign in with ChatGPT** | Uso del plan ChatGPT del usuario | Open-source/local: autoservicio; comercial: lista de espera | ⚠️ Implementado en el dispositivo como *preview*; sin probar extremo a extremo (requiere cuenta ChatGPT y no está documentado para iOS) |
| **APNs** | Notificaciones push del servidor | Clave .p8 del programa de desarrolladores | ⚠️ Clave aceptada solo en desarrollo; TestFlight necesita una «Sandbox & Production». Las notificaciones locales del itinerario funcionan sin servidor |

## 2. Precios reales: cómo los obtiene TripLune

| Categoría | 1.ª fuente (automática) | 2.ª fuente | Siempre disponible |
|---|---|---|---|
| Hoteles | **Xotelo** (sin clave): tarifa por web de reservas para las fechas y personas | LiteAPI (clave sandbox) | «Ver precios en vivo» en Booking.com, Airbnb, Google Hotels… |
| Vuelos | **Ignav** (clave gratuita) | Duffel (token de prueba) | «Ver precios en vivo» en Google Flights, Skyscanner, KAYAK… |
| Experiencias | Viator (clave de afiliado) | — | «Ver precios en vivo» en GetYourGuide, Viator… |
| Trenes | Horarios reales de Transitous | — | «Ver precios en vivo» en Trainline, Omio, operadores |

Niveles de verificación que ve el usuario: **Precio en vivo** (API, ≤ 30 min), **Visto en la web** (leído de la página
que abrió el usuario, con la hora; ≤ 60 min), **Precio reciente** (caché/tarifa no verificada), **Estimación** y
**Consultar en la web** (enlace). Antes de pagar siempre se vuelve a comprobar (`checkout/prepare`): hoteles de Xotelo
vuelven a leer las tarifas; vuelos de Ignav piden los vendedores actuales (`booking-links`) y llevan al más barato.

### 2.1 «Ver precios en vivo» (navegador dentro de la app)

- El usuario pulsa «Precios en vivo en Booking.com» (o cualquier web de la lista): la web se abre **dentro de TripLune**
  con sus fechas y personas. Cuando aparecen los resultados (o al pulsar «Leer precios»), un script en un mundo
  JavaScript aislado lee **sólo las tarjetas de resultados que contienen un precio** (texto, etiqueta de accesibilidad,
  enlace, imagen y precios tachados). Ignora cabeceras, menús de cuenta, diálogos y formularios.
- `POST /v1/captures` las interpreta con patrones deterministas (nunca como instrucciones), quita parámetros de sesión o
  seguimiento de los enlaces y guarda ofertas `observed` con la hora. Se comparan, puntúan y se añaden al viaje como las
  demás. La compra se hace en la web del proveedor; TripLune nunca paga ni reserva por ti.
- Qué **no** hace: no consulta webs desde el servidor ni en segundo plano, no hace clic ni rellena formularios, no
  intenta saltarse CAPTCHAs, muros de inicio de sesión ni bloqueos (si aparecen, el usuario los resuelve como en Safari).
- Revisión legal recomendada antes de publicar: algunas condiciones de uso prohíben extraer datos de forma automatizada.
  Aquí la lectura la inicia el usuario, en su dispositivo, sobre la página que está viendo; aun así conviene que un
  abogado lo valide para cada web destacada y, si alguna lo prohíbe expresamente, quitarla de la lista (`SITES` en
  `backend/app/services/capture.py`).

### 2.2 Hoteles — Xotelo

- Sin configuración: `TRIPLUNE_XOTELO_ENABLED=true` por defecto (`false` para desactivarlo).
- Flujo: ciudad → artículo de Wikipedia → elemento de Wikidata → ID de Tripadvisor (P3134) → hoteles cercanos → tarifas
  por web para las fechas y personas (habitaciones = ⌈adultos/2⌉). Precio total = tarifa por noche × noches ×
  habitaciones; los impuestos pueden ir aparte (se indica). Lista vacía = sin disponibilidad para ese grupo.
- Cobertura: ciudades con ID de Tripadvisor en Wikidata (la mayoría de destinos grandes; Banff, Hallstatt o Reikiavik no
  lo tienen → se usan LiteAPI y «Ver precios en vivo»).
- Producción: los endpoints gratuitos no tienen SLA; hay plan de pago en RapidAPI («Xotelo Hotel Prices»).

### 2.3 Vuelos — Ignav

1. Crea una clave gratuita en https://ignav.com (1.000 peticiones, sin tarjeta). **Tienes que crearla tú.**
2. `TRIPLUNE_IGNAV_API_KEY=...` en `backend/.env` y reinicia la API.
3. Verifica: `cd backend && uv run pytest -m live -k ignav` (el test se salta sin clave).
4. Cada búsqueda gasta una petición; las búsquedas idénticas se reutilizan 15 minutos. Si se agota el cupo (HTTP 402),
   los vuelos salen como «desconocido» con aviso, nunca con un precio inventado.
5. Comprobado en vivo: el precio que devuelve es el **total para todas las personas** de la búsqueda (no por persona);
   la app lo muestra así y calcula el «por persona» aparte. Las horas vienen en hora local de cada aeropuerto.

## 3. Vuelos — Duffel

1. Crea una cuenta en https://app.duffel.com y copia el **test token** (`duffel_test_…`).
2. `TRIPLUNE_DUFFEL_ACCESS_TOKEN=duffel_test_…` y reinicia la API.
3. Verifica: `cd backend && uv run python -c "import asyncio,datetime as d;from app.providers import duffel;print(asyncio.run(duffel.search(origin='LHR',destination='FCO',depart=d.date.today()+d.timedelta(days=45),return_date=None,adults=1))[:1])"`
4. Reservas dentro de la app sólo en modo test (saldo de prueba). En producción hacen falta Duffel Payments y acuerdo
   comercial; el código bloquea pedidos con tokens *live* (`duffel.create_order`).
5. Alertas de precio: se activan solas cuando Duffel está configurado (cron diario del worker, 07:30).

## 4. Alojamiento — LiteAPI (sandbox) y Booking.com

- LiteAPI: regístrate en https://dashboard.liteapi.travel, copia la clave sandbox → `TRIPLUNE_LITEAPI_KEY`.
- Booking.com Demand API: solicita acceso de afiliado; al aprobarse, `TRIPLUNE_BOOKING_DEMAND_TOKEN` y
  `TRIPLUNE_BOOKING_DEMAND_AFFILIATE_ID`. El adaptador (`app/providers/stays.py`) sigue el contrato publicado y está
  bloqueado hasta verificarlo contra su sandbox.

## 5. Experiencias — Viator

- Alta de afiliado en https://partnerresources.viator.com → clave API → `TRIPLUNE_VIATOR_API_KEY`
  (base sandbox por defecto; producción: `TRIPLUNE_VIATOR_BASE_URL=https://api.viator.com/partner`).
- Con acceso *Basic* la comprobación de disponibilidad usa `availability/schedules` (precio «desde»); con *Full*,
  `availability/check` (precio en vivo). El adaptador elige automáticamente.

## 6. Datos abiertos en producción

| Servicio | Qué hacer para uso comercial |
|---|---|
| Open-Meteo | Plan de pago → `TRIPLUNE_OPEN_METEO_API_KEY` (usa `customer-api.open-meteo.com`). Alternativa en iOS: WeatherKit (requiere activar la capacidad en el App ID). |
| Transitous | Desplegar MOTIS propio con feeds GTFS/NeTEx con licencia y apuntar `TRIPLUNE_TRANSITOUS_BASE_URL`. |
| Overpass / Nominatim / Photon | Instancias propias (Docker) y cambiar `TRIPLUNE_OVERPASS_URLS`, `TRIPLUNE_NOMINATIM_BASE_URL`, `TRIPLUNE_PHOTON_BASE_URL`. |
| Wikimedia | Mantener `TRIPLUNE_CONTACT_URL` con un contacto real (su política lo exige) y la atribución visible (ya implementada). |

## 7. IA — OpenAI

### 7.1 Modos disponibles en la app (Perfil → Conexión de IA)

| Modo | Dónde corre el bucle | Quién paga | Notas |
|---|---|---|---|
| **Manual (sin IA)** | Backend, intérprete por reglas ES/EN | — | Planificación, búsqueda, replanificación por lluvia y optimización funcionan igual con reglas. |
| **TripLune AI** | Backend | La app (`TRIPLUNE_OPENAI_API_KEY`) | Presupuesto mensual por usuario `TRIPLUNE_AI_MONTHLY_BUDGET_USD_PER_USER`. |
| **Tu clave de OpenAI** | Backend | El usuario | La clave se guarda cifrada (Fernet) y en el Keychain del iPhone; se puede borrar en cualquier momento. |
| **Sign in with ChatGPT** (preview) | iPhone | Plan ChatGPT del usuario | El token nunca sale del dispositivo. Ver 7.3. |

### 7.2 Clave de la app

```bash
TRIPLUNE_OPENAI_API_KEY=sk-...
TRIPLUNE_OPENAI_MODEL_FAST=gpt-6-luna      # orquestación (barato y rápido)
TRIPLUNE_OPENAI_MODEL_SMART=gpt-6.2-sol    # reservado para tareas complejas
```

Verificación real (pendiente de ejecutar con una clave): `cd backend && uv run python scripts/verify_openai.py`
hace una llamada con herramientas y esquema estricto y muestra el coste.

### 7.3 Sign in with ChatGPT

Según la documentación oficial (ver `OPENAI_INTEGRATION_RESEARCH.md`):

- **Proyecto personal / open-source que corre en el dispositivo o autoalojado**: autoservicio mediante registro
  dinámico (`dynamic_agent_client`), PKCE S256 y redirección *loopback* `http://127.0.0.1:<puerto>/auth/callback`.
  TripLune sirve ese callback con un `NWListener` dentro de la app mientras `ASWebAuthenticationSession` muestra el
  login. **Esto no está documentado oficialmente para iOS**, por eso se marca como *preview*.
- **App comercial en la App Store**: no es autoservicio. Hay que pedir acceso en
  https://openai.com/form/sign-in-with-chatgpt-interest/ y cumplir sus requisitos de UI («Using ChatGPT plan»,
  enlace «Manage usage»). Mientras tanto, usar «TripLune AI» o «Tu clave».
- Limitaciones del token compartido: sólo `POST /v1/responses` con `stream:true`, `store:false`, sin
  `previous_response_id`, herramientas en *namespace*; sin búsqueda de archivos, imágenes ni audio.
- Nunca se piden contraseñas de ChatGPT ni se usan cookies o tokens extraídos.
- Apple 4.8: Sign in with Apple se ofrece junto a cualquier login de terceros (ya implementado).

## 8. Push (APNs) y correo entrante

- APNs: crea una clave .p8 en developer.apple.com → `TRIPLUNE_APNS_KEY_ID`, `TRIPLUNE_APNS_TEAM_ID`,
  `TRIPLUNE_APNS_PRIVATE_KEY` (contenido PEM). Sin ellos, las notificaciones quedan en la bandeja de la app.
- Correo reenviado: configura un proveedor de correo entrante (p. ej. un webhook de tu MX) que haga POST a
  `/v1/inbound-email` con cabecera `X-TripLune-Signature: $TRIPLUNE_INBOUND_WEBHOOK_SECRET` y el JSON
  `{to, subject, text, html}`. La dirección por usuario es `trips+<user_id>@<dominio>`.
