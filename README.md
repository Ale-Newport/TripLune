# TripLune

**Compañero de viajes con IA para iPhone**: descubrir, planificar y reservar, vivir el viaje y recordarlo.
App nativa SwiftUI (iOS 26+) + backend FastAPI con investigación autónoma sobre datos reales.

- Planificación por conversación, botones, mapas y calendarios — la IA nunca inventa precios, horarios ni
  disponibilidad: cada dato muestra su fuente, cuándo se comprobó y si es en vivo, reciente, estimado o sólo un enlace.
- Investigación paralela de vuelos, trenes reales, alojamientos, lugares, clima y requisitos oficiales, con
  comparación multicriterio (coste total incluidos traslados, duración, comodidad, ubicación, flexibilidad).
- Itinerario día a día con rutas, conflictos, optimización geográfica, versiones A/B, calendario y mapa sincronizados.
- Modo viaje («Hoy»), replanificación por lluvia, documentos y reservas offline, alertas.
- Grupos: invitaciones, roles, votaciones, comentarios, gastos compartidos con liquidación sugerida.
- Recuerdos: fotos organizadas por día/lugar sin subir la fototeca, diario, mapa de ruta y vídeo recap exportable.
- Funciona sin IA (intérprete por reglas ES/EN) y sin conexión para todo lo ya guardado.

## Empezar

```bash
make setup      # dependencias, bases de datos, migraciones, proyecto Xcode
make api        # backend en http://127.0.0.1:8000  (docs: /docs)
open ios/TripLune.xcodeproj   # ejecutar en simulador o iPhone
scripts/setup_keys.sh         # asistente: claves de proveedores, comprobadas y guardadas en backend/.env
scripts/setup_keys.sh --cloud # además Neon, Upstash, R2 y Render para el servidor en la nube
```

Guía completa: [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Documentación

| Documento | Contenido |
|---|---|
| [docs/STATUS.md](docs/STATUS.md) | **Estado honesto**: qué está implementado, qué se ha probado y qué depende de terceros |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Arquitectura, modelo de datos, sincronización, IA, seguridad |
| [docs/PROVIDERS_SETUP.md](docs/PROVIDERS_SETUP.md) | Configurar proveedores (Duffel, LiteAPI, Viator…) y OpenAI / Sign in with ChatGPT |
| [docs/TESTFLIGHT.md](docs/TESTFLIGHT.md) | Instalar en iPhone, archivar y subir a TestFlight |
| [docs/USER_GUIDE.md](docs/USER_GUIDE.md) | Guía de uso de la app |
| [docs/COMPETITOR_RESEARCH.md](docs/COMPETITOR_RESEARCH.md) | Investigación de 14 apps de referencia |
| [docs/INTEGRATIONS_RESEARCH.md](docs/INTEGRATIONS_RESEARCH.md) | APIs de viaje: acceso, sandbox, términos |
| [docs/OPENAI_INTEGRATION_RESEARCH.md](docs/OPENAI_INTEGRATION_RESEARCH.md) | Sign in with ChatGPT y Responses API |

## Pruebas

```bash
make test         # backend (sin red)
make test-live    # backend contra proveedores reales
make ios-test     # unitarios iOS
make ios-uitest   # interfaz iOS
```

Los secretos nunca van en Git: copia `backend/.env.example` a `backend/.env`.
