# Desarrollo local

## Requisitos
- macOS con Xcode 27.2+ y simuladores iOS 26/27, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
- Python 3.12 con [uv](https://docs.astral.sh/uv/), PostgreSQL 15+ y Redis 7+ (`brew install postgresql@17 redis`,
  `brew services start postgresql@17 redis`).

## Puesta en marcha

```bash
make setup     # uv sync, crea bases triplune y triplune_test, .env desde el ejemplo, migraciones, proyecto Xcode
make api       # API en http://127.0.0.1:8000 (OpenAPI en /docs)
make worker    # sólo si TRIPLUNE_JOB_RUNNER=arq (cola Redis + cron diario de alertas de precio)
make ios       # compila la app para el simulador
open ios/TripLune.xcodeproj   # o ejecuta desde Xcode
```

En el simulador la app usa `http://127.0.0.1:8000` por defecto. Para iniciar sesión en desarrollo:
*Perfil → Conexión → Developer sign-in* (sólo en builds Debug y si el servidor no está en producción). Sign in with
Apple funciona en dispositivos reales con la capacidad activada.

Sin servidor, la app sigue funcionando en local: viajes, itinerario, mapa, calendario, documentos, gastos,
recuerdos, herramientas y widgets. Lo que necesita servidor lo explica en pantalla.

## Pruebas

```bash
make test        # backend: lógica + API con proveedores simulados (respx, fakeredis) — sin red
make test-live   # backend contra proveedores reales de datos abiertos (red)
make ios-test    # tests unitarios iOS (Swift Testing)
make ios-uitest  # tests de interfaz XCUITest en el simulador
```

Argumentos de lanzamiento útiles para la app: `-uiTesting` (almacén en memoria), `-skipOnboarding`,
`-seedDemo` (crea el viaje «Demo · …»).

## Estructura

```
backend/   FastAPI (app/{api,agents,providers,services,jobs}), migraciones Alembic, tests
ios/       project.yml (XcodeGen), TripLune/ (app), TripLuneWidgets/, Shared/, TripLuneTests/, TripLuneUITests/
docs/      investigación, arquitectura, proveedores, TestFlight, estado
scripts/   dev.sh, fetch_airports.py, make_icon.py
```

## Convenciones
- Backend: `ruff` (line-length 120), tipado, sin secretos en Git, todo proveedor nuevo como adaptador con
  procedencia (`OfferData.verification`, `checked_at`, `url`).
- iOS: Swift 6 con aislamiento por defecto `MainActor`; tipos de valor que cruzan actores como `nonisolated`;
  tras editar entidades sincronizables `entity.touch("campo")` + `SyncEngine.shared.schedule(context)`.
- Textos en inglés como fuente del String Catalog (`Localizable.xcstrings`) con traducción al español.
