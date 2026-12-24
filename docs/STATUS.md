# Estado del proyecto — relación honesta

> **Fase 2 (21-12-2026):** el estado actualizado está en [PHASE_2_FINAL_REPORT.md](PHASE_2_FINAL_REPORT.md); este
> documento describe la Fase 1.

Fecha: 08-12-2026 (actualizado: precios reales; Ignav probado en vivo con tu clave). Este documento distingue **lo implementado y verificado**, **lo implementado pero no verificable
sin credenciales o cuentas externas**, y **lo pendiente**. Nada se declara probado si no se ejecutó.

## 1. Evidencias de compilación y pruebas

| Comprobación | Comando | Resultado |
|---|---|---|
| Backend: unitarias + API (proveedores simulados con respuestas reales/documentadas) | `make test` | **55 tests OK** (incluye Xotelo, Ignav, lectura de precios y re-precio) |
| Backend: integraciones reales en vivo (red) | `make test-live` | **10 tests OK**: Open-Meteo, BCE/Frankfurter, geocodificación, POI, Wikipedia+Commons, GOV.UK, Transitous, aeropuertos, **tarifas de hotel reales (Xotelo, Lisboa)** y **tarifas de vuelo reales (Ignav, con tu clave)** |
| Backend: lint | `uv run ruff check app tests` | Sin errores |
| iOS: compilación Debug (simulador) | `make ios` | **BUILD SUCCEEDED**, 0 avisos del compilador |
| iOS: compilación **Release para dispositivo** (arm64, sin firmar) | `xcodebuild … -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` | **BUILD SUCCEEDED** (app + extensión de widgets) |
| iOS: tests unitarios (Swift Testing) | `make ios-test` | **85 tests OK** en 6 suites (núcleo, sincronización, dinero, recuerdos, itinerario, importación, Hoy/herramientas, asistente) |
| iOS: tests de interfaz (XCUITest, simulador iPhone 17, iOS 27.2) | `make ios-uitest` | **7 tests OK**: onboarding, pestañas, viaje demo, Explorar, interfaz en español y el flujo extremo a extremo (iniciar sesión → pedir un viaje en lenguaje natural → investigación real en el backend con `make api` en marcha → «Create this trip» → se abre el viaje) y «Ver precios en vivo» sobre una página sintética (lee 4 hoteles, incluido uno que carga tarde, e ignora la cabecera con el nombre de la cuenta) |
| Extremo a extremo manual en el simulador | — | Revisadas: Inicio (antes y durante el viaje / panel Hoy), Explorar, ficha de destino, Viajes, detalle del viaje (Resumen, Plan, Mapa, Reservas, Dinero), Asistente (ejemplos y plan de Japón), Perfil, Conexión, modo claro y oscuro |
| Investigación real (sin IA, contra proveedores reales) | API + SSE | «Escapada romántica a Lisboa desde Londres en marzo, < 600 € entre dos» y «dos semanas por Japón en tren desde Londres» → planes con ciudades, trenes reales, fotos atribuidas, clima y borrador diario |

Defectos encontrados con pruebas reales y corregidos durante la integración: geocodificación de «Londres» a una
localidad argentina, preferencia de tren que anulaba vuelos intercontinentales, destinos en listas o con «a Lisboa»,
horas de Duffel sin zona horaria, variables de entorno vacías tratadas como credenciales, ID de viajeros en
mayúsculas que rompían los saldos del servidor, recordatorios de tren/bus que ignoraban la preferencia del usuario,
imágenes que desbordaban el ancho de la pantalla, marcas de inflexión mostradas en crudo, CSV con CRLF sin leer,
artefactos de componentes sobrescritos, país («Japón») tratado como ciudad.

## 2. Estado por área (según el documento de requisitos)

Leyenda: ✅ implementado y verificado · 🟡 implementado, falta verificación externa · ⚪ parcial · ❌ no implementado

| Área | Estado | Notas |
|---|---|---|
| 1. Investigación de competidores | ✅ | `COMPETITOR_RESEARCH.md` (14 apps, matriz, oportunidades) |
| 2. Diseño y UX (SwiftUI, Liquid Glass, claro/oscuro, accesibilidad) | ✅ / ⚪ | Revisado visualmente en las pantallas principales. VoiceOver y Dynamic Type implementados con etiquetas; **no auditados a fondo** con VoiceOver activo. |
| 2.3 Onboarding progresivo y perfil reutilizable | ✅ | Probado con UI test. |
| 3. Asistente IA — orquestador, herramientas tipadas, límites, fallback | ✅ | Bucle probado con un proveedor guionizado; modo sin IA probado extremo a extremo. |
| 3.1 OpenAI (clave de la app / clave del usuario) | 🟡 | Implementado; **ninguna llamada real** (no había clave). `backend/scripts/verify_openai.py` lo verifica en un comando. |
| 3.1 Sign in with ChatGPT | 🟡 | Preview en el dispositivo (PKCE, loopback). Sin probar: requiere cuenta ChatGPT; OpenAI no lo documenta para iOS y para apps comerciales exige aprobación. |
| 3.2 Capacidades especializadas («multiagente») | ✅ | Herramientas por especialidad bajo un orquestador. |
| 4. Búsqueda autónoma (paralela, normalización, frescura, dedupe, scoring, presupuesto) | ✅ | Con datos abiertos reales. |
| 4.1 Hoteles con precio real (Xotelo, sin clave) | ✅ | **Probado en vivo**: tarifas por web de reservas (Booking.com, Agoda, Trip.com, Expedia, web del hotel…) para las fechas y personas, disponibilidad, re-precio antes de pagar. La investigación real (Lisboa) ya llena el presupuesto de alojamiento. Cobertura: ciudades con ID de Tripadvisor en Wikidata. LiteAPI sigue como 2.ª fuente (falta clave). |
| 4.1 Vuelos con precio (Ignav / Duffel) | ✅ / 🟡 | **Ignav probado en vivo** con tu clave: tarifas reales de aerolíneas y agencias para las fechas y personas (el precio es el **total del grupo**, comprobado: mismo vuelo 51 € para 1 adulto y 101 € para 2), y al re-precio antes de pagar pide los vendedores actuales y lleva al más barato (p. ej. enlace directo de easyJet con fechas y 2 pasajeros). Plan real Londres→Lisboa para dos: vuelo TAP ida y vuelta 313 € + hotel 230 € (2 noches) + traslado estimado 16 € = **559 € de 600 €**, sin partidas «desconocidas». Duffel sigue sin token (reserva de prueba dentro de la app). |
| 4.1 «Ver precios en vivo» (cualquier web, dentro de la app) | ✅ / 🟡 | Navegador integrado que lee las tarjetas de resultados con precio que el usuario tiene en pantalla → ofertas «Visto en la web» comparables y añadibles al viaje. **Probado extremo a extremo con páginas sintéticas** (hoteles y vuelos, incluida una tarjeta que carga tarde; se ignoran cabecera con nombre de cuenta, aviso de cookies y filtros). **No probado en webs reales** (no automatizamos webs de terceros): pendiente de que lo pruebes tú. |
| 4.1 Experiencias (Viator / GetYourGuide) | 🟡 / 🔒 | Viator falta clave; GYG requiere aprobación. Lugares reales (Wikipedia/OSM) + «Ver precios en vivo» en GetYourGuide/Viator. |
| 4.1 Trenes/buses/ferris | ✅ | Transitous en vivo (sin tarifas: enlace al operador). Uso no comercial en su plan gratuito. |
| 4.1 Navegación automatizada | ⚪ | El servidor **no** navega webs de terceros (sus términos lo prohíben). En su lugar, «Ver precios en vivo» lee en el dispositivo la página que abre el propio usuario, sin clics ni formularios automáticos ni intentos de saltar bloqueos. Recomendada revisión legal por web antes de publicar. |
| 4.3 Trazabilidad (proveedor, URL, hora de comprobación, vigencia, verificación) | ✅ | En cada oferta y en la UI. |
| 5. Planificación (manual, IA, multidestino, fechas flexibles, viajeros con fechas distintas) | ✅ | |
| 5.2 Itinerario por días, arrastrar/mover/duplicar, conflictos | ✅ / ⚪ | Lógica con tests; drag & drop **no probado a mano** en el simulador. |
| 5.3 Optimización geográfica | ✅ | Agrupación + 2-opt (backend) y «Optimizar día» (app). |
| 5.4 Versiones A/B, historial, comparar | ✅ | Versiones locales en el dispositivo (no se sincronizan); variantes sí. |
| 6. Componentes visuales tipados (14 tipos) | ✅ | Hidratación verificada y guardia de importes con tests. |
| 7.1 Reservas: estados, re-precio, confirmación explícita | ✅ / 🟡 | Flujo probado con Duffel simulado; reserva real en modo test pendiente de token. |
| 7.2 Importación (JSON-LD, PDF, EML, OCR, manual, duplicados) | ✅ | Probado con correos JSON-LD y texto. Reenvío por email 🟡 (falta proveedor MX/webhook). |
| 7.3 Documentos offline, Wallet, requisitos oficiales | ✅ / ⚪ | Wallet y Face ID compilados, **no probados a mano**. |
| 8. Calendario (día/semana/mes/cronología/ciudades) y mapa sincronizados | ✅ / ⚪ | Mapa revisado; vistas de calendario sólo compiladas y con tests de lógica. |
| 9. Panel Hoy, replanificación por lluvia, herramientas, alertas | ✅ / ⚪ | Replanificación por lluvia probada (API). Panel Hoy revisado en el simulador con un viaje en curso (hora local, clima actual en vivo, siguiente plan, plan del día). Herramientas no revisadas a mano. |
| 9.4 Alertas en tiempo real de vuelos (retrasos/puertas) | ❌ | No hay fuente de datos licenciada configurada; no se simula. |
| 10. Fotos, diario, mapa de ruta, collage, vídeo MP4 | ⚪ | Implementado y con tests de lógica; **exportación de vídeo no ejecutada** en el simulador. |
| 11. Social: tarjetas, enlaces privados (JSON + web), widgets, Live Activity | ✅ / ⚪ | Página web de enlace probada; widgets/Live Activity compilados, no instalados en pantalla de inicio. |
| 12. Grupo: invitaciones, roles, votaciones, comentarios, auditoría, gastos | ✅ | Escenario F probado en la API (3 personas). UI de colaboración no revisada a mano. |
| 13. Presupuesto y gastos multimoneda, saldos | ✅ | |
| 13. Alertas de precio | 🟡 | Cron diario implementado; sólo activo con Duffel. |
| 14. Siri/Atajos, offline, estadísticas, emergencias, lista de deseos | ✅ / ⚪ | App Intents compilados; no invocados desde Siri. |
| 14. Extensión «Compartir» (Share Sheet) | ❌ | Pendiente (backlog). |
| 15. Arquitectura, seguridad, RGPD | ✅ | Exportación y borrado probados en la API. |
| 16. Escenarios A–H | A ✅ B ✅ C ⚪ D ✅ E ✅ F ✅ G ⚪ H ⚪ | C (road trip): el pipeline usa estimaciones de conducción y paradas; no hay API de rutas por carretera con paradas («Roadtrippers»). G: vídeo no exportado en pruebas. H: almacenamiento offline implementado, modo avión no probado a mano. |
| 17. TestFlight | ⚪ | Build 1.0.0 (1) firmado y **subido el 24 dic 2026** (solo pruebas internas); instalación en un iPhone sin confirmar. Pasos en `TESTFLIGHT.md`. |
| Idiomas | ✅ / ⚪ | String Catalogs EN + **ES completo** (2.390 cadenas en app, widgets, permisos y atajos), verificado con un UI test en español; mensajes del backend en ES/EN. Traducción automática pendiente de revisión nativa; ver §4. |

## 3. Qué necesita de ti (dependencias externas)

1. **Clave de OpenAI** → `TRIPLUNE_OPENAI_API_KEY` y ejecutar `uv run python scripts/verify_openai.py`.
2. ~~Clave de Ignav~~ (hecho, probada en vivo). Opcional: **token de prueba de Duffel** → reserva de prueba dentro de la app.
   Vigila el cupo gratuito de Ignav (1.000 peticiones; cada búsqueda nueva gasta una, se reutilizan 15 min).
3. **Clave sandbox de LiteAPI** y **clave de afiliado de Viator** → hoteles y experiencias con precio.
4. Acuerdos comerciales para Booking.com Demand, Expedia Rapid y GetYourGuide (opcionales).
5. **Clave APNs «Sandbox & Production»** para notificaciones push en TestFlight (la guardada solo vale para desarrollo).
6. ~~Registrar los App IDs y subir a TestFlight~~ (hecho).
7. Para producción: planes comerciales o instancias propias de Open-Meteo, Transitous y Overpass/Nominatim.

## 4. Limitaciones conocidas

- Las instancias públicas de Overpass rechazaron tráfico automatizado durante las pruebas; los lugares destacados usan
  Wikipedia (ranking por lecturas) y los restaurantes cercanos usan Apple Maps en el dispositivo.
- Vuelos y alojamiento ya se calculan con tarifas reales (Ignav y Xotelo) donde hay cobertura; si una ruta o ciudad no
  tiene datos, esa partida sale como «desconocido» (nunca cero). Si se agota el cupo de Ignav, los vuelos vuelven a
  «desconocido» con un aviso y el botón «Ver precios en vivo». Las tarifas de Xotelo son por habitación y noche y los
  impuestos pueden ir aparte (se indica en la tarjeta).
- «Ver precios en vivo» depende del diseño de cada web: si una cambia mucho, puede leer menos resultados; las páginas
  con muro de inicio de sesión o CAPTCHA no se leen hasta que el usuario las supera.
- Los textos que genera el intérprete sin IA son plantillas; la calidad narrativa mejora con un modelo conectado.
- La traducción al español se generó automáticamente (se verificaron marcadores de formato y nombres propios) y conviene revisarla con un hablante nativo. Pendientes menores: la palabra de confirmación para borrar la cuenta sigue siendo «DELETE»; algunos contadores usan «(s)» en lugar de variantes de plural; las ciudades en los planes del modo sin IA se nombran según el idioma del dispositivo.
- No se ha hecho `git commit` de este trabajo (pendiente de tu indicación).
