# Investigación: integración de OpenAI e infraestructura de hosting (Fase 2)

Fecha: **2026-12-21**. Alcance: (A) cómo pueden usar IA los usuarios de TripLune con OpenAI y (B) dónde alojar el backend para que la app funcione sin el Mac del propietario.

## 0. Método y convenciones

- Fuentes: documentación y páginas de precios **oficiales**, leídas el 2026-12-21. Cada URL está en la sección de la afirmación y en §C.
  - En OpenAI se leyeron los gemelos `.md` de `developers.openai.com`.
  - En Apple se leyó el JSON de `developer.apple.com/tutorials/data/...`, porque la web se renderiza con JavaScript.
- Este documento amplía y actualiza `docs/OPENAI_INTEGRATION_RESEARCH.md` (2026-11-29). No lo sustituye: el detalle de OAuth (endpoints, parámetros, refresco y revocación) sigue allí.
- Etiquetas usadas:
  - **[CONFIRMADO]**: dicho literalmente en una fuente primaria en esta fecha.
  - **[NO CONFIRMADO]**: la fuente no lo dice, o es ambiguo.
  - **[INFERENCIA]**: deducción propia a partir de lo documentado.
  - **[ESTIMACIÓN]**: cálculo propio a partir de los precios de lista, con las hipótesis indicadas.
- No se creó ninguna cuenta, no se envió ningún formulario y no se introdujo ninguna credencial. El contenido web se trató como datos.

## Resumen ejecutivo

1. **"Sign in with ChatGPT" (SIWC) existe, pero para una app comercial no es autoservicio.**
   - La identidad (login) está en "limited trial" para socios comerciales seleccionados, con lista de espera.
   - El uso del plan de ChatGPT (inferencia facturada al plan del usuario) está abierto a apps **open-source y alojadas localmente**. Las apps "paid or remotely hosted" deben pedirlo con el formulario de interés.
   - **Novedad desde noviembre:** hay una guía oficial de iOS y Android, pero **solo para identidad**. No documenta el uso del plan desde móvil.
2. **Una suscripción de ChatGPT no incluye la API** [CONFIRMADO]. La única forma de que el usuario pague con su plan es SIWC con uso del plan, y solo en apps elegibles.
3. **BYOK (el usuario aporta su API key).** OpenAI no lo autoriza ni lo prohíbe explícitamente para apps de terceros. Las cláusulas más cercanas son:
   - "OpenAI does not support the sharing of API keys."
   - Services Agreement §3.3(g): no "transfer API keys … with a third party".

   Tratar el BYOK como opción avanzada, con la key solo en el dispositivo o cifrada en el backend, y documentar el riesgo.
4. **Modelos actuales:**
   - Recomendado por defecto: `gpt-6.2-sol` ($2 de entrada, $10 de salida por 1M de tokens).
   - Barato: `gpt-6-luna` ($0.10 / $0.50).
   - El nuevo buque insignia es `gpt-6.3-astra` ($8 / $40).
   - Desde GPT-5.6, las **escrituras de caché se cobran a 1,25× el precio de entrada**, y `backend/app/agents/llm.py` no lo contabiliza.
5. **Hosting recomendado (producción):**
   - Render, región Frankfurt: API + worker arq + worker de navegador + Key Value.
   - Neon Launch en AWS Frankfurt.
   - Cloudflare Free (DNS, HTTPS, WAF) + R2.
   - Sentry y PostHog en sus regiones UE (planes gratuitos).
   - APNs directo.
   - **Coste: ≈55–95 USD/mes** sin contar OpenAI [ESTIMACIÓN]. Una alternativa barata con Railway cuesta ≈15–45 USD/mes.
6. **Hallazgos de compatibilidad con el código actual:**
   - El worker arq sondea Redis cada 0,5 s (~5 M comandos/mes por worker). Eso descarta el plan gratuito de Upstash.
   - asyncpg no acepta `sslmode`: la URL de Neon necesita `ssl=require`.
   - El pooler de Neon (PgBouncer) exige nombres únicos de prepared statements con asyncpg.
   - El almacenamiento local `./var/storage` no sirve en un PaaS (disco efímero): hay que pasar a R2.
   - Render no permite que un *background worker* reciba tráfico privado. El worker de navegador debe consumir una cola, no exponer HTTP.

---

# Parte A — OpenAI

## A.1 "Sign in with ChatGPT" (SIWC)

### A.1.1 Qué concede

| Capacidad | Qué obtiene la app | Scopes | Fuente |
|---|---|---|---|
| Identidad (login) | ID token OIDC con `sub` estable, nombre, email y foto. "Identity scopes don't grant access to ChatGPT conversations or OpenAI API resources." | `openid profile email` | https://developers.openai.com/siwc/quickstart.md |
| Uso del plan de ChatGPT | Access token OAuth para llamar a la **Responses API** facturando al plan del usuario. "It doesn't grant access to the user's API key or conversations." | `offline_access resource.invoke chatgpt.tokens.use.direct` (+ identidad) | https://developers.openai.com/siwc/quickstart.md, https://developers.openai.com/siwc/token-sharing-open-source/sign-in.md |

Respuesta corta a "¿solo identidad o acceso al modelo?": **son dos permisos distintos**. El login no da acceso al modelo. El uso del plan requiere scopes adicionales que el usuario autoriza aparte [CONFIRMADO].

### A.1.2 Disponibilidad y elegibilidad (2026-12-21)

- Identidad: "Sign in with ChatGPT is currently available to selected commercial partners through a limited trial." [CONFIRMADO, quickstart]
- Client ID: "currently offered to a select group of commercial partners. To join the waitlist, complete the Sign in with ChatGPT interest form" (https://openai.com/form/sign-in-with-chatgpt-interest/). Para gestionarlo hace falta ser *owner* de la organización o tener el permiso **OAuth apps → Manage**. Si no aparece "OAuth apps", "Sign in with ChatGPT probably isn't enabled for your organization." [CONFIRMADO, https://developers.openai.com/siwc/request-client-id.md]
- Uso del plan: "ChatGPT plan usage is available to all open-source partners and selected private clients." Para "a paid or remotely hosted app" hay que rellenar el formulario de interés. [CONFIRMADO, quickstart y https://developers.openai.com/siwc/token-sharing-open-source.md]
- Planes de usuario elegibles. Las fuentes no coinciden [NO CONFIRMADO cuál prevalece]:
  - Docs de desarrollador: "Eligible ChatGPT Plus and Pro users".
  - Help Center: "Go, Plus, Pro, and Business" en apps comerciales participantes (https://help.openai.com/en/articles/20001542-using-your-chatgpt-plan-in-other-apps-and-sites).
- Lo que ve el usuario (Help Center) [CONFIRMADO]:
  - El uso consume la cuota de su plan.
  - Puede fijar un límite semanal por app ("An app limit is a cap - not a separate pool of usage").
  - Los créditos están desactivados por defecto.
  - Para desconectar: *Settings > Security and login > Login connections*.
  - Cerrar sesión en la app no revoca la autorización.

**Situación de TripLune:**
- El repositorio es público, pero **no tiene fichero LICENSE**, así que legalmente no es "open-source" (comprobado con `gh repo view`: `licenseInfo: null`).
- Si se distribuye por TestFlight o App Store con un backend operado por el propietario, encaja mejor en "remotely hosted" que en "locally hosted" [INFERENCIA].
- Para producción comercial: **formulario de interés** (lo decide y lo envía el propietario).

### A.1.3 Integración en una app iOS nativa (identidad)

Fuente: https://developers.openai.com/siwc/native-mobile.md (nueva respecto a la investigación de noviembre). [CONFIRMADO salvo donde se indica]

- **Navegador del sistema obligatorio:** `ASWebAuthenticationSession`. Nada de `WKWebView`: "Authorization servers can reject sign-in requests from embedded web views." "The standard OAuth app review applies."
- **Redirect HTTPS (Universal Link).** Desde iOS 17.4, `ASWebAuthenticationSession` acepta un callback HTTPS. TripLune apunta a iOS 26.0 (`ios/project.yml`), así que puede usarlo. Requisitos:
  - Associated Domains `applinks:` y `webcredentials:`.
  - La ruta del callback en `/.well-known/apple-app-site-association`.
- **Dos patrones:**
  1. *Directo a la app*: cliente público (sin secret), PKCE, e intercambio en el dispositivo con "an SDK that complies with OAuth 2.0 and OpenID Connect (OIDC)".
  2. *A través del backend*: el backend recibe el código en su callback HTTPS, valida `state`, intercambia con el verifier PKCE y verifica el ID token. Después emite **su propio código de un solo uso** y la app lo canjea por HTTPS. En este patrón, el callback de la sesión debe ser el *app link final*: "Matching the website callback can end the session before the app receives the backend's one-time code."
- `state`, nonce y verifier PKCE nuevos en cada intento; `S256`.
- "OpenAI currently has no dedicated iOS or Android SDK or sample for this flow."
- **No cubre:** custom URL schemes, uso del plan desde móvil ni almacenamiento de tokens (Keychain). [NO CONFIRMADO]

**Recomendación para TripLune (si se obtiene client ID):** patrón 2, a través del backend.
- El backend ya emite JWT propios y vincula identidades (Sign in with Apple).
- Clave de la identidad externa: `(issuer, client_id, sub)`. Enlazar por email solo si `email_verified` es verdadero (ver la investigación anterior §1.3).
- Mantener Sign in with Apple como login principal: la pauta 4.8 de App Review se cita en `docs/OPENAI_INTEGRATION_RESEARCH.md` §2.2.

### A.1.4 Uso del plan desde el iPhone: riesgo del enfoque actual

- La guía de uso del plan solo admite un callback **loopback HTTP**: "Use an HTTP loopback callback on `127.0.0.1` from initial registration onward. … Do not substitute with `localhost`." No menciona móviles, custom schemes ni universal links. [CONFIRMADO, https://developers.openai.com/siwc/token-sharing-open-source/sign-in.md]
- Tokens: "protected local or self-hosted runtime storage", con ficheros `0600` y escritura atómica. En iOS lo equivalente sería el Keychain [INFERENCIA].
- **Lo que hace hoy TripLune:**
  - `ios/TripLune/AI/LoopbackServer.swift` levanta un listener en `127.0.0.1:<puerto>` dentro del iPhone.
  - `backend/app/agents/providers.py` declara que en modo `siwc` el iPhone habla directamente con OpenAI y llama a las herramientas de TripLune.

  Técnicamente encaja con la letra de la guía (loopback, tokens solo en el dispositivo). Pero **un listener loopback en iOS no está documentado ni garantizado**, y la elegibilidad (open-source o local) es dudosa para una app distribuida. [INFERENCIA] No dar por verificado este modo hasta probarlo con una cuenta real y confirmarlo con OpenAI.
- Restricciones de la ruta de plan (https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations.md) [CONFIRMADO]:
  - Obligatorio `store: false` y `stream: true`.
  - Sin `previous_response_id` por HTTP: hay que reenviar el historial.
  - Rechazados: `role: "system"`, `temperature`, `max_output_tokens`, `metadata`, `safety_identifier`, `user`, `truncation`, `background`, `conversation`, `prompt`, `prompt_cache_retention`…
  - Function/custom tools **agrupadas en namespaces** (o `additional_tools`). `web_search` queda "subject to model and account/workspace policy".
  - Sin generación de imágenes, file search, Code Interpreter, computer use, MCP alojado ni `tool_search`.
  - Sin entrada de audio o vídeo y sin la API de transcripción.

## A.2 ¿La suscripción de ChatGPT incluye acceso a la API?

**No.** [CONFIRMADO] https://help.openai.com/en/articles/6950777-what-is-chatgpt-plus:
- "Not included: API usage is separate and billed independently."
- "This is different from API usage billed to an OpenAI API account, which is not included in Plus."

El único puente es SIWC con uso del plan (A.1). No es una API key: es un token OAuth restringido a `/v1/responses` con las limitaciones de A.1.4.

## A.3 Responses API: lo esencial para un agente con herramientas y streaming

Fuentes:
- https://developers.openai.com/api/docs/guides/function-calling.md
- https://developers.openai.com/api/docs/guides/streaming-responses.md
- https://developers.openai.com/api/docs/guides/background.md
- https://developers.openai.com/api/docs/guides/agents.md

Todo [CONFIRMADO] salvo indicación.

**Bucle del agente**
- Enviar `tools`. Añadir al `input` **todos** los items de salida, incluidos los de razonamiento: "any reasoning items returned in model responses with tool calls must also be passed back with tool call outputs".
- Por cada `function_call`, ejecutar y añadir un `function_call_output` con su `call_id`. Repetir hasta que no haya más llamadas.
- Imponer **plazo y máximo de llamadas** desde la aplicación: "Your application enforces the limits for custom functions across turns."

**Definición de herramientas**
- `{"type":"function","name","description","parameters":<JSON Schema>,"strict":true}`.
- Strict exige `additionalProperties:false` y todas las propiedades en `required`. Los opcionales se expresan con `"null"` en el tipo. "We recommend always enabling strict mode."
- **Namespaces** (`type:"namespace"`) para agrupar por dominio. Además, es el formato que exige la ruta del plan de ChatGPT.
- `tool_choice`: `auto | required | none | función concreta | allowed_tools`. `allowed_tools` restringe sin cambiar la lista y **preserva la caché del prompt**.
- "Aim for fewer than 20 functions available at the start of a turn." Lo poco usado se marca con `defer_loading: true` y se añade `tool_search` ("Only `gpt-5.4` and later models support `tool_search`"). Ojo: `tool_search` **no** está disponible en la ruta del plan.

**Streaming**
- `stream: true` emite eventos tipados por SSE:
  - `response.created`
  - `response.output_text.delta` / `.done`
  - `response.output_item.added`, que trae el nombre y el `call_id` de la función
  - `response.function_call_arguments.delta` / `.done`
  - `response.completed`, `response.incomplete`, `response.failed`, `error`
- "Keep streamed text provisional until you receive `response.completed`." Además, "The iterator can return without an exception even when the response is unfinished."
- Reanudación: solo en *background mode* creado con `stream: true`, pasando el último `sequence_number` como `starting_after`.

**Background mode**
- `background: true`; consulta por `id` o webhook `response.completed`; `/cancel` es idempotente.
- Almacena temporalmente aunque `store:false`.
- Ventanas `2h` y `8h`, un 30 % y un 40 % más baratas (beta y en modelos concretos), sin streaming.
- Interesante para la investigación nocturna de alertas de precio [INFERENCIA]. No es compatible con la ruta del plan (`background` no está soportado allí).

**Estado**
- Para ser compatible con los tres modos (clave gestionada, BYOK y plan): **historial completo en `input` con `store:false`**, como ya hace `llm.py`.
- Para **nuevas organizaciones**, `store` es `false` por defecto. Las respuestas almacenadas se retienen 30 días; los logs de abuso, hasta 30 días (https://developers.openai.com/api/docs/guides/your-data.md).

**safety_identifier**
- Recomendado: un identificador estable por usuario final, hash del ID interno, de ≤128 caracteres. Permite a OpenAI bloquear a un usuario concreto en vez de a toda la organización (https://developers.openai.com/api/docs/guides/safety-best-practices.md).
- **No soportado** en la ruta del plan.

**Agentes: opciones**
- Responses API: el bucle lo escribes tú (lo que hace TripLune).
- Agents SDK (Python/TS): bucle, handoffs y tracing dentro de la app.
- Agents API: agente gestionado por OpenAI con el harness de Codex.

Recomendación: seguir con **Responses + bucle propio**. Es lo único que funciona igual con API key y con token de plan, y mantiene las herramientas bajo el control de TripLune.

**Residencia de datos en la UE (opcional)**
- Requiere hablar con ventas.
- Se crea un proyecto con región UE (inmutable) y se usa `eu.api.openai.com`.
- `gpt-6.2-sol` y `gpt-6-luna` están soportados.
- "Data residency endpoints are charged a 10% uplift" para modelos publicados desde el 2026-03-05.

Fuente: https://developers.openai.com/api/docs/guides/data-residency.md

## A.4 Modelos recomendados para agentes con herramientas y precios

Fuentes:
- https://developers.openai.com/api/docs/models.md
- https://developers.openai.com/api/docs/guides/model-selection.md
- https://developers.openai.com/api/docs/pricing.md
- Fichas: https://developers.openai.com/api/docs/models/gpt-6.2-sol.md, https://developers.openai.com/api/docs/models/gpt-6-luna.md, https://developers.openai.com/api/docs/models/gpt-6.3-astra.md

Precios Standard, en USD por 1M de tokens y con contexto de ≤272K [CONFIRMADO]:

| Uso en TripLune | Modelo | Entrada | Entrada en caché | Escritura de caché (30 min) | Salida | Notas |
|---|---|---:|---:|---:|---:|---|
| Planificador principal, agente | `gpt-6.2-sol` | 2.00 | 0.10 | 2.50 | 10.00 | "For most API workflows, start with GPT-6.2 Sol at medium reasoning effort." Rechaza `effort: none`. Contexto de 1,05M; salida de 128K. |
| Router, extracción, resúmenes | `gpt-6-luna` | 0.10 | 0.01 | 0.125 | 0.50 | "most efficient model for focused, high-volume tasks"; `effort` de `none` a `max` |
| Máxima calidad (puntual) | `gpt-6.3-astra` | 8.00 | 0.40 | 10.00 | 40.00 | Nuevo buque insignia; no estaba en la investigación de noviembre |
| Visión, computer use | `gpt-6.1-terra` | 1.00 | 0.05 | — | 5.00 | La guía lo sugiere para computer use |

Reglas de precio [CONFIRMADO]:
- Por encima de 272K tokens de entrada: entrada y caché ×2, salida ×1,5.
- Batch y Flex: 50 %. Fast mode: ×2.
- `web_search`: $10 por 1.000 llamadas, más los tokens.
- Prompt caching (https://developers.openai.com/api/docs/guides/prompt-caching.md):
  - Automático.
  - Desde GPT-5.6, las escrituras se cobran a 1,25× la entrada (TTL de 30 min) o a 2,5× (12 h), y se reportan en `usage.input_tokens_details.cache_write_tokens`.
  - Mínimo de 1.024 tokens.

**Impacto en el código (no modificado en esta tarea):**
- `backend/app/agents/llm.py::PRICES` no incluye `gpt-6.3-astra`.
- `cost_of()` cobra como entrada normal los tokens de escritura de caché, cuando valen 1,25×. El gasto queda algo infraestimado.
- Los modelos por defecto de `config.py` (`gpt-6-luna` y `gpt-6.2-sol`) siguen siendo los recomendados.

**Coste por plan de viaje** [ESTIMACIÓN]:
- Hipótesis: 6 llamadas a `gpt-6.2-sol`, ~48K tokens de entrada acumulados (la mitad, lecturas de caché) y ~6K de salida.
- Resultado: ≈ 0,11–0,13 USD por plan. 100 planes al mes ≈ 12 USD; 1.000 ≈ 120 USD.
- Con `gpt-6-luna` el coste es ~20 veces menor.

## A.5 BYOK: política, seguridad de las keys y límites de gasto

**Lo que está confirmado**
- "OpenAI does not support the sharing of API keys." y "Never deploy your key in client-side environments like browsers or mobile apps." (https://help.openai.com/en/articles/5112595-best-practices-for-api-key-safety)
- Services Agreement (https://openai.com/policies/services-agreement/):
  - §3.3(g): ni el cliente ni sus usuarios finales pueden "buy, sell, or transfer API keys from, to, or with a third party".
  - §3.1: no compartir credenciales.
  - §3.2: el titular responde de toda la actividad de su cuenta.
- EU Terms of Use (https://openai.com/policies/eu-terms-of-use/): "You may not share your account credentials or make your account available to anyone else".

**Lo que NO está confirmado**
- No existe una página oficial actual que permita o prohíba expresamente que un usuario introduzca **su propia** key en una app de terceros.
- Los hilos del foro de la comunidad son contradictorios y antiguos. No son fuente primaria.

**Recomendación** [INFERENCIA]
1. Ofrecer BYOK como **opción avanzada**, con un aviso claro: "tu key, tu cuenta, tu factura".
2. Recomendar al usuario que cree una key **dedicada a TripLune** en un proyecto propio, con **límite de gasto duro por key** y **fecha de caducidad**.
3. Preferir **key solo en el dispositivo** (Keychain, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, sin sincronizar con iCloud), llamando a OpenAI desde el iPhone con el mismo bucle que el modo plan. Así TripLune nunca recibe la key.
4. Si se mantiene en el backend, como hoy (`Credential` cifrada con Fernet y rotación en `TRIPLUNE_ENCRYPTION_KEYS`):
   - No registrarla nunca en logs, Sentry ni analítica.
   - Guardar solo una pista (`hint`, los últimos 4 caracteres).
   - Descifrarla solo en memoria durante el job.
   - Permitir borrarla con un toque.

**Límites de gasto disponibles en OpenAI** [CONFIRMADO, https://developers.openai.com/api/docs/guides/spend-limits.md]
- **Límites duros** por **organización**, **proyecto** o **API key**:
  - Para una key: *API keys → Set hard limit*, o la Admin API con `spend_limit: {"threshold_amount": 10000, "currency": "USD", "interval": "month"}` (en centavos: 10000 = 100 USD).
  - Al alcanzar el límite: HTTP 429 con `organization_spend_limit_exceeded`, `project_spend_limit_exceeded` o `api_key_spend_limit_exceeded`.
  - "Enforcement is not instantaneous". Las alertas no cortan el tráfico.
- El helpdesk recomienda keys con caducidad y rotación periódica.

**Para el modo gestionado** (TripLune paga):
- Un proyecto de OpenAI para producción y otro para staging, cada uno con límite duro de proyecto.
- Una key por entorno, con su propio límite duro.
- Mantener además el presupuesto por usuario de `ai_monthly_budget_usd_per_user` (ledger `AIUsage`) y `safety_identifier = HMAC(user_id)`.

## A.6 Arquitectura recomendada: preocupaciones separadas

```
               ┌──────────────────── iPhone (SwiftUI) ───────────────────┐
               │ Sign in with Apple ─┐        Keychain: TripLune JWT,     │
               │ (SIWC identidad si  │        [BYOK key / tokens plan      │
               │  OpenAI lo aprueba) │         solo-dispositivo]           │
               │   Device LLM loop (solo modos "plan" y "byok-device") ───┼──► api.openai.com/v1/responses
               └──────────┬──────────┴─────────────────┬───────────────────┘
                          │ JWT TripLune               │ JWT TripLune
                          ▼                            ▼
   ┌─────────── Backend FastAPI ─────────────────────────────────────────────┐
   │ 1 AuthN: /v1/auth/apple (+ /v1/auth/chatgpt)  → emite JWT propio        │
   │ 2 Identity: users + external_identities(issuer, aud, sub)               │
   │ 3 AI entitlement: ai_mode ∈ {none, managed, byok, chatgpt_plan}         │
   │      + credentials (cifradas) + policy (qué modos permite el entorno)   │
   │ 4 Billing/metering: AIUsage ledger, presupuesto por usuario, límites    │
   │      OpenAI (proyecto/key), y para "plan" lo controla OpenAI            │
   │ 5 Model catalog: tier lógico (fast/smart/vision) → modelo concreto por  │
   │      proveedor+credencial; precios en tabla de config, /v1/models       │
   │ 6 Tools: registro único de herramientas (JSON Schema strict),           │
   │      ejecutadas SIEMPRE en el backend con permisos del usuario          │
   │      (/v1/tools/* para el bucle en dispositivo)                         │
   │ LLMProvider (interfaz) ─► OpenAIResponses(api_key) | OpenAIPlan(token)  │
   │                        └► <otros proveedores: adaptador por vendor>     │
   └─────────────────────────────────────────────────────────────────────────┘
```

| Preocupación | Responsable | Regla de diseño |
|---|---|---|
| 1. Autenticación (quién llama a TripLune) | Sign in with Apple; SIWC (identidad) solo si OpenAI da el client ID | El login **nunca** concede uso de IA. Un usuario que entra con ChatGPT no obtiene uso del plan si el `scope` no incluye `chatgpt.tokens.use.direct`. |
| 2. Identidad | `users` + identidades externas | La clave es `(issuer, client_id, sub)`. El email es atributo, no clave. Enlazar por email solo si está verificado. |
| 3. Autorización para usar recursos de OpenAI | `ai_mode` + `Credential` + política del entorno | Credenciales separadas por tipo: `managed` (key del servidor), `byok`, `chatgpt_plan`. Cada una se revoca por separado. |
| 4. Facturación | Ledger `AIUsage` + límites de OpenAI | `managed`: paga TripLune, con presupuesto por usuario y límites duros. `byok`: paga el usuario en OpenAI. `chatgpt_plan`: paga el plan del usuario y la app muestra "Using ChatGPT plan" según las pautas de UI (https://developers.openai.com/siwc/ui-ux-guidelines.md). Si algún día se cobra la IA gestionada dentro de la app, revisar las reglas de compra in-app de App Review [NO INVESTIGADO aquí]. |
| 5. Disponibilidad de modelos | Catálogo por proveedor y credencial | Tiers lógicos (`fast`, `smart`, `vision`) mapeados a modelos concretos. Con un token de plan, el catálogo sale de `GET /v1/models` (filtrar `visibility == "list"` y enviar `slug`). Precios en una tabla de configuración, con las escrituras de caché incluidas. |
| 6. Herramientas del agente | Registro único en el backend | Las herramientas no dependen del proveedor: el modelo **propone** y el backend **ejecuta** con los permisos del usuario, límites de llamadas y auditoría. El bucle en dispositivo usa las mismas herramientas vía `/v1/tools/*` con el JWT de TripLune. |

**Varios proveedores detrás de una interfaz.** `llm.py` ya define el protocolo `LLMProvider.respond(...)`. Para ampliarlo [INFERENCIA]:
- Formato canónico interno de mensajes, llamadas y salidas de herramientas, con un adaptador por proveedor. El adaptador traduce esquemas, eventos de streaming y `usage`.
- Declarar **capacidades** por adaptador: `strict_tools`, `json_schema_output`, `streaming`, `namespaces_required`, `allows_temperature`, `allows_store`, `max_context`.
  - `OpenAIPlan` declara, por ejemplo: `stream=true` obligatorio, sin `safety_identifier`, `namespaces_required=true`.
  - El orquestador pide capacidades, no proveedores.
- Política de *fallback* por tier y presupuesto: si `smart` no está disponible para esa credencial, bajar a `fast` y avisar.
- Otros proveedores (Anthropic, Google, endpoints compatibles con OpenAI): **no investigados en este documento**. Verificar su documentación antes de implementar.

## A.7 Qué está confirmado y qué no (Parte A)

| Afirmación | Estado |
|---|---|
| La suscripción de ChatGPT no incluye la API | CONFIRMADO |
| SIWC identidad: trial limitado para socios comerciales, con lista de espera | CONFIRMADO |
| Uso del plan: abierto a open-source y local; las apps de pago o remotas van por formulario | CONFIRMADO |
| Guía oficial de iOS para la identidad (ASWebAuthenticationSession y Universal Links) | CONFIRMADO |
| Uso del plan desde una app iOS (listener loopback en el iPhone) | NO CONFIRMADO (no documentado) |
| Planes de usuario elegibles (Plus/Pro frente a Go/Plus/Pro/Business) | NO CONFIRMADO (las fuentes discrepan) |
| BYOK en apps de terceros permitido o prohibido | NO CONFIRMADO (sin texto explícito; hay cláusulas restrictivas cercanas) |
| Precios y modelos de la tabla A.4 | CONFIRMADO (2026-12-21) |
| Límites duros de gasto por organización, proyecto y key | CONFIRMADO (con retraso de aplicación documentado) |
| Coste por plan de viaje | ESTIMACIÓN |

---

# Parte B — Hosting para que la app funcione sin el Mac del propietario

## B.1 Lo que necesita el backend (según el código)

| Componente | Detalle en el repo | Consecuencia para el hosting |
|---|---|---|
| API FastAPI | `uv run uvicorn …`; SSE de jobs que **sondea Postgres cada 0,35 s** mientras hay un stream abierto (`app/jobs/events.py`) | Servicio web siempre encendido; conexiones largas (SSE) a través del proxy |
| Worker de jobs | arq (`JOB_RUNNER=arq`), cron diario a las 07:30 (`check_price_watches`); arq sondea Redis con `poll_delay=0.5` s por defecto (`arq/worker.py`) | Worker siempre encendido; Redis persistente; ≈172.800 sondeos al día por worker (~5,2 M comandos al mes) |
| Worker de navegador | Extra `browser = ["playwright>=1.49"]`; Chromium necesita ~1–2 GB de RAM | Instancia de 2 GB o un servicio de navegador alojado; mejor que consuma una **cola** y no reciba HTTP |
| Postgres | SQLAlchemy async + asyncpg (`create_async_engine(..., pool_pre_ping=True)`) | Cuidado con el pooler (PgBouncer) y con `sslmode` (B.2) |
| Ficheros | `storage_dir="./var/storage"` en disco local | En un PaaS el disco es efímero: **migrar a almacenamiento S3-compatible (R2)** |
| Push | APNs con token (`apns_key_id`, `apns_team_id`, `apns_private_key`, `apns_use_sandbox`) | No hace falta un tercero (B.6) |
| Email entrante | Webhook con `inbound_webhook_secret` | URL HTTPS pública y estable |

## B.2 Neon (PostgreSQL)

Fuentes:
- https://neon.com/pricing
- https://neon.com/docs/introduction/plans
- https://neon.com/docs/introduction/scale-to-zero
- https://neon.com/docs/introduction/regions
- https://neon.com/docs/manage/computes
- https://neon.com/docs/connect/connection-pooling

[CONFIRMADO]

| | Free | Launch | Scale |
|---|---|---|---|
| Precio | 0 $ | Pago por uso, sin mínimo | Pago por uso, sin mínimo |
| Cómputo | 100 CU-h/proyecto/mes incluidas; hasta 2 CU | 0,106 $/CU-h; hasta 16 CU | 0,222 $/CU-h |
| Almacenamiento | 1 GB/proyecto, 20 GB en total | 0,35 $/GB-mes | 0,35 $/GB-mes |
| Scale-to-zero | Siempre activo, 5 min, no desactivable | 5 min, desactivable | Configurable de 1 min a 1 semana, o siempre encendido |
| Ramas | 10/proyecto | 10/proyecto (extra a 1,50 $/rama-mes) | 25/proyecto |
| Restauración instantánea (PITR) | 6 h (1 GB) | Hasta 7 días, a 0,20 $/GB-mes | Hasta 30 días |
| Snapshots | 1 manual | 100 manuales a 0,09 $/GB-mes; programados disponibles | Igual que Launch |
| Egress público | 5 GB/proyecto (si se supera, se suspende y devuelve 402) | 500 GB incluidos, luego 0,09 $/GB | Igual que Launch |

- **Tamaños de cómputo:** 1 CU ≈ 4 GB de RAM. El mínimo es 0,25 CU (1 GB, `max_connections` = 112).
- **Scale-to-zero:** reactiva "within a few hundred milliseconds". La documentación **no define "inactividad"** ni si una conexión abierta pero ociosa mantiene el cómputo despierto [NO CONFIRMADO]. Con `pool_pre_ping` y conexiones persistentes de SQLAlchemy, el cómputo podría no dormirse nunca. Medir en staging.
- **Regiones UE:** `aws-eu-central-1` (Frankfurt) y `aws-eu-west-2` (Londres). Azure está obsoleto para proyectos nuevos.
- **Pooler (`-pooler`):** PgBouncer en modo transacción, hasta 10.000 conexiones de cliente.
  - No admite `SET` de sesión, `LISTEN/NOTIFY` ni advisory locks de sesión.
  - "Use a direct connection for schema migrations" (Alembic).
- **asyncpg con PgBouncer:** la documentación de SQLAlchemy (`sqlalchemy/dialects/postgresql/asyncpg.py`, sección "Prepared Statement Name with PGBouncer") recomienda `connect_args={"prepared_statement_name_func": lambda: f"__asyncpg_{uuid4()}__"}` con `poolclass=NullPool`. **Alternativa más simple** a bajo tráfico [INFERENCIA]: usar la conexión **directa**, porque la API y el worker abren pocas conexiones y 112 bastan con 0,25 CU.
- **`sslmode` y asyncpg:** Neon da URLs con `sslmode=require&channel_binding=require`. El dialecto asyncpg de SQLAlchemy pasa los parámetros de la query a `asyncpg.connect()`, que no acepta `sslmode` (comprobado en el código instalado). Usar `postgresql+asyncpg://USER:PASS@ep-….eu-central-1.aws.neon.tech/DB?ssl=require` y eliminar `channel_binding` [INFERENCIA a partir del código; probar].
- **Staging y ramas:** una rama copia los datos del padre. No crear staging como rama de producción (copiaría datos personales). Mejor un **proyecto aparte** `triplune-staging` con datos de prueba, y ramas efímeras por PR desde staging.

**Coste estimado para TripLune** [ESTIMACIÓN]:
- Producción (Launch, 0,25–1 CU, ~1–2 GB, PITR de 7 días): **5–22 USD/mes**. El extremo bajo supone que scale-to-zero funciona; el alto, 0,25 CU siempre encendido (182,5 CU-h × 0,106 = 19,35 $), más almacenamiento e historial.
- Staging en Free: 0 $ (100 CU-h ≈ 400 h a 0,25 CU).

## B.3 Cloudflare

| Pieza | Encaje en TripLune | Datos [CONFIRMADO] | Fuente |
|---|---|---|---|
| DNS, proxy, HTTPS, DDoS y WAF (plan Free) | Sí: dominio propio, TLS, protección básica | Free incluye DNS, Universal SSL, "Unmetered DDoS Protection", WAF con "Free Managed Ruleset" y bots solo "Simple bots". Pro cuesta 20 $/mes (anual) o 25 $ (mensual). | https://www.cloudflare.com/plans/network-cdn.md |
| Rate limiting | Sí, básico | Free: **1 regla**, contando por IP, periodo de 10 s y mitigación de 10 s. Pro: 2 reglas, mitigación de hasta 1 h. El rate limit fino sigue en la app (`security/ratelimit.py`). | https://developers.cloudflare.com/waf/rate-limiting-rules/ |
| R2 (objetos) | **Sí**: documentos subidos, imágenes compartidas, capturas | Standard a 0,0185 $/GB-mes (las suscripciones anteriores al 2027-01-01 mantienen 0,015 $ hasta el 2027-03-15); clase A a 4,50 $/M; clase B a 0,36 $/M; **egress gratis**. Gratis al mes: 10 GB-mes, 1 M de operaciones A y 10 M de B. | https://developers.cloudflare.com/r2/pricing/ |
| R2: jurisdicción UE | Recomendable si hay documentos de viaje con datos personales | `--jurisdiction eu` al crear el bucket; **no se puede cambiar después**. Endpoint `https://<ACCOUNT_ID>.eu.r2.cloudflarestorage.com`. Las *location hints* (`weur`) son best effort y no garantizan residencia. | https://developers.cloudflare.com/r2/reference/data-location/ |
| R2: tokens | — | Token "Object Read & Write" limitable a buckets concretos; da Access Key ID y Secret. "You will not be able to access your Secret Access Key again after this step." | https://developers.cloudflare.com/r2/api/tokens/ |
| Tunnel | **Solo desarrollo y demos**: exponer el Mac a un iPhone real sin abrir puertos | "Available on all plans"; `cloudflared` abre conexiones salientes y se mapea un hostname a `http://localhost:8000`. No resuelve "sin depender del Mac": si el Mac se apaga, se cae. | https://developers.cloudflare.com/tunnel/ |
| Workers (Python) | **No** para este backend tal cual | Python Workers admite FastAPI como paquete, pero solo paquetes puros o PyEmscripten ("WebAssembly support for Python packages is still in early stages"). asyncpg, Playwright y arq no figuran [NO CONFIRMADO, probablemente inviables]. Exigiría reescribir el backend. Límites: 10 ms de CPU por petición (Free), hasta 5 min (Paid); 128 MB por isolate; cron limitado a 15 min. | https://developers.cloudflare.com/workers/languages/python/, https://developers.cloudflare.com/workers/languages/python/packages/, https://developers.cloudflare.com/workers/platform/limits/ |
| Containers | Posible para el **worker de navegador bajo demanda**; no recomendado para la API | Requiere Workers Paid (5 $/mes) con 25 GiB-h de memoria, 375 vCPU-min y 200 GB-h de disco incluidos. Después: 0,0000025 $/GiB-s, 0,000020 $/vCPU-s (solo uso activo). Instancias de `lite` (256 MiB) a `standard-4` (12 GiB). Facturación por 10 ms mientras corre; no se cobra dormido. Se arranca **a través de un Worker y un Durable Object** (código JS/TS). Ubicación elegida por Cloudflare ("Region:Earth"). **Disco efímero**. Arranque en frío de 1–3 s. | https://developers.cloudflare.com/containers/pricing/, https://developers.cloudflare.com/containers/, https://developers.cloudflare.com/containers/platform-details/architecture/, https://developers.cloudflare.com/containers/platform-details/limits/ |
| Browser Run (antes Browser Rendering) | **Alternativa** al worker de Chromium propio | Workers Paid: 10 h de navegador al mes incluidas, luego 0,09 $/h; 10 navegadores concurrentes incluidos. Free: 10 min/día, 3 concurrentes. API REST (`/content`, `/markdown`, `/screenshot`, `/json`, `/scrape`…) con token "Browser Run - Edit". También CDP (`wss://api.cloudflare.com/client/v4/accounts/<ID>/browser-run/devtools/browser`), documentado "from any Node.js environment". Python con `connect_over_cdp` [NO CONFIRMADO]. Timeout de hasta 20 min con `keep_alive`. | https://developers.cloudflare.com/browser-rendering/pricing/, https://developers.cloudflare.com/browser-rendering/rest-api/, https://developers.cloudflare.com/browser-run/cdp/playwright/, https://developers.cloudflare.com/browser-run/limits/ |

Notas [ESTIMACIÓN e INFERENCIA]:
- **Containers** con `standard-1` (4 GiB) durante 20 h al mes: ~0,50 $ de memoria por encima de lo incluido; CPU y disco dentro de lo incluido. Total ≈ **5,5 USD/mes** con Workers Paid.
- **Browser Run** 20 h al mes: 10 h × 0,09 $ = 0,90 $. Total ≈ **5,9 USD/mes**.
- Riesgo común: el tráfico sale de IPs de Cloudflare, y algunos sitios de viajes pueden bloquearlo o identificarlo como bot [NO CONFIRMADO]. Hay que probarlo con los dominios de la lista blanca antes de sustituir el worker propio.

## B.4 Cómputo: Render, Railway, Fly.io y una alternativa autogestionada

Necesidad: API web siempre encendida (512 MB–1 GB), worker arq (512 MB), worker de navegador (2 GB), cron (ya resuelto con `arq.cron` dentro del worker), red privada y región en Europa.

### Render — https://render.com/pricing [CONFIRMADO salvo indicación]

- **Workspace:** Hobby a 0 $ (1 asiento), Pro a 25 $/mes, Scale a 499 $. El cómputo se paga aparte.
- **Instancias (web y workers):**

  | Plan | CPU | RAM | Precio |
  |---|---|---|---|
  | `0.5c-512mb` | <1 | 512 MB | 7 $/mes |
  | `1c-2g` | 1 | 2 GB | 25 $/mes |
  | `2c-4g` | 2 | 4 GB | 85 $/mes |

- **Free web service:** se duerme tras **15 min** sin tráfico y tarda "about one minute" en despertar; 750 h al mes. Los workers y los cron **no** tienen instancia gratuita (https://render.com/docs/free).
- **Cron:** desde 0,00016 $/min.
- **Key Value** (Valkey 8, compatible con Redis):
  - Free: 25 MB, sin persistencia ("data is lost on restart").
  - 256 MB por 10 $/mes, con persistencia AOF+RDB por defecto en los planes de pago.
  - Para colas se recomienda `noeviction` (https://render.com/docs/key-value).
- **Postgres gratis:** caduca a los 30 días.
- **Ancho de banda:** Hobby incluye 5 GB; después, 0,15 $/GB.
- **Regiones:** Oregon, Ohio, Virginia, **Frankfurt** y Singapur (https://render.com/docs/regions).
- **Red privada:**
  - Es regional y está en todos los planes.
  - Los *background workers* y los cron "can send private network requests, but they can't receive them" (https://render.com/docs/private-network).
  - Por eso el worker de navegador debe consumir una cola arq, por ejemplo `queue_name="browser"`.

**Estimación (Frankfurt)** [ESTIMACIÓN]:
- Web 7 $ + worker 7 $ + navegador `1c-2g` 25 $ + Key Value 10 $ = **49 USD/mes**.
- Con 2 GB para la API: 67 USD/mes.
- Si el navegador se delega en Cloudflare: 24 $ + ~6 $ ≈ 30 USD/mes.

### Railway — https://railway.com/pricing, https://docs.railway.com/reference/pricing/plans [CONFIRMADO salvo indicación]

- **Planes:**
  - Free: 0 $ con 5 $ de uso al mes; se duerme tras 5–10 min; máx. 1 vCPU y 0,5 GB por servicio.
  - **Hobby: 5 $/mes con 5 $ de uso incluido**, siempre encendido; hasta 48 vCPU y 48 GB por servicio.
  - Pro: 20 $/mes con 20 $ incluidos.
- **Tarifas:** ~10 $ por GB de RAM al mes y ~20 $ por vCPU al mes (por segundo de uso real), volumen a 0,15 $/GB-mes y egress a 0,05 $/GB. Las builds son gratis.
- **Región UE:** Amsterdam, `europe-west4-drams3a` (https://docs.railway.com/reference/deployment-regions).
- **Red privada:** `SERVICE.railway.internal` (https://docs.railway.com/reference/private-networking).
- **Cron por servicio:** mínimo 5 min entre ejecuciones, en UTC; se salta una ejecución si la anterior sigue (https://docs.railway.com/reference/cron-jobs).
- **Límites de gasto:**
  - Duro desde 10 $; al alcanzarlo, "all your workloads will be taken offline".
  - Alertas al 75 %, 90 % y 100 % (https://docs.railway.com/reference/usage-limits).
- **Redis:** plantilla de un nodo con la imagen `redis`. Los backups son opcionales y no vienen activados por defecto según la guía (https://docs.railway.com/guides/redis).

**Estimación (Amsterdam)** [ESTIMACIÓN]:
- Hipótesis de uso medio: API 0,35 GB y 0,05 vCPU; worker 0,25 GB y 0,03 vCPU; navegador 0,15 GB en reposo más 20 h al mes a 1,5 GB; Redis 0,03 GB.
- Resultado: ≈ 11 $ de uso, que es la factura con Hobby (5 $ de cuota que se descuentan del uso). Rango realista: **10–25 USD/mes**.
- Latencia entre Amsterdam y Neon Frankfurt: ~8–10 ms por consulta [NO CONFIRMADO, medir].

### Fly.io — https://docs.fly.io/about/pricing, https://docs.fly.io/reference/regions/ [CONFIRMADO salvo indicación]

- **Precios en Ashburn**, por 30 días siempre encendido:

  | Máquina | Precio |
  |---|---|
  | `shared-cpu-1x` 256 MB | 2,19 $ |
  | `shared-cpu-1x` 512 MB | 3,69 $ |
  | `shared-cpu-1x` 1 GB | 6,70 $ |
  | `shared-cpu-2x` 2 GB | 13,39 $ |
  | `performance-1x` 2 GB | 33 $ |

  Ejemplo oficial: 1 GB en Frankfurt (`fra`) cuesta 7,73 $ (factor ≈ 1,15).
- **Otros costes:**
  - Volúmenes a 0,15 $/GB-mes; egress en Norteamérica y Europa a 0,02 $/GB.
  - IPv4 dedicada a 2 $/mes (la compartida es gratis).
  - Plan Free para la organización personal: 1 $ de crédito sin tarjeta, o 5 $ de uso al mes con tarjeta (hasta 3 máquinas).
  - Postgres gestionado desde 4 $ (Developer).
  - Upstash Redis se factura a precio de Upstash.
- **Regiones UE:** `ams`, `arn`, `cdg`, `fra`, `lhr`.

**Estimación (fra)** [ESTIMACIÓN, aplicando el factor 1,15 por igual a todas las máquinas]:
- Web 512 MB ≈ 4,3 $ + worker 512 MB ≈ 4,3 $ + navegador `shared-cpu-2x` 2 GB ≈ 15,5 $ + Upstash 250 MB fijo 10 $ ≈ **34 USD/mes**.
- Menos si el navegador se para y arranca bajo demanda.
- Exige más trabajo de operación (`fly.toml`, máquinas, despliegues) [INFERENCIA].

### Alternativa autogestionada: Hetzner Cloud — https://www.hetzner.com/cloud/regular-performance/

- CPX12 (1 vCPU, 2 GB): 11,99 €/mes en Alemania. CPX22 (2 vCPU, 4 GB): 19,99 €/mes en NBG1. 20 TB de tráfico. Precios sin IVA [CONFIRMADO].
- Todo en un VM con Docker Compose (API, worker, navegador y Redis), Cloudflare delante y Neon fuera: **≈ 20–25 €/mes**.
- A cambio, el propietario administra el SO, los parches, la monitorización y los backups del VM. No es "sin intervención" [INFERENCIA].

## B.5 Redis gestionado y la frecuencia de sondeo de arq

**Cálculo** [ESTIMACIÓN]:
- arq ejecuta al menos un `ZRANGEBYSCORE` por iteración de sondeo, con `poll_delay=0.5` s por defecto (comprobado en `backend/.venv/.../arq/worker.py`).
- 2 iteraciones/s × 86.400 s ≈ **172.800 comandos al día por worker ≈ 5,2 M al mes**.
- Con dos workers (general y navegador): ~10,4 M al mes.

| Opción | Free | Pago | Encaje con arq | Fuente |
|---|---|---|---|---|
| Upstash Redis | 500 K comandos al mes, 250 MB, 1 BD | Pago por uso a 0,20 $/100 K comandos. Plan fijo 250 MB a 10 $/mes, sin cobro por comando (10 K comandos/s). | El Free se agota en ~3 días con un worker. Por uso: ~10 $/mes por worker. **Plan fijo de 10 $**. Regiones UE (AWS): `eu-central-1` (Frankfurt), `eu-west-1` (Irlanda) y `eu-west-2` (Londres). | https://upstash.com/pricing/redis, https://upstash.com/docs/redis/features/globaldatabase |
| Render Key Value | 25 MB, sin persistencia (solo vale para staging) | 256 MB a 10 $/mes, persistente, red privada | Bueno si el cómputo está en Render (Frankfurt) | https://render.com/pricing, https://render.com/docs/key-value |
| Railway Redis | — (uso) | Pago por uso real de RAM, ~0,5–2 $/mes | Barato, pero el nodo lo gestionas tú y los backups no vienen activados | https://docs.railway.com/guides/redis |

Mitigación opcional en el código (no aplicada): subir `poll_delay` a 2–5 s en `WorkerSettings` reduce los comandos de 4 a 10 veces, a cambio de algo de latencia al arrancar los jobs. Postgres sigue siendo la fuente de verdad del estado de los jobs (`app/jobs/runner.py`), así que perder la cola no pierde el historial.

## B.6 APNs desde el backend (token .p8, sin terceros)

Fuentes: Apple, leídas vía JSON:
- https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns
- https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns
- https://developer.apple.com/documentation/usernotifications/handling-notification-responses-from-apns
- https://developer.apple.com/documentation/bundleresources/entitlements/aps-environment

[CONFIRMADO]

- **Clave:** en la cuenta de desarrollador se pide una clave APNs. Apple entrega un **Key ID de 10 caracteres** y un fichero **`.p8`**.
  - Las *team-scoped keys* nuevas se restringen a **Sandbox o Production**: "Each environment can have a maximum of two keys." Las antiguas válidas para ambos entornos se siguen admitiendo.
  - También existen *topic-specific keys*.
- **JWT:** cabecera `alg: ES256` + `kid`; claims `iss` (Team ID) + `iat`.
  - Refrescar "no more than once every 20 minutes and no less than once every 60 minutes".
  - Con un `iat` de más de 1 h, APNs responde `403 ExpiredProviderToken`. Si se refresca demasiado, `429 TooManyProviderTokenUpdates`.
- **Conexión:** HTTP/2 con TLS 1.2 o superior a `https://api.sandbox.push.apple.com:443` (desarrollo) o `https://api.push.apple.com:443` (producción). `POST /3/device/<token>` con `authorization: bearer <jwt>`, `apns-topic` (bundle ID) y `apns-push-type`.
  - Payload de 4 KB como máximo.
- **Errores que invalidan el token del dispositivo:** `410 Unregistered`/`ExpiredToken` y `400 BadDeviceToken`/`DeviceTokenNotForTopic`. No reintentar; borrar el token. Los 5xx se pueden reintentar con backoff.
- **Entorno:** "Xcode sets the value of the entitlement based on your app's current provisioning profile". Desarrollo → `development` (sandbox); perfiles de producción → `production`. Por tanto, TestFlight y App Store usan producción [INFERENCIA estándar a partir del texto: TestFlight se firma con perfil de distribución].
  - `TRIPLUNE_APNS_USE_SANDBOX=false` en el backend que sirve a TestFlight.
- El backend ya tiene la configuración (`apns_*`). La librería HTTP/2 (`httpx[http2]`) ya está en las dependencias. No hace falta Firebase ni ningún otro tercero.

## B.7 Sentry y PostHog (planes gratuitos, UE, privacidad)

### Sentry [CONFIRMADO]

- **Planes:** Developer a 0 $ (1 usuario, 5.000 errores, 5 M spans, 50 replays, 1 GB de adjuntos, 1 cron monitor, 30 días). Team a 26 $/mes (anual) o 29 $ (mensual), con 50.000 errores y usuarios ilimitados (https://sentry.io/pricing/).
- **Región UE (Frankfurt):**
  - Disponible para todas las organizaciones, incluida la Developer gratuita (https://sentry.io/changelog/data-storage-location-in-germany-is-generally-available (2024-04-16)).
  - "once selected, your data storage location can't be changed."
  - Quedan en EE. UU. igualmente: cuentas, metadatos, DSN, logs de auditoría, check-ins de cron… (https://docs.sentry.io/organization/data-storage-location/).
- **iOS (sentry-cocoa)**, valores por defecto:
  - `sendDefaultPii=false`, `attachScreenshot=false`, `attachViewHierarchy=false`.
  - `sessionReplay.sessionSampleRate=0` y `onErrorSampleRate=0`, es decir, **replay apagado**, con máscara total si se activa.
  - `enableNetworkBreadcrumbs=true` y `enableCaptureFailedRequests=true`: envía cabeceras filtradas por denylist y URLs sin query (https://docs.sentry.io/platforms/apple/guides/ios/configuration/options/, https://docs.sentry.io/platforms/apple/data-management/data-collected/).
  - Recomendado: dejar los valores por defecto y poner `enableCaptureFailedRequests=false` si las URLs de la API llevan IDs sensibles.
- **Python:**
  - SDK 2.x: `send_default_pii` desactivado por defecto; poner `include_local_variables=False` y `max_request_body_size="never"`.
  - **SDK 3.x:** `data_collection` **activa por defecto** `user_info`, cuerpos HTTP, variables locales, parámetros SQL y `gen_ai` inputs/outputs. Para TripLune (pasaportes, reservas, prompts):
    ```python
    data_collection={
        "user_info": False,
        "http_bodies": [],
        "stack_frame_variables": False,
        "database_query_data": False,
        "gen_ai": {"inputs": False, "outputs": False},
        "cookies": {"mode": "off"},
        "http_headers": {"request": {"mode": "off"}},
        "url_query_params": {"mode": "off"},
    }
    ```
  - Fuentes: https://docs.sentry.io/platforms/python/configuration/options/, https://docs.sentry.io/platforms/python/data-management/data-collected/
- **Servidor:** mantener activo el "Data Scrubbing" y activar que no se almacenen las IP en *Organization Settings > Security & Privacy*. Aun así, la geolocalización se extrae de la IP (https://docs.sentry.io/security-legal-pii/scrubbing/server-side-scrubbing/).

### PostHog [CONFIRMADO]

- **Free sin tarjeta, al mes:** 1 M de eventos, 5.000 replays web, **2.500 replays móviles**, 1 M de peticiones de feature flags y 100 K excepciones. 1 proyecto, retención de 1 año.
  - Pago por uso sin cuota base.
  - **Límites de facturación por producto**: al alcanzarlos se deja de ingerir (https://posthog.com/pricing).
- **EU Cloud** en Frankfurt. En EU Cloud, "IP data capture is automatically disabled by default for all new projects". DPA disponible (https://posthog.com/docs/privacy/gdpr-compliance).
- **iOS** (`posthog-ios` 4.x por SPM; iOS 15+; Xcode 26), valores por defecto:
  - `sessionReplay=false`, `captureElementInteractions=false` (autocapture), `personProfiles=identifiedOnly`.
  - `captureScreenViews=true` y `captureApplicationLifecycleEvents=true`.
  - `host` UE: `https://eu.i.posthog.com`. Sin IDFA (https://posthog.com/docs/libraries/ios).
  - Recomendado: no llamar a `identify` con email (usar un ID opaco o ninguno), dejar el replay apagado y ofrecer un interruptor que llame a `optOut()`.
- **Python:** `host="https://eu.i.posthog.com"`; `disable_geoip=True` por defecto; eventos sin persona con `process_person_profile: False`; `AsyncPosthog` en asyncio (https://posthog.com/docs/libraries/python).

## B.8 Tabla comparativa

Costes en USD al mes, para TripLune con poco tráfico (decenas o cientos de usuarios). Todos son [ESTIMACIÓN] salvo los precios de lista.

| Servicio | Para qué | Free tier | Coste mensual esperado (bajo tráfico) | Límites relevantes | Fuente |
|---|---|---|---|---|---|
| Neon Free | Postgres de staging | 100 CU-h/proyecto, 1 GB, hasta 2 CU | 0 | Scale-to-zero obligatorio (5 min); 5 GB de egress; PITR de 6 h | https://neon.com/pricing |
| Neon Launch | Postgres de producción | — | 5–22 | 0,106 $/CU-h; 0,35 $/GB-mes; PITR de 7 días; UE: Frankfurt y Londres | https://neon.com/docs/introduction/plans |
| Cloudflare Free | DNS, HTTPS, proxy, DDoS, WAF y 1 regla de rate limit | Todo el plan | 0 | 1 regla de rate limit (IP, 10 s); bots básicos | https://www.cloudflare.com/plans/network-cdn.md |
| Cloudflare R2 | Documentos, imágenes, compartidos | 10 GB-mes, 1 M A, 10 M B | 0–1 | 0,0185 $/GB-mes tras el free tier; jurisdicción UE inmutable | https://developers.cloudflare.com/r2/pricing/ |
| Cloudflare Tunnel | Exponer el Mac en desarrollo | Todos los planes | 0 | Depende del Mac: no es hosting | https://developers.cloudflare.com/tunnel/ |
| Cloudflare Browser Run | Navegador alojado (alternativa) | 10 min/día | ~6 (5 de Workers Paid + horas) | 10 h incluidas, 0,09 $/h; timeout de 20 min; Python sin documentar | https://developers.cloudflare.com/browser-rendering/pricing/ |
| Cloudflare Containers | Worker de navegador bajo demanda (alternativa) | — | ~5,5 | Exige Worker + Durable Object en JS/TS; ubicación no elegible; disco efímero | https://developers.cloudflare.com/containers/pricing/ |
| Render (Frankfurt) | API + worker + navegador + Key Value | Web gratis (se duerme a los 15 min) y KV de 25 MB sin persistencia | 49–67 (30 si el navegador va a Cloudflare) | Los workers no reciben tráfico privado; 5 GB de ancho de banda en Hobby | https://render.com/pricing |
| Railway (Amsterdam) | Igual | 5 $/mes de uso (se duerme) | 10–25 | Límite duro desde 10 $ (apaga todo); Redis autogestionado | https://railway.com/pricing |
| Fly.io (fra) | Igual | 5 $/mes con tarjeta (organización personal) | ~25–35 | Más operación; Redis vía Upstash | https://docs.fly.io/about/pricing |
| Hetzner Cloud | VM autogestionado | — | ~20–25 € | Tú administras el SO, los backups y la seguridad | https://www.hetzner.com/cloud/regular-performance/ |
| Upstash Redis | Cola arq y caché | 500 K comandos al mes | 10 (fijo 250 MB) | arq ≈ 5,2 M comandos al mes por worker | https://upstash.com/pricing/redis |
| Render Key Value | Cola arq (si se usa Render) | 25 MB, sin persistencia | 10 | 256 MB, 250 conexiones | https://render.com/docs/key-value |
| APNs | Notificaciones push | Incluido en el Apple Developer Program | 0 | JWT ES256 refrescado cada 20–60 min; payload de 4 KB | https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns |
| Sentry Developer (UE) | Errores de iOS y backend | 5.000 errores, 1 usuario | 0 (Team: 26–29) | Región inmutable; 30 días de retención | https://sentry.io/pricing/ |
| PostHog (EU Cloud) | Analítica de producto, flags | 1 M de eventos y 2.500 replays móviles | 0 | Límites de facturación por producto; 1 proyecto en Free | https://posthog.com/pricing |
| OpenAI API (modo gestionado) | IA pagada por TripLune | — | ~12 por 100 planes al mes con `gpt-6.2-sol` | Límites duros de proyecto y key; 429 al superarlos | https://developers.openai.com/api/docs/pricing.md |

## B.9 Stack recomendado

Criterios:
- Región UE coherente.
- Base de datos y cómputo en la **misma ciudad**: Neon `aws-eu-central-1` y Render Frankfurt (no está confirmado que sea el mismo centro de datos; medir).
- Precios fijos y predecibles, Redis gestionado y persistente, red privada.
- Despliegue desde GitHub, sin administrar servidores.

| Entorno | Componentes | Coste al mes [ESTIMACIÓN] |
|---|---|---|
| **Local** | Postgres y Redis locales (como hoy); `JOB_RUNNER=inline` o arq. Para probar en un iPhone físico fuera de la red local: **Cloudflare Tunnel** con hostname `dev.<dominio>`. OpenAI con key de staging y límite duro bajo (p. ej. 5 $). | 0 $ (+ consumo de OpenAI) |
| **Staging** | Render Frankfurt: **Free web service** con `JOB_RUNNER=inline` (se duerme a los 15 min, aceptable en staging) + **Key Value Free** (sin persistencia). Neon **Free** (proyecto `triplune-staging`, datos ficticios). R2 con bucket `triplune-staging` (UE). Sentry y PostHog con `environment=staging` en los mismos proyectos. APNs **sandbox**. Navegador desactivado, o vía Browser Run (Free, 10 min/día). | 0–7 $ (7 $ si se pasa la web a `0.5c-512mb` para evitar el arranque en frío) |
| **Producción** | Render Frankfurt: web `0.5c-512mb` (subir a `1c-2g` si la memoria lo pide) + worker arq `0.5c-512mb` + worker de navegador `1c-2g` (cola `browser`, sin HTTP) + Key Value 256 MB (`noeviction`, persistencia AOF+RDB). Neon **Launch** Frankfurt (0,25–1 CU, PITR de 7 días, conexión directa con `ssl=require`). Cloudflare Free (DNS, proxy, WAF y 1 regla de rate limit en `/v1/auth/*`) + R2 en jurisdicción UE. Sentry Developer (UE) + PostHog EU (Free, sin replay, sin IP). APNs **production**. OpenAI: proyecto `prod` con límite duro y key con límite y caducidad. | **≈ 55–95 $** (49–67 de Render + 5–22 de Neon + 0–1 de R2 + 0 de observabilidad), **sin contar OpenAI** |

- **Variante barata** (mismo diseño): Railway Hobby en Amsterdam con Redis de plantilla y Neon Launch. **≈ 15–45 $/mes**.
  - Vale la pena si el propietario prioriza el coste sobre la predictibilidad.
  - Configurar un límite duro de gasto (mínimo 10 $). Ojo: al alcanzarlo apaga todos los servicios.
- **Si el spike de Browser Run o Containers sale bien:** eliminar el worker de navegador de 25 $ y usar Cloudflare (~6 $). Producción bajaría a **≈ 35–75 $/mes** en Render.

**Cambios técnicos que implica** (para otras tareas; aquí no se ha tocado código):
1. Almacenamiento S3-compatible (R2) en lugar de `./var/storage`.
2. URL de base de datos con `ssl=require` y conexión directa (o el nombre aleatorio de prepared statements si se usa `-pooler`). Alembic siempre por la conexión directa.
3. Separar la cola arq `browser` y arrancar un segundo `WorkerSettings` con `browser_research_enabled=true` solo en ese worker.
4. Considerar subir `poll_delay` a 2 s.
5. Sentry: `data_collection` restrictivo (SDK 3.x). PostHog con host UE.
6. Health check `/health` para Render y despliegue desde un `render.yaml` (Blueprint) [NO INVESTIGADO en detalle].
7. `TRIPLUNE_API_BASE_URL` de TestFlight apuntando a `https://api.<dominio>`.

## B.10 Pasos que debe hacer el propietario (cuentas y credenciales)

Ninguno de estos pasos se ha hecho. Todos requieren al propietario: alta, tarjeta, aceptar términos y guardar secretos. Están agrupados para poder hacerlos de una vez.

**0. Dominio** (opcional pero recomendado: Universal Links, APNs y webhooks estables). Registrar un dominio en cualquier registrador; la compra es del propietario. Sin dominio se puede usar el subdominio gratuito de la plataforma (p. ej. `*.onrender.com`).

**1. Cloudflare** (cuenta Free)
1. Añadir el dominio y cambiar los nameservers en el registrador.
2. SSL/TLS en modo **Full (strict)**.
3. Crear la regla de rate limiting (1 en Free) para `/v1/auth/*`.
4. R2:
   - Activarlo (puede pedir un método de pago aunque se quede en el free tier) [NO CONFIRMADO].
   - Crear los buckets `triplune-prod` y `triplune-staging` con **Specify jurisdiction → EU**. No se puede cambiar después.
   - Crear un **API token de R2** "Object Read & Write" limitado a cada bucket.
   - Copiar el Access Key ID y el Secret (este último solo se muestra una vez).
   - Endpoint: `https://<ACCOUNT_ID>.eu.r2.cloudflarestorage.com`.
5. (Desarrollo) Instalar `cloudflared`, ejecutar `cloudflared tunnel login`, crear el túnel y enrutar `dev.<dominio>` a `http://localhost:8000` (https://developers.cloudflare.com/tunnel/).
6. (Opcional) Workers Paid (5 $/mes) si se adopta Browser Run o Containers, y un token "Browser Run - Edit".

**2. Neon**
1. Crear la cuenta y la organización.
2. Proyecto `triplune-prod` en **AWS Europe (Frankfurt)**. Pasar a **Launch** (tarjeta).
3. Ventana de historial de 7 días. Decidir si se desactiva scale-to-zero tras medir en staging.
4. Proyecto `triplune-staging` (Free) en la misma región.
5. Copiar las cadenas **directas**, sin `-pooler`.

**3. Render** (o Railway si se elige la variante barata)
1. Cuenta con GitHub. Instalar la GitHub App **solo** para el repositorio `TripLune`.
2. Workspace Hobby y región **Frankfurt**.
3. Crear: web service (Docker o Python), background worker arq, background worker de navegador y Key Value 256 MB (`noeviction`).
4. Añadir la tarjeta.
5. Variables de entorno: ver la lista al final.
6. Dominio `api.<dominio>`: un CNAME en Cloudflare hacia el servicio.

**4. OpenAI Platform**
1. Crear (o usar) la organización y dos **proyectos**: `triplune-prod` y `triplune-staging`.
2. En cada proyecto: *Settings → Limits → Spend* con un límite mensual y **"Enforce a hard limit"**.
3. Crear una API key por proyecto, con **fecha de caducidad** y **límite duro por key**.
4. Cargar crédito.
5. (Decisión del propietario) Rellenar el formulario de interés de SIWC (https://openai.com/form/sign-in-with-chatgpt-interest/) si se quiere identidad o uso del plan en la app distribuida. Si se quiere tratar el modo plan como open-source, decidir y añadir una licencia OSI al repositorio.

**5. Apple Developer**
1. *Certificates, Identifiers & Profiles → Keys*: crear una clave APNs para **Sandbox** y otra para **Production** (las claves nuevas por entorno son lo recomendado).
2. Descargar cada `.p8` (solo se puede una vez) y anotar el **Key ID** y el **Team ID**.
3. Activar la capability Push Notifications en el App ID.
4. (Si hay SIWC de identidad) Associated Domains `applinks:`/`webcredentials:` y publicar el `apple-app-site-association` en el dominio.

**6. Sentry**
1. Crear la organización eligiendo **EU (Frankfurt)**. Es irreversible.
2. Proyectos `triplune-ios` (Apple) y `triplune-backend` (FastAPI).
3. En *Organization Settings → Security & Privacy*, activar que no se guarden las IP y mantener el Data Scrubbing.
4. Copiar los dos DSN.

**7. PostHog**
1. Registrarse en **EU Cloud**.
2. Comprobar en *Settings → Project → General* que la captura de IP está desactivada.
3. Fijar **límites de facturación** por producto (o no añadir tarjeta).
4. Copiar la *Project API key* (pública, para el cliente) y el host `https://eu.i.posthog.com`.

**8. Upstash** (solo si no se usa Render Key Value): base de datos Redis regional en `eu-central-1` con el plan fijo de 250 MB; copiar la URL `rediss://`.

**Secretos que hay que cargar en la plataforma** (nunca en el repositorio):
- Existentes en `config.py`:
  - `TRIPLUNE_ENV=production`
  - `TRIPLUNE_DATABASE_URL`
  - `TRIPLUNE_REDIS_URL`
  - `TRIPLUNE_JOB_RUNNER=arq`
  - `TRIPLUNE_JWT_SECRET` (nuevo y aleatorio)
  - `TRIPLUNE_ENCRYPTION_KEYS` (clave Fernet nueva)
  - `TRIPLUNE_OPENAI_API_KEY`
  - `TRIPLUNE_APNS_KEY_ID`, `TRIPLUNE_APNS_TEAM_ID`, `TRIPLUNE_APNS_PRIVATE_KEY`, `TRIPLUNE_APNS_USE_SANDBOX`
  - `TRIPLUNE_IGNAV_API_KEY`
  - `TRIPLUNE_API_BASE_URL`, `TRIPLUNE_CORS_ORIGINS`
  - `TRIPLUNE_INBOUND_WEBHOOK_SECRET`
  - `TRIPLUNE_BROWSER_RESEARCH_ENABLED` (solo en el worker de navegador)
- **Nuevos que habría que añadir** (nombres propuestos):
  - `TRIPLUNE_S3_ENDPOINT`, `TRIPLUNE_S3_BUCKET`, `TRIPLUNE_S3_ACCESS_KEY_ID`, `TRIPLUNE_S3_SECRET_ACCESS_KEY`
  - `TRIPLUNE_SENTRY_DSN`
  - `TRIPLUNE_POSTHOG_API_KEY`, `TRIPLUNE_POSTHOG_HOST`
  - (opcional) `TRIPLUNE_CF_ACCOUNT_ID`, `TRIPLUNE_CF_BROWSER_TOKEN`

## B.11 Riesgos y puntos abiertos

1. Scale-to-zero de Neon con pools persistentes: no está documentado si una conexión ociosa impide dormir. Medir en staging.
2. Latencia entre Render Frankfurt y Neon Frankfurt (o entre Railway Amsterdam y Neon): medir el p50 por consulta antes de decidir.
3. Navegador alojado (Cloudflare): posibles bloqueos de sitios y uso desde Python sin documentar. Hace falta un spike.
4. Cambios de precio anunciados: R2 pasa a 0,0185 $/GB-mes para las suscripciones nuevas desde el 2027-01-01. Los Ultrafast de OpenAI pasan a ×6 desde el 2027-03-01 (no se usan).
5. SIWC: el uso del plan en iOS no está documentado, y la elegibilidad de TripLune es dudosa (sin licencia OSS; backend remoto).

---

# C. Fuentes (consultadas el 2026-12-21)

**OpenAI**
- https://developers.openai.com/siwc/quickstart.md
- https://developers.openai.com/siwc/llms.txt
- https://developers.openai.com/siwc/native-mobile.md
- https://developers.openai.com/siwc/request-client-id.md
- https://developers.openai.com/siwc/token-sharing-open-source.md
- https://developers.openai.com/siwc/token-sharing-open-source/sign-in.md
- https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations.md
- https://developers.openai.com/siwc/ui-ux-guidelines.md (referenciada; detalle en la investigación anterior)
- https://openai.com/form/sign-in-with-chatgpt-interest/ (no enviado)
- https://help.openai.com/en/articles/20001542-using-your-chatgpt-plan-in-other-apps-and-sites
- https://help.openai.com/en/articles/6950777-what-is-chatgpt-plus
- https://help.openai.com/en/articles/5112595-best-practices-for-api-key-safety
- https://openai.com/policies/services-agreement/
- https://openai.com/policies/eu-terms-of-use/
- https://developers.openai.com/api/docs/pricing.md
- https://developers.openai.com/api/docs/models.md
- https://developers.openai.com/api/docs/models/gpt-6.2-sol.md
- https://developers.openai.com/api/docs/models/gpt-6-luna.md
- https://developers.openai.com/api/docs/models/gpt-6.3-astra.md
- https://developers.openai.com/api/docs/guides/model-selection.md
- https://developers.openai.com/api/docs/guides/function-calling.md
- https://developers.openai.com/api/docs/guides/streaming-responses.md
- https://developers.openai.com/api/docs/guides/background.md
- https://developers.openai.com/api/docs/guides/agents.md
- https://developers.openai.com/api/docs/guides/prompt-caching.md
- https://developers.openai.com/api/docs/guides/your-data.md
- https://developers.openai.com/api/docs/guides/data-residency.md
- https://developers.openai.com/api/docs/guides/spend-limits.md
- https://developers.openai.com/api/docs/guides/safety-best-practices.md

**Neon**
- https://neon.com/pricing
- https://neon.com/docs/introduction/plans
- https://neon.com/docs/introduction/scale-to-zero
- https://neon.com/docs/introduction/regions
- https://neon.com/docs/manage/computes
- https://neon.com/docs/connect/connection-pooling

**Cloudflare**
- https://www.cloudflare.com/plans/network-cdn.md
- https://developers.cloudflare.com/waf/rate-limiting-rules/
- https://developers.cloudflare.com/r2/pricing/
- https://developers.cloudflare.com/r2/reference/data-location/
- https://developers.cloudflare.com/r2/api/tokens/
- https://developers.cloudflare.com/tunnel/
- https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/
- https://developers.cloudflare.com/workers/languages/python/
- https://developers.cloudflare.com/workers/languages/python/packages/
- https://developers.cloudflare.com/workers/platform/limits/
- https://developers.cloudflare.com/containers/
- https://developers.cloudflare.com/containers/pricing/
- https://developers.cloudflare.com/containers/platform-details/architecture/
- https://developers.cloudflare.com/containers/platform-details/limits/
- https://developers.cloudflare.com/browser-rendering/pricing/
- https://developers.cloudflare.com/browser-rendering/rest-api/
- https://developers.cloudflare.com/browser-run/cdp/playwright/
- https://developers.cloudflare.com/browser-run/limits/

**Render**
- https://render.com/pricing
- https://render.com/docs/free
- https://render.com/docs/regions
- https://render.com/docs/private-network
- https://render.com/docs/key-value
- https://render.com/docs/background-workers

**Railway**
- https://railway.com/pricing
- https://docs.railway.com/reference/pricing/plans
- https://docs.railway.com/reference/deployment-regions
- https://docs.railway.com/reference/private-networking
- https://docs.railway.com/reference/cron-jobs
- https://docs.railway.com/reference/usage-limits
- https://docs.railway.com/guides/redis

**Fly.io**
- https://docs.fly.io/about/pricing
- https://docs.fly.io/reference/regions/

**Hetzner**
- https://www.hetzner.com/cloud/regular-performance/

**Upstash**
- https://upstash.com/pricing/redis
- https://upstash.com/docs/redis/features/globaldatabase

**Apple**
- https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns
- https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns
- https://developer.apple.com/documentation/usernotifications/handling-notification-responses-from-apns
- https://developer.apple.com/documentation/bundleresources/entitlements/aps-environment

**Sentry**
- https://sentry.io/pricing/
- https://docs.sentry.io/organization/data-storage-location/
- https://sentry.io/changelog/data-storage-location-in-germany-is-generally-available (2024-04-16)
- https://docs.sentry.io/platforms/apple/guides/ios/configuration/options/
- https://docs.sentry.io/platforms/apple/data-management/data-collected/
- https://docs.sentry.io/platforms/python/configuration/options/
- https://docs.sentry.io/platforms/python/data-management/data-collected/
- https://docs.sentry.io/security-legal-pii/scrubbing/server-side-scrubbing/

**PostHog**
- https://posthog.com/pricing
- https://posthog.com/docs/privacy/gdpr-compliance
- https://posthog.com/docs/libraries/ios
- https://posthog.com/docs/libraries/python

**Código local consultado**
- `backend/app/config.py`
- `backend/app/agents/llm.py`
- `backend/app/agents/providers.py`
- `backend/app/api/v1/me.py`
- `backend/app/jobs/runner.py`
- `backend/app/jobs/events.py`
- `backend/app/db.py`
- `backend/.venv/.../arq/worker.py`
- `backend/.venv/.../sqlalchemy/dialects/postgresql/asyncpg.py`
- `ios/project.yml`
- `ios/TripLune/AI/LoopbackServer.swift`
