# TripLune — auditoría de inicio de la Fase 2

Fecha: 21-12-2026. Rama de trabajo: `phase-2` (creada desde `triplune-app`, PR #1 abierto). Todo lo marcado como
«comprobado hoy» se ha ejecutado de nuevo en esta sesión; no se ha copiado del informe anterior.

## 1. Comprobaciones directas

| Qué | Resultado hoy | Comentario |
|---|---|---|
| PR #1 (`triplune-app` → `main`) | Abierto, sin comentarios, CI en verde en `925588f` | Backend 37 s; iOS 15 min 55 s (Xcode 26.6 en GitHub). |
| CI iOS en GitHub | 85 tests unitarios + 5 de interfaz OK, 2 omitidos | Los 2 omitidos (`AssistantFlowTests`) necesitan un backend y no corren en CI. |
| Tests backend (`make test`) | **55/55 OK**, tras corregir un fallo encontrado hoy | 2 tests fallaban en local: los ajustes leían `backend/.env` y la clave de Ignav cambiaba lo que probaban. Ahora los tests unitarios ignoran `.env` y `-m live` lo usa explícitamente. |
| Integraciones reales (`-m live`, sin Ignav) | **9/9 OK** | Open-Meteo, BCE, geocodificación, POI, Wikipedia/Commons, GOV.UK, Transitous, aeropuertos, Xotelo. Ignav no se re-ejecutó para no gastar cuota (verificado en vivo el 08-12). |
| Claves configuradas en local | Solo Ignav (proveedores) | Sin OpenAI, Duffel, LiteAPI, Viator, APNs. |
| Tablas | **30** (no 31) | `grep __tablename__ app/models.py`. |
| Componentes visuales tipados | **14** | `app/agents/components.py`. |
| Xcode local | **27.3** (antes 27.2) | GitHub sigue con 26.6 como máximo. |
| Simuladores | **Ninguno** en el equipo | Ya no existen los 12 dispositivos de diciembre. Para las capturas se creará uno temporal identificado y se borrará al terminar. |
| Laya / Jev | Laya y Jev son los motores local y en la nube de «Meridian» (`~/Projects/Job-search`, MIT, mismo autor) | Patrones reutilizables en §4. |

## 2. Problemas detectados que contradicen los requisitos de la Fase 2

1. **El presupuesto suma estimaciones.** `optimise_budget` usa `total_cost.total_estimate` (billete + traslado estimado
   por distancia) como importe del vuelo, y `within_budget` se calcula aunque haya partidas obligatorias sin precio. El
   ejemplo de Lisboa (313 € + 230 € + 16 € estimados = 559 €) es exactamente lo que el §7.3 prohíbe.
2. **No hay un protocolo de evidencias unificado.** Cada oferta tiene proveedor, URL, hora y un nivel
   (`live/cached/observed/estimate/unverified`), pero no unidad de precio, completitud (impuestos/tasas),
   disponibilidad verificada frente a informada, capacidad de reserva ni caducidad efectiva comparable.
3. **«Disponible» se infiere de un metabuscador.** Xotelo marca `availability=available` cuando hay tarifas; eso es
   disponibilidad *informada*, no verificada.
4. **Sin control de cuota de proveedores.** Ignav tiene 1.000 peticiones; solo hay caché de 15 min, sin contador,
   presupuesto por tarea ni circuit breaker.
5. **Los tests dependían del `.env` del desarrollador** (corregido hoy, ver §1).
6. **Búsqueda de vuelos limitada**: un aeropuerto por ciudad (el más cercano), sin aeropuertos alternativos,
   fechas flexibles ni multidestino en el motor de investigación.
7. **Alojamiento con una sola fuente con precio** (Xotelo) y sin plan B en localidades pequeñas.
8. **Actividades, coches, traslados y restaurantes sin precios reales**: solo lugares (Wikipedia/OSM) y enlaces.
9. **Reservas**: un único flujo (Duffel) probado con respuestas simuladas; sin idempotencia explícita, sin
   coordinación de reservas múltiples ni recuperación de fallos parciales.
10. **IA**: OpenAI implementado pero sin ninguna llamada real; el modo por reglas actúa cuando no hay clave.

## 3. Matriz de cobertura (estado real)

Leyenda: **R** verificado con servicio real · **S** verificado en sandbox · **M** solo con simulaciones/fixtures ·
**P** parcial · **B** bloqueado por cuenta/credencial/aprobación externa · **—** no existe.

| Capacidad | Estado | Evidencia / bloqueo |
|---|---|---|
| Vuelos: tarifas reales (Ignav) | R | Live test 08-12; plan real Londres→Lisboa. |
| Vuelos: reserva (Duffel) | M · B | Falta token de prueba de Duffel. |
| Vuelos: fechas flexibles / aeropuertos alternativos / multidestino | — | A implementar (Ignav `cheapest-dates`, áreas metropolitanas). |
| Hoteles: tarifas por web (Xotelo) | R · P | Cobertura limitada (sin ID de Tripadvisor en Wikidata). |
| Hoteles: reserva (LiteAPI / Duffel Stays) | M · B | Faltan claves. |
| Apartamentos / alquileres vacacionales | — | Sin fuente autorizada todavía. |
| Actividades con precio y disponibilidad | B | Viator (clave de afiliado), GYG (aprobación). |
| Trenes/buses: horarios | R | Transitous. |
| Trenes/buses: tarifas y reserva | — | Sin integración autorizada. |
| Coches, traslados, taxis | — | |
| Restaurantes: descubrimiento | R | OSM + Apple Maps en el dispositivo. |
| Restaurantes: mesas disponibles | — | |
| Requisitos de entrada / avisos | R | GOV.UK. |
| Clima | R | Open-Meteo. |
| Seguimiento de vuelos | — | Sin fuente licenciada; no se simula. |
| Lectura de precios en la app («Visto en la web») | M | Solo páginas sintéticas. |
| Investigación en segundo plano (jobs + SSE) | P | Jobs persistentes y SSE; falta reanudación tras reinicio, notificación al terminar, límites de coste por tarea. |
| Optimización global (combinaciones) | P | Producto cartesiano vuelo × hotel con presupuesto; sin traslados reales, perfiles ni alternativas diferenciadas. |
| Presupuesto honesto | P | Ver §2.1. |
| Asistente OpenAI | B | Sin clave; nunca se ha hecho una llamada real. |
| Componentes visuales (14) | M | Hidratación probada en tests. |
| Importación de reservas (JSON-LD, PDF, EML, OCR) | M · P | Reenvío de correo sin MX. |
| Widgets, Live Activities, Siri, Wallet, Face ID, drag & drop, vídeo | P | Compilados; no probados a mano. |
| Share Extension | — | |
| Colaboración (invitaciones, roles, votos, gastos) | M | Probado en la API con 3 usuarios simulados. |
| Infraestructura fuera del Mac | — | Solo `localhost`. |
| TestFlight | B | Sin firmar ni subir; requiere tu confirmación. |

## 4. Reutilizable desde Meridian (MIT, mismo autor)

- Cliente HTTP endurecido (`validate_public_url`/`fetch`): solo IPs públicas, IP fijada, redirecciones revalidadas,
  límite de tamaño → cliente común de proveedores.
- Estados de salud por fuente (HEALTHY/PARTIAL/EMPTY/RATE_LIMITED/ACCESS_DENIED/TIMEOUT/FAILED) con evidencia de cada
  escaneo → salud de proveedores y Developer Studio.
- Enfriamiento por host y parada al primer 429 → control de cuota y circuit breaker.
- Hechos con estado de verificación, ventana de validez y «sin conjeturas ante conflicto» → protocolo de evidencias.
- Aprobaciones de un solo uso ligadas a una huella de los valores exactos + `HumanRequired` → confirmación de reservas.
- Libro de gasto con reserva del peor caso antes de llamar al modelo → límite mensual de IA.
- `sanitize_untrusted_text` + etiquetado de contenido no confiable → defensa contra inyección en páginas y correos.

## 5. Plan de resolución (orden de esta sesión)

1. **Evidencias y presupuesto honesto** (núcleo, sin dependencias externas): protocolo `Evidence` en cada oferta,
   niveles de verificación del §7.2, presupuesto con subtotal verificado / impuestos pendientes / sin precio /
   reservado / gastado, y estimaciones solo bajo petición y nunca sumadas.
2. **Provider factory**: registro con capacidades y permisos documentados, cuotas persistentes (Ignav), presupuesto
   de consultas por tarea, circuit breaker, feature flags, procedencia y tests de contrato.
3. **Cobertura**: vuelos flexibles y aeropuertos alternativos con presupuesto de cuota; descubrimiento de hoteles sin
   depender de Xotelo; traslados aeropuerto↔hotel con horarios reales y precio pendiente si no se puede verificar;
   proveedores nuevos según la investigación (`docs/research/`).
4. **Agente en segundo plano**: tareas persistentes reanudables, progreso real, límites de coste, notificación, y
   optimizador de combinaciones con alternativas (más barata, más cómoda, mejor relación…).
5. **Motor de reservas**: idempotencia, coordinador multi-reserva con orden por riesgo y recuperación de fallos
   parciales; probado con un proveedor sandbox simulado y listo para Duffel/LiteAPI en cuanto haya claves.
6. **Rediseño** «Modern Travel Journal»: sistema de diseño, temas por destino, pantallas principales.
7. **Developer Studio** y nuevos componentes visuales.
8. **CI endurecida** (acciones fijadas por SHA, tests de contrato, backend e2e), despliegue (configuración y guía),
   documentación e informe final.

Lo que necesita una cuenta o aprobación tuya se agrupa en `docs/PHASE_2_FINAL_REPORT.md` en una sola lista.
