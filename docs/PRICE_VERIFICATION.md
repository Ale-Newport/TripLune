# Verificación de precios y disponibilidad (Travel Evidence Protocol)

Código: `backend/app/services/evidence.py` · Control de proveedores: `backend/app/providers/control.py` ·
Tests: `backend/tests/test_evidence.py`, `backend/tests/test_control.py`.

## Regla

Ningún precio, disponibilidad u horario que TripLune muestra procede del modelo de IA. Cada oferta guarda un registro
`Evidence` construido **por el servidor** a partir de lo que devolvió el adaptador del proveedor. El modelo solo puede
citar ofertas por su referencia (`offer:N`); si cita una referencia que no existe, se descarta (`dropped_refs`) y las
cifras que escriba sin referencia se marcan como «sin verificar» (`flagged_amounts`).

## Campos (`offers.evidence`, JSONB)

| Campo | Significado |
|---|---|
| `provider_id`, `offer_id` | Origen y su identificador. |
| `source_url`, `booking_url` | Página de la que procede y página donde se compra. |
| `search_parameters` | Parámetros exactos de la búsqueda (fechas, viajeros, habitaciones, moneda). |
| `start_date`, `end_date`, `traveler_count` | Para qué fechas y cuántos viajeros vale el precio. |
| `currency`, `base_price`, `known_taxes`, `known_fees`, `total_price` | Importe. Lo que el proveedor no da queda en `null` y aparece en `unknown_fields`. |
| `unit_price`, `pricing_unit`, `priced_units` | Unidad original (total, por persona, por noche, por habitación y noche…) y cómo se obtuvo el total. |
| `price_completeness` | `complete` (impuestos incluidos según el proveedor), `excludes_taxes`, `unknown` (puede haber impuestos). |
| `availability_status` | `confirmed` (un proveedor con reserva lo confirma), `reported` (lo muestra un comparador o una web), `unknown`, `unavailable`. |
| `price_checked_at`, `availability_checked_at`, `expires_at` | Cuándo se obtuvo de verdad (la hora de la caché, no la de la respuesta) y hasta cuándo vale. |
| `verification_level` | Ver abajo; se evalúa en el momento de leer (una oferta caducada pasa a `expired`). |
| `booking_capability` | `direct` (API con reserva), `assisted` (checkout del vendedor con los datos rellenos), `link_only`, `manual`. |
| `cancellation_policy`, `notes` | Condiciones y avisos («la disponibilidad la confirma el vendedor al pagar»). |

## Niveles

De más a menos fuerte: `booked` → `quote_confirmed` → `availability_verified` → `price_checked` → `price_reported` →
`observed` → `no_price`. Estados negativos: `expired`, `unavailable`. `planning_estimate` no es un precio comercial.

`sandbox` (entre `observed` y `no_price`) marca resultados del **entorno de pruebas** de un proveedor (Duffel en modo
test, LiteAPI con clave `sand_`). Sus precios y disponibilidad **no son reales**: la evidencia no lleva precio, nunca
entran en presupuestos, propuestas ni en las cifras «conocidas» que el control de importes acepta del modelo, y la
app los muestra como «Precio de prueba». Sirven solo para probar el flujo de reserva.

| Fuente | Nivel |
|---|---|
| Duffel / LiteAPI en modo test o sandbox | `sandbox` (nunca un precio) |
| Duffel / LiteAPI en producción devuelven la oferta como reservable | `availability_verified` |
| Re-cotización antes de reservar (Duffel; prebook de LiteAPI) | `quote_confirmed` |
| Ignav con estado `verified`, Xotelo, Viator tras comprobar fecha | `price_checked` (Viator: `availability_verified`) |
| Ignav `unverified` u otra caché de un comparador | `price_reported` |
| Leído en la web del vendedor dentro de la app | `observed` |
| Enlaces de búsqueda | `no_price` |

## Presupuesto

`optimise_budget` (planes) separa:

- `verified_subtotal`: precios comprobados con el proveedor para esas fechas y viajeros.
- `reported_subtotal`: precios de comparadores o webs sin re-comprobar.
- `taxes_pending`: partidas cuyo precio puede no incluir impuestos o tasas.
- `unpriced`: partidas obligatorias sin precio (trayectos, alojamiento, **traslados del aeropuerto**).
- `booked`, `spent`: reservado y gastado (en el viaje: `GET /v1/trips/{id}/budget`).
- `status`: `within` (todo obligatorio comprobado, completo y dentro), `within_so_far`, `likely_over`, `over`,
  `undetermined`, `no_budget`. `within_budget` solo es `true` con `within` y `false` con `over`.

Ejemplo Lisboa: vuelo 313 € + hotel 230 € → **543 € comprobados**; el hotel figura en `taxes_pending` y los dos
traslados del aeropuerto en `unpriced`. Estado `within_so_far`, no «dentro del presupuesto». La estimación de 16 € ya no
se suma: solo aparece, separada y etiquetada, si se pide (`include_estimates`).

El tiempo de acceso al aeropuerto (estimación de *tiempo*, sin precio) sigue sirviendo para ordenar vuelos (Ciampino
frente a Fiumicino), pero nunca modifica el precio.

## Caducidad y re-comprobación

- Validez por defecto si el proveedor no da caducidad: 20 min (cotización), 30 min (comprobado), 6 h (reportado),
  60 min (visto en web).
- La caché guarda la hora real de obtención; una respuesta en caché nunca se presenta como «comprobada ahora».
- Antes de reservar, `POST /v1/offers/{id}/checkout/prepare` re-comprueba **sin caché** (`control.purpose("recheck")`) y
  crea una fila nueva enlazada a la anterior (`supersedes`), con su propia evidencia.

## Cuotas

Ignav: 1.000 peticiones (configurable con `TRIPLUNE_IGNAV_QUOTA_LIMIT` / `_PERIOD`). Se reservan 50 para
re-comprobaciones antes de reservar; cada trabajo de investigación puede gastar como máximo 12
(`TRIPLUNE_IGNAV_JOB_LIMIT`). Las respuestas en caché no gastan cuota. TripLune cuenta las peticiones que envía desde
que existe el contador: las ~8 usadas antes no constan.
