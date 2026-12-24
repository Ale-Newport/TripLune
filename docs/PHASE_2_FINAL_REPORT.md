# TripLune 2.0 — informe final de la Fase 2

*21 de diciembre de 2026 · rama `phase-2` · base `triplune-app` (PR #1)*

Este informe dice qué está **verificado con servicios reales**, qué está **verificado en sandbox**, qué solo se ha
probado **con simulaciones**, qué está **a medias** y qué está **bloqueado** por una cuenta o credencial. Si algo no
aparece como «real», no se ha comprobado con un servicio real.

| Etiqueta | Significado |
|---|---|
| **R** | Probado contra el servicio real (live test o ejecución real de la app) |
| **S** | Probado en el sandbox oficial del proveedor |
| **M** | Probado solo con respuestas simuladas (tests con `respx` o fixtures) |
| **P** | Implementado en parte o con cobertura limitada |
| **B** | Bloqueado: falta una cuenta, clave o aprobación externa |

> **Actualización 23 dic 2026 (con tus claves):** reservas de prueba verificadas en el sandbox de **Duffel** (vuelo) y
> **LiteAPI** (hotel, reservado y cancelado), y primera llamada real a **OpenAI**. Los precios de un sandbox **no son
> reales** (Duffel: en modo test no hay precios realistas), así que ahora llevan el nivel `sandbox`, se muestran como
> «Precio de prueba» y nunca entran en un presupuesto ni en una propuesta. Viator sigue
> pendiente y la clave de APNs solo vale para desarrollo (ver §7). Detalle en [LIVE_TEST_RESULTS.md](LIVE_TEST_RESULTS.md).

## 1. Qué ha cambiado

| Bloque | Qué hace ahora | Estado |
|---|---|---|
| **Travel Evidence Protocol** | Cada precio lleva proveedor, fecha de consulta, nivel (`price_checked`, `price_reported`, `observed`, `quote_confirmed`, `no_price`…), unidad (total, por noche, por persona) y campos desconocidos. El nivel se recalcula al leerlo: un precio caducado deja de contar como comprobado. | R (con Ignav, Xotelo y capturas) |
| **Presupuesto honesto** | Subtotal verificado, impuestos pendientes, partidas sin precio, reservado y gastado, por separado. Las estimaciones solo aparecen si se piden, aparte, y **nunca se suman**. | R |
| **Plano de control de proveedores** | Cuotas persistentes (Ignav: 1.000 de por vida, 50 reservadas para re-comprobaciones, ≤ 12 por tarea), *circuit breakers*, salud, *feature flags*, caché de 15 min con la hora real de consulta. | R (Ignav), M (resto) |
| **Agente investigador** | Fechas flexibles, aeropuertos cercanos comparados por precio y tiempo hasta el destino, traslados aeropuerto↔ciudad con horarios reales, noches por parada pedidas por el usuario («esquiar dos días en Laax»), rangos de fechas en español e inglés. | R |
| **Optimizador** | Propuestas «mejor relación», «más barata», «más cómoda» y «menos tiempo de viaje» (se fusionan si coinciden); se puede crear el viaje desde cualquiera. | R (sobre precios reales) |
| **Tareas en segundo plano** | Persistentes, con progreso real por SSE reanudable, cancelación, notificación «investigación lista» y **reanudación automática** de tareas que un reinicio dejó a medias (nuevo). | M (tests) + R (ejecuciones locales) |
| **Motor de reservas** | Clave de idempotencia por intento, estados `started / succeeded / rejected / uncertain`, nunca reintenta un resultado incierto, checkout multi-reserva ordenado por riesgo con opciones ante fallo parcial. | **S** — Duffel y LiteAPI en sandbox (reintento con la misma clave = una sola reserva); fallos y recuperación **M** (ver [BOOKING_ENGINE.md](BOOKING_ENGINE.md)) |
| **Rediseño «Modern Travel Journal»** | Paleta cálida (papel, tinta, terracota, laguna, salvia, oro), títulos serif, botones sólidos en el contenido y Liquid Glass solo en barras y controles flotantes, temas por destino (CH, IT, JP, GR, MA, PT, ES, FR curados y regla de contraste para el resto), icono definitivo. | R (capturas revisadas a ojo) |
| **Developer Studio** | API `/v1/studio` y pantalla en Perfil: niveles de proveedor, salud, cuotas y últimas ejecuciones, sin tokens ni datos personales. | R (local) |
| **Infraestructura fuera del Mac** | Conexiones seguras para Neon (pooler), almacenamiento R2/S3 con firma SigV4 propia, `render.yaml` (API + worker), Dockerfile, polling moderado para Upstash. | **P** — configurado y probado en local; **no desplegado** (ver §7) |
| **CI** | Acciones fijadas por SHA, Xcode 26.6 en GitHub, simulador resuelto por identificador, migraciones (`alembic check` y bajada/subida), job de seguridad (pip-audit, reglas `S` de ruff, búsqueda de secretos), workflow aparte para tests live con aprobación, dependabot. | Ver §5 |

## 2. El ejemplo del documento, ejecutado de verdad

Petición (en español, modo manual sin IA): *viaje a Suiza del 18 al 21 de febrero para dos personas desde
Barcelona; visitar Zúrich, esquiar dos días en Laax, hotel bonito cerca de las pistas, menos de 1.500 €*.

**Primera ejecución: plan incorrecto.** El intérprete leyó «una noche el 21 de febrero» y convirtió «esquiar dos
días» en un lugar, así que Laax desapareció. Corregido en `fa5413a` con tests del propio ejemplo.

**Segunda ejecución (proveedores reales):**

| Parte | Resultado | Evidencia |
|---|---|---|
| Paradas | Zúrich 18→19 feb (1 noche), Laax 19→21 feb (2 noches) | Petición interpretada |
| Ida | Vueling BCN → ZRH, **84 € para dos** | Ignav, `price_checked` |
| Vuelta | Swiss ZRH → BCN, **137 € para dos** | Ignav, `price_checked` |
| Hotel en Zúrich | Fred Hotel Zürich Hauptbahnhof, **129 €** (puede faltar la tasa turística) | Xotelo, `price_checked`, impuestos pendientes |
| Zúrich → Laax | Horario real de autobús | Transitous; **tarifa no disponible** |
| Hotel en Laax | **Sin precio**: Tripadvisor/Xotelo no cubre Laax y Overpass no respondió; solo enlaces a Booking.com y Airbnb con las fechas | `no_price` |
| Forfait, clases, alquiler | **Sin precio**: no hay fuente autorizada con API | Pendiente (§6) |
| Total | **350 € verificados de 1.500 €**; el total completo «aún no se conoce» y se dice así | Presupuesto honesto |
| Propuestas | Más barata 304 € · Mejor relación 350 € · Más cómoda 572 € · Menos tiempo 637 € (solo partidas con precio) | Optimizador |

Conclusión honesta: TripLune ya investiga, compara y organiza la mayor parte del viaje sin que el usuario abra otras
webs, pero **todavía no puede poner precio a un hotel en una estación pequeña sin Tripadvisor ni a los forfaits**.
En esos huecos no inventa cifras: lo dice y abre la búsqueda exacta.

## 3. Estado por capacidad

| Capacidad | Estado | Nota |
|---|---|---|
| Vuelos: tarifas, aeropuertos alternativos, fechas flexibles, multidestino | **R** | Ignav |
| Vuelos: reserva | **S** | Duffel en modo test: pedido de prueba por la API completa (buscar → recomprobar → confirmar → reintento sin duplicar). Reserva real: necesita Duffel Payments y acuerdo comercial |
| Hoteles: tarifas por web | **R · P** | Xotelo; sin cobertura en pueblos pequeños (Laax) |
| Hoteles: reserva | **S** | LiteAPI sandbox: prebook → reserva simulada → cancelación; trazable por `clientReference`. En sandbox los precios no son reales, así que Laax sigue sin precio real hasta tener clave de producción |
| Apartamentos | **—** | Sin fuente autorizada; solo enlaces |
| Trenes/buses: horarios | **R** | Transitous (uso de desarrollo; en producción, MOTIS propio) |
| Trenes/buses: tarifas | **—** | Sin integración autorizada |
| Traslados aeropuerto | **R** horarios · **—** precio | Nunca se suman estimaciones |
| Actividades con precio | **M · B** | Viator sin clave |
| Esquí (forfait, clases, alquiler) | **P** | Solo enlaces |
| Restaurantes | **R** descubrimiento · **—** reservas de mesa | OSM + Apple Maps |
| Clima, divisas, avisos oficiales | **R** | Open-Meteo, BCE, GOV.UK |
| Seguimiento de vuelos | **—** | Sin fuente licenciada; no se simula |
| Lectura de precios en el navegador de la app | **M** | Solo páginas sintéticas; cada web necesita revisión de condiciones |
| Asistente con OpenAI | **R** | Modo gestionado con tu clave: el viaje a Suiza en 20 s por 0,0006 $; respuesta estructurada verificada en live test |
| Componentes visuales de IA | **R** | Nuevos: comparación de aeropuertos, calendario de fechas flexibles, propuestas, presupuesto honesto |
| Travel Canvas interactivo (§14) | **—** | **No implementado en esta sesión** |
| Hoy / durante el viaje (§15) | **P** | Panel Hoy existente, rediseñado; sin funciones nuevas |
| Recuerdos y compartir (§16) | **P** | Existentes, rediseñados y privados por defecto; sin funciones nuevas |
| Widgets, Live Activities, Siri, Wallet, Face ID, vídeo | **P** | Compilan (también en Release); **no probados en un iPhone** |
| Reanudación de tareas tras reinicio | **M** | Test nuevo; no probado matando un worker real |
| Despliegue fuera del Mac | **B** | Configuración lista, sin cuentas |
| TestFlight | **P** | Build 1.0.0 (1) subido; ver §6 |

## 4. Criterios obligatorios

| Criterio | Resultado |
|---|---|
| Cero precios inventados | **Cumple.** Los totales solo suman precios con evidencia; las estimaciones van aparte y solo si se piden. |
| Cero reservas ficticias presentadas como confirmadas | **Cumple.** Una reserva solo es «confirmada» con referencia del proveedor; un resultado incierto se muestra como «sin resolver». |
| Cero acciones comerciales sin autorización | **Cumple.** Cada reserva exige confirmar el importe exacto tras re-comprobar el precio. |
| Cero cargos duplicados en recuperación | **Cumple en simulación** (mismo intento = una sola orden; resultado incierto nunca se reintenta). Sin sandbox real. |
| Cero secretos en Git | **Cumple.** `scripts/check_secrets.sh` en CI; ninguna clave de `backend/.env` aparece en el historial. |
| Cero defectos visuales graves | **Cumple en las pantallas revisadas** (ver §5). Encontrados y corregidos: el calendario mensual perdía los primeros días del mes (fallo previo al rediseño), etiquetas y botones que partían palabras, colores de viaje inconsistentes. |
| Todas las pruebas de regresión superadas | Ver §5 |

## 5. Pruebas

| Conjunto | Resultado (local, 21-12-2026) |
|---|---|
| Backend (`pytest`) | **91 superados** (eran 55 al inicio de la fase) |
| Backend live (`pytest -m live`) | **10/10** contra servicios reales ([LIVE_TEST_RESULTS.md](LIVE_TEST_RESULTS.md)) |
| Lint, migraciones, dependencias | ruff limpio · `alembic check` sin cambios · pip-audit sin vulnerabilidades |
| iOS unit tests | **89 superados** (eran 85) |
| iOS UI tests | Flujo principal y capturas superados en local; los 2 que necesitan backend se omiten en CI |
| Release sin firmar | Compila, incluye la extensión de widgets, sin URL de servidor por defecto |
| CI en GitHub | El resultado del último workflow se indica en el PR de esta rama; no se da por terminado mientras esté pendiente |

**Auditoría visual:** capturas antes (`docs/screenshots/before/`) y después (`after/`, `after-dark/`): onboarding,
inicio, explorar, viajes, asistente, investigación activa, plan con comparación de vuelos y hoteles, propuestas,
calendario (semana, mes, línea de tiempo), mapa, reservas, dinero, recuerdos, panel Hoy, perfil y Developer Studio.
**Falta la captura del checkout** con una oferta real: el test no llegó al botón «Reservar…» en esta ejecución.

**Simulador:** se creó uno temporal, «TripLune Phase2 (temp) iPhone 17 Pro» (`C689A656-…`), único dispositivo creado
en la sesión; se borra al terminar. No había otros simuladores en el equipo.

## 6. TestFlight

Comprobado: bundle IDs (`com.alejandronewport.triplune`, `.widgets`), equipo `SM3MGV3PY8` con firma automática,
App Group compartido por app y widgets, Sign in with Apple, push (`aps-environment` lo pasa a producción Xcode al
exportar), Live Activities, `ITSAppUsesNonExemptEncryption = false`, manifiesto de privacidad sin tracking, textos de
permisos, compilación Release.

Preparado: icono final, ficha de la App Store en inglés y español, borrador de política de privacidad y seis capturas
de 6,3" en [app-store/](app-store/LISTING.md); pasos exactos en [TESTFLIGHT.md](TESTFLIGHT.md).

**24 dic 2026:** build **1.0.0 (1)** firmado y subido a App Store Connect desde Xcode como *TestFlight Internal Only*
(sirve para probadores internos; para la App Store o probadores externos hace falta otro build). Todavía no se ha
confirmado su instalación en un iPhone. El build no lleva servidor por defecto: se indica en *Perfil → Conexión*.

## 7. Lo que necesito de ti (todo junto)

Ninguna de estas cuentas se ha creado ni contratado. Para cada una: qué hacer y qué alternativa hay mientras tanto.

**La forma más fácil:** `scripts/setup_keys.sh` abre cada web, te dice qué copiar, pide la clave oculta, la
comprueba con el proveedor y la guarda en `backend/.env` (puntos 1–4, 7 y 8). Con `--cloud` hace también los
puntos 5 y la parte de servidor del 6 (valores en `backend/.env.production`, ignorado por Git).

| # | Qué | Pasos | Alternativa mientras tanto |
|---|---|---|---|
| 1 | ✅ **Token de prueba de Duffel** (gratis) — hecho | dashboard.duffel.com/join → seguir en modo test → *Developers → Access tokens* → token **test** → `TRIPLUNE_DUFFEL_ACCESS_TOKEN=duffel_test_…` en `backend/.env` | Reserva asistida en la web de la aerolínea (nivel 4) |
| 2 | ✅ **Clave sandbox de LiteAPI** (gratis) — hecho. Siguiente paso para precios reales: clave de producción | dashboard.liteapi.travel → registro → copiar la clave **sandbox** → `TRIPLUNE_LITEAPI_KEY` | Precios Xotelo + enlace exacto |
| 3 | **Clave de afiliado de Viator** (aprobación de Viator) | partnerresources.viator.com → alta de afiliado → *Tools → Affiliate API* → generar clave → `TRIPLUNE_VIATOR_API_KEY` | Actividades de OSM/Wikipedia sin precio + enlaces |
| 4 | ✅ **Clave de API de OpenAI** (de pago por uso) — hecho | platform.openai.com → *API keys* → clave de proyecto con límite mensual → `TRIPLUNE_OPENAI_API_KEY`; o desde la app, Perfil → IA (se guarda cifrada) | Modo manual con el intérprete de reglas (español e inglés) |
| 5 | **Cuentas de alojamiento**: Neon (Postgres), Upstash (Redis), Cloudflare R2, Render | Pasos en [DEPLOYMENT.md](DEPLOYMENT.md); los planes gratuitos bastan para TestFlight | Backend en el Mac (`make api`) |
| 6 | **App Store Connect**: build subido; añadirte como probador interno | [TESTFLIGHT.md](TESTFLIGHT.md) §2.3 (necesita tu sesión de Apple) | Instalar desde Xcode en tu iPhone (§1 de TESTFLIGHT.md) |
| 7 | **Clave APNs** (.p8) de **producción**. La guardada funciona solo en desarrollo: Apple la rechaza en producción (`BadEnvironmentKeyInToken`), así que no sirve para TestFlight. Crea una «Sandbox & Production» y repite el paso 6 de `scripts/setup_keys.sh` | developer.apple.com → *Keys* → APNs → `TRIPLUNE_APNS_KEY_ID`, `TRIPLUNE_APNS_TEAM_ID`, `TRIPLUNE_APNS_PRIVATE_KEY` en el backend | Notificaciones locales |
| 8 | ✅ **Secretos de GitHub** para el workflow live (entorno `live`: Ignav, Duffel, LiteAPI, OpenAI) — hecho | Repo → *Settings → Environments* → crear `live` con revisor → secreto `TRIPLUNE_IGNAV_API_KEY` | Ejecutar `pytest -m live` en local |
| 9 | **URL pública** de soporte y privacidad | Publicar `docs/app-store/PRIVACY_POLICY.md` (p. ej. GitHub Pages) | — (obligatorio para la App Store) |

## 8. Lo que queda pendiente

- **Travel Canvas (§14)**: no se ha empezado.
- **Precio de alojamiento en lugares pequeños**: LiteAPI sí tiene hoteles de Laax, pero el sandbox no da precios reales;
  hace falta su clave de producción (acuerdo comercial) o Duffel Stays. Además, usar una instancia de
  Overpass propia o estable, porque las públicas fallaron en la prueba de Laax.
- **Esquí**: buscar un socio con API (agregadores de forfaits o alquiler de material); hasta entonces, solo enlaces.
- **Tarifas de tren y bus**: Trainline Partner o la API de cada operador (requiere acuerdo).
- **Lectura de precios en el navegador de la app**: revisar las condiciones de cada web antes de activarla con
  páginas reales.
- **Pruebas en un iPhone real**: widgets, Live Activities, Siri, Wallet, Face ID, push y vídeo.
- **Captura del checkout** con una oferta real.
- La traducción al español necesita la revisión de un hablante nativo.
