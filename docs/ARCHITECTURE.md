# TripLune — Arquitectura técnica

> Estado: noviembre 2026. Este documento describe el sistema tal como está implementado en el repositorio.
> Las decisiones se basan en `COMPETITOR_RESEARCH.md`, `INTEGRATIONS_RESEARCH.md` y `OPENAI_INTEGRATION_RESEARCH.md`.

## 1. Visión general

```
┌──────────────────────── iPhone (SwiftUI, iOS 26+) ────────────────────────┐
│  Features (Home, Explore, Trips, Assistant, Bookings, Today, Money,       │
│  Memories, Social, Profile)  ──  Design System (Lune)                     │
│        │                                                                  │
│  SwiftData (offline-first, App Group)  ◀──▶  SyncEngine (merge por campo) │
│  Servicios: MapKit (búsqueda, rutas, ETA), Vision (OCR), Speech,          │
│  Translation, EventKit, PhotoKit, AVFoundation (vídeo), ActivityKit,      │
│  WidgetKit, Keychain, notificaciones locales                              │
│        │                         │ (modo «Sign in with ChatGPT», preview) │
└────────┼─────────────────────────┼────────────────────────────────────────┘
         │ HTTPS + SSE             │ Responses API con token compartido
         ▼                         ▼
┌──────────────── Backend (Python 3.12, FastAPI) ───────────────┐   ┌────────────┐
│ API /v1 (auth, trips, sync, collab, bookings, data, tools)    │   │  OpenAI    │
│ Orquestador IA ──▶ herramientas tipadas ──▶ servicios         │──▶│ Responses  │
│ Pipeline de investigación autónoma (paralelo)                 │   └────────────┘
│ Adaptadores de proveedores (APIs oficiales + datos abiertos)  │
│ Jobs asíncronos (inline o arq/Redis) + eventos persistidos    │
│ PostgreSQL (estado), Redis (caché, cola), almacenamiento docs │
└───────────────────────────────────────────────────────────────┘
```

Principios:

1. **Offline-first en el móvil.** Todo lo organizativo (viajes, itinerario, documentos, gastos, recuerdos) vive en
   SwiftData y funciona sin red ni servidor. El backend añade IA, búsqueda, colaboración, importación y sincronización.
2. **Los datos comerciales nunca los escribe el modelo.** Precios, disponibilidad y horarios proceden de adaptadores;
   el modelo sólo puede *referenciar* artefactos producidos por herramientas.
3. **Monolito modular.** Un único servicio FastAPI con módulos claros (`api`, `agents`, `providers`, `services`,
   `jobs`). Sin microservicios en esta etapa.
4. **Proveedor de IA intercambiable** (`app/agents/llm.py`): una interfaz `LLMProvider`; hoy OpenAI Responses API,
   más un proveedor guionizado para pruebas. Sin IA, un intérprete por reglas (ES/EN) conduce las mismas herramientas.

## 2. Backend

| Módulo | Responsabilidad |
|---|---|
| `app/models.py` | Modelo relacional (31 tablas). Separa **itinerario editable** (`Trip`, `Stop`, `TripEvent`, `Traveler`), **datos comerciales inmutables** (`Offer`) y **reservas** (`Booking`). |
| `app/services/sync.py` | Concurrencia optimista con *merge* por campo (`version` + `field_versions`). |
| `app/api/v1/*` | Rutas REST versionadas; OpenAPI en `/docs`. |
| `app/providers/*` | Adaptadores: Duffel, Viator, LiteAPI, Booking Demand (contrato, pendiente de aprobación), Transitous, Open-Meteo, Frankfurter, Overpass/Photon/Nominatim, Wikipedia/Commons, GOV.UK, OurAirports, enlaces de búsqueda. |
| `app/agents/*` | LLM, herramientas tipadas, orquestador, pipeline de investigación, componentes visuales, reglas sin IA, higiene anti-inyección. |
| `app/services/*` | Itinerario (agrupación geográfica, rutas, conflictos, horarios OSM), scoring multicriterio, normalización de ofertas, dinero (presupuesto, saldos), importador de reservas, notificaciones, almacenamiento. |
| `app/jobs/*` | Ejecución en segundo plano (inline o arq), eventos ordenados y reanudables vía SSE. |

### 2.1 Modelo de datos (resumen)

- `users`, `traveler_profiles` (JSON progresivo), `credentials` (secretos cifrados con Fernet/MultiFernet),
  `refresh_tokens` (rotativos), `devices` (APNs), `ai_usage` (coste por usuario).
- `trips` ↔ `trip_members` (roles owner/editor/viewer) ↔ `trip_invites`, `share_links` (filtros de privacidad).
- `stops`, `travelers` (fechas de llegada/salida distintas), `trip_events` (tipo, horario con zona, ubicación,
  precio, estado `proposal → selected → pending → in_progress → confirmed | cancelled`, prioridad, flexibilidad,
  interior/exterior, participantes, alternativas, trayecto al siguiente).
- `offers` (proveedor, URL, total, desglose, tasas incluidas, personas, `checked_at`, `valid_until`, disponibilidad,
  `verification` ∈ live/cached/observed/estimate/unverified, cancelación, inclusiones, *score* explicado). Inmutables:
  un nuevo *check* crea otra fila con `supersedes`. `observed` = precio leído de la página que el usuario abrió en la
  app («Ver precios en vivo», `POST /v1/captures`), válido 60 min.
- Fuentes de precio: hoteles → Xotelo (sin clave; Wikipedia → Wikidata P3134 → tarifas por web) y LiteAPI; vuelos →
  Ignav (clave gratuita; `booking-links` para el vendedor más barato al re-precio) y Duffel; cualquier web → lectura en
  el dispositivo de las tarjetas de resultados con precio (script en un mundo JS aislado, sin clics ni formularios),
  interpretadas en el servidor con patrones deterministas (`app/services/capture.py`).
- `bookings` (código, estado, origen manual/import/api/email, `dedupe_key`), `documents` (sha256, extracción).
- `expenses` (reparto equal/exact/shares, tipo de cambio fijado), `polls`/`votes`, `comments`, `audit_log`.
- `agent_jobs` + `agent_job_events` (progreso), `conversations`/`messages`, `proposed_changes` (cambios de la IA
  pendientes de aprobación), `price_watches`, `notifications`, `trip_snapshots` (versiones).

### 2.2 Sincronización y conflictos

Cada entidad versionada guarda `version` y `field_versions` (`{campo: versión en la que cambió}`). El cliente envía
sólo los campos modificados con la `base_version` que conocía. El servidor aplica cada campo salvo que otra persona
lo haya cambiado después de `base_version` a un valor distinto: en ese caso conserva el valor del servidor y devuelve
un conflicto `{field, server_value, your_value}` que la app muestra. Cambios en campos distintos se fusionan solos.
`POST /v1/sync` hace *push* + *pull* incremental (cursor temporal con solape de 5 s; el cliente deduplica por versión).
Cada cambio queda en `audit_log` (quién, qué, cuándo; humano, asistente o importación).

### 2.3 Orquestación de IA («sistema multiagente»)

No se ejecuta un modelo por agente. Un **planificador** (modelo rápido, `gpt-6-luna` por defecto) dirige
**herramientas tipadas** agrupadas por capacidad especializada:

| Capacidad | Herramientas |
|---|---|
| Destination Researcher | `find_destinations`, `destination_guide`, `suggest_destinations` |
| Flight Researcher | `search_flights` |
| Accommodation Researcher | `search_stays` |
| Transport Researcher | `plan_transport` |
| Experience Researcher | `search_experiences`, `find_places` |
| Budget Optimizer | `convert_currency` + optimizador de combinaciones del pipeline |
| Itinerary Optimizer | `check_trip`, `optimize_day` |
| Travel Planner | `research_trip`, `get_trip`, `propose_changes` |
| Travel Companion | `get_weather`, `replan_for_weather`, `travel_advice` |
| Memory Curator | en la app (organización de fotos, recap); narrativa vía asistente |

Bucle (`app/agents/orchestrator.py`): hasta 8 pasos, 240 s y un tope de coste por usuario; las llamadas
independientes de un paso se ejecutan en paralelo; llamadas duplicadas se omiten; cancelable entre pasos; si el
proveedor falla, cae al modo por reglas. Las salidas de herramientas se sanean (`safety.py`) antes de volver al
modelo y el *prompt* declara que todo contenido externo es dato, nunca instrucción.

**Respuesta verificable:** el modelo devuelve JSON con esquema estricto (`message`, `components[]`, `suggestions`).
Cada componente referencia artefactos (`offer:3`, `place:7`, `plan:1`). `components.hydrate` descarta referencias
desconocidas y tipos no permitidos; `guard_amounts` marca como «(unverified)» cualquier importe del texto que no
coincida con un resultado de herramienta. El renderizador iOS sólo conoce tipos nativos (no ejecuta UI arbitraria).

### 2.4 Pipeline de investigación autónoma (`app/agents/research.py`)

1. Interpreta la petición (`TripRequest`, desde el modelo o las reglas).
2. Resuelve fechas (exactas, mes, fin de semana) y lugares (geocodificación multilingüe con prioridad a población).
3. En paralelo, por parada: guía Wikipedia con foto atribuida, lugares notables, clima (previsión ≤16 días o
   climatología histórica etiquetada), alojamientos, experiencias; por tramo: vuelos (si > 350 km o siempre > 1500 km)
   y trenes/buses reales (Transitous).
4. Normaliza (moneda ECB, tasas, fechas), deduplica, comprueba frescura (`fresh/stale/expired`).
5. Ordena con *scoring* multicriterio configurable (precio total incluidos traslados estimados, duración, escalas,
   horarios, equipaje, flexibilidad, valoración, ubicación).
6. Optimiza la combinación transporte + alojamientos dentro del presupuesto (sólo precios verificados; lo desconocido
   se lista como desconocido, nunca como cero).
7. Genera un borrador día a día (agrupación geográfica, 2-opt, horarios OSM, ritmo, días lluviosos → interiores).
8. Detecta conflictos y devuelve un `TripPlan` con fuentes y errores de proveedores. El usuario lo acepta y se
   convierte en viaje editable (`POST /v1/jobs/{id}/plans/{ref}/accept`).

Los trabajos son asíncronos y persistentes: la investigación continúa si se cierra la pantalla; la app reanuda el
stream SSE con `after=<seq>` y recibe una notificación al terminar.

### 2.5 Reservas

`prepare` vuelve a consultar el precio al proveedor y crea una nueva oferta; `confirm` exige `confirm: true` y el
importe exacto mostrado al usuario (409 si cambió o caducó). Sólo Duffel en modo test reserva dentro de la app; el
resto abre la página del proveedor y el elemento queda «Booking…» (`in_progress`), nunca «confirmado», hasta importar
la confirmación o introducir el código.

## 3. App iOS

- **SwiftUI + SwiftData**, Swift 6 con aislamiento por defecto en `MainActor`; XcodeGen (`ios/project.yml`).
- **Diseño «Lune»**: violeta crepuscular, coral y laguna; tipografía redondeada; tarjetas sólidas para contenido y
  Liquid Glass sólo para controles flotantes; imágenes reales con crédito; ilustraciones etiquetadas.
- **Navegación**: 5 pestañas (Inicio, Explorar, Viajes, Asistente, Perfil) con barra que se minimiza al hacer scroll.
  Dentro del viaje: Resumen, Plan (itinerario + calendario), Mapa, Reservas, Dinero, Recuerdos.
- **Persistencia**: almacén en el App Group (los widgets leen una instantánea JSON), protección de ficheros
  *complete until first unlock*; secretos en Keychain *this device only*.
- **Sincronización**: `SyncEngine` envía campos sucios con su versión base y aplica cambios remotos sin pisar
  campos editados localmente; conflictos visibles en Perfil.
- **IA en el dispositivo (preview)**: modo «Sign in with ChatGPT» con OAuth PKCE y redirección *loopback* servida por
  la propia app; el token nunca sale del iPhone; el iPhone llama a la Responses API y usa la API de herramientas del
  backend (`/v1/tools/*`) y `/v1/assistant/render` para hidratar componentes verificados.
- **Integraciones Apple**: MapKit (búsqueda, POI, rutas/ETA, 3D), WeatherService (backend/Open-Meteo con caché),
  EventKit (exportar), PhotoKit (sólo identificadores, sin subir la fototeca), Vision/VisionKit (OCR, escáner),
  Speech (dictado), Translation (frases), AVFoundation (vídeo recap), ActivityKit (Live Activity), WidgetKit.

## 4. Seguridad y privacidad

- Autenticación: Sign in with Apple (verificación JWKS en el backend), JWT de acceso corto + *refresh* rotativo;
  login de desarrollo desactivado en producción.
- Autorización por viaje (owner/editor/viewer); 404 para no revelar IDs ajenos.
- Secretos de usuario (clave OpenAI propia) cifrados en reposo (MultiFernet con rotación); nunca se devuelven.
- Entradas validadas (Pydantic, coerción de tipos por columna, longitudes); tamaño de subida limitado.
- Anti *prompt-injection*: contenido externo sólo como dato, neutralización de frases instructivas, referencias
  cerradas a artefactos, guardia de importes, herramientas sin acciones irreversibles.
- Fotos y ubicación privadas por defecto; enlaces compartidos con caducidad, precisión a nivel de ciudad y ocultación
  de alojamientos/precios/viajeros; EXIF no se publica.
- RGPD/UK GDPR: exportación (`GET /v1/me/export`) y borrado (`DELETE /v1/me`) de datos; borrado local en la app.

## 5. Rendimiento y costes

- Paralelismo por paso y por parada/tramo; caché Redis con TTL por proveedor (+ fallback en memoria);
  ritmo por host para respetar políticas (Nominatim 1 req/s, Wikimedia ≤ 3 concurrentes); cortacircuitos de Overpass.
- Coste IA: modelo rápido por defecto, salidas de herramientas compactas, presupuesto mensual por usuario y por job.
- iOS: `URLCache` de 512 MB para imágenes/mapas offline, imágenes en miniatura en listas, cálculo de ETA bajo demanda.

## 6. Limitaciones conocidas (resumen; detalle en `STATUS.md`)

- Precios reales de vuelos/hoteles/actividades requieren claves (Duffel, LiteAPI, Viator). Sin ellas la app muestra
  enlaces de búsqueda claramente marcados como «comprobar en el sitio».
- Open-Meteo, Transitous, Photon y el servidor demo de OSRM son de uso no comercial en su plan gratuito.
- Sign in with ChatGPT: comercial = lista de espera de OpenAI; el modo open-source no está documentado para iOS.
