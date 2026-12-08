# Backlog por fases

Leyenda: ✅ hecho y probado · 🟡 hecho, pendiente de verificación externa (credenciales/cuenta) · ⏭️ siguiente iteración

## Fase 1 — Investigación y arquitectura ✅
- ✅ Investigación de 14 apps (`COMPETITOR_RESEARCH.md`), integraciones (`INTEGRATIONS_RESEARCH.md`),
  OpenAI/SIWC (`OPENAI_INTEGRATION_RESEARCH.md`).
- ✅ Arquitectura (`ARCHITECTURE.md`), modelo de datos (31 tablas, migración Alembic), guía de proveedores.

## Fase 2 — App iOS base ✅
- ✅ Proyecto XcodeGen (app, widgets, tests unitarios, tests UI), iOS 26+, Swift 6.
- ✅ Sistema de diseño «Lune», icono original, modo claro/oscuro, Dynamic Type, VoiceOver.
- ✅ Onboarding progresivo; Inicio; Explorar; Viajes (lista, creación, detalle, itinerario, calendario, mapa).
- ✅ SwiftData offline-first + `SyncEngine` con merge por campo.

## Fase 3 — IA y búsqueda autónoma ✅ / 🟡
- ✅ Orquestador con herramientas tipadas, límites, cancelación, fallback por reglas ES/EN.
- ✅ Pipeline de investigación paralelo con datos reales abiertos (probado en vivo: Lisboa, Japón multiciudad).
- ✅ Scoring multicriterio, coste total con traslados, optimización de presupuesto, borrador diario, conflictos.
- ✅ Componentes visuales tipados con hidratación verificada y guardia de importes.
- 🟡 OpenAI Responses API real (script `backend/scripts/verify_openai.py` listo; falta clave).
- 🟡 Duffel / LiteAPI / Viator en vivo (adaptadores listos; faltan claves).
- 🟡 Sign in with ChatGPT (preview en el dispositivo; requiere cuenta y no está documentado para iOS).

## Fase 4 — Reservas y asistencia ✅ / 🟡
- ✅ Estados de reserva, checkout en dos fases con re-precio y confirmación exacta; enlaces de proveedor.
- ✅ Importación (JSON-LD, PDF, EML, texto, OCR en el dispositivo), duplicados, confianza por campo.
- ✅ Documentos offline, panel Hoy, replanificación por lluvia, notificaciones locales, alertas de precio (cron).
- 🟡 Push APNs (falta clave .p8); correo entrante (falta proveedor MX/webhook).

## Fase 5 — Colaboración y recuerdos ✅
- ✅ Invitaciones, roles, votaciones, comentarios, auditoría, enlaces privados (JSON + página web).
- ✅ Gastos compartidos y liquidación; presupuesto por categoría/día.
- ✅ Fotos (sin subir la fototeca), diario, mapa de ruta, collage, vídeo recap MP4, estadísticas, widgets, Live Activity.
- ✅ Siri/Atajos (App Intents).

## Fase 6 — Calidad y distribución ✅ / ⏭️
- ✅ Tests backend (unitarios + API + en vivo), tests iOS (unitarios + UI), lint.
- ✅ Manifiesto de privacidad, ExportOptions, guía TestFlight; compilación Release para dispositivo.
- ⏭️ Subida a App Store Connect (requiere tu confirmación: registra App IDs y sube builds a tu cuenta).

## Siguientes iteraciones (priorizadas)
1. Activar proveedores con precio (Duffel test → LiteAPI sandbox → Viator) y validar en vivo cada flujo de reserva.
2. Desplegar backend (PostgreSQL + Redis gestionados, worker arq, HTTPS) y apuntar la app a producción.
3. Instancias propias de Overpass/Nominatim y MOTIS con feeds con licencia (uso comercial).
4. WeatherKit en iOS (activar capacidad) como fuente principal de clima en producción.
5. Extensión para compartir (Share Sheet) → importar confirmaciones y fuentes de inspiración desde otras apps.
6. Seguimiento de vuelos en tiempo real con un proveedor con licencia (p. ej. AeroDataBox/FlightAware) para cambios
   de puerta/retrasos; hoy sólo se notifican cambios confirmados que lleguen por importación.
7. Colaboración en tiempo real (WebSocket) sobre el mismo modelo de merge por campo.
