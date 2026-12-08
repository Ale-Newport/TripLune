# Investigación: integración de OpenAI / "Sign in with ChatGPT" en TripLune

Fecha de la investigación: 2026-11-29. App: TripLune (iOS nativa en SwiftUI + backend Python FastAPI).

## 0. Método y alcance

- Las cuatro páginas pedidas se leyeron **completas** a través de sus "gemelos" Markdown oficiales (la propia documentación indica que basta con añadir `.md` a la URL):
  - https://developers.openai.com/siwc (índice) → `https://developers.openai.com/siwc.md`
  - https://developers.openai.com/siwc/quickstart
  - https://developers.openai.com/siwc/token-sharing-open-source
  - https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations
- También se leyó la exportación completa de la documentación SIWC: https://developers.openai.com/siwc/llms-full.txt (incluye *Registration and sign-in*, *Accounts and sessions*, *Models and inference*, *Token reference*, *Errors and recovery*, *Self-hosted VMs*, *Codex app-server*, *UI/UX guidelines*, *On your website*, *In your ChatGPT plugin*, *Account security notification*, *Request a client ID*).
- Se consultó el documento de descubrimiento OIDC en vivo: https://auth.openai.com/.well-known/openid-configuration
- Se leyó el formulario de interés (https://openai.com/form/sign-in-with-chatgpt-interest/) **sin enviarlo**, y el artículo del Help Center https://help.openai.com/en/articles/20001542-using-your-chatgpt-plan-in-other-apps-and-sites
- Para la API general se leyeron los `.md` oficiales de https://developers.openai.com/api/docs/ (modelos, precios, function calling, structured outputs, streaming, referencia de eventos de streaming, conversation state, tools, web search, audio/voz, data controls, SDKs).
- **No hubo páginas que fallaran.** Lo que **no está documentado** se marca explícitamente como ⚠️ INCERTIDUMBRE.
- No se hizo ningún registro, ni se introdujeron credenciales, ni se envió ningún formulario.

> Nota: los nombres de modelos actuales (GPT-6.2 Astra/Sol, GPT-6 Luna, GPT-6.1 Terra, GPT-Live, etc.) se toman literalmente de la documentación consultada en esta fecha; no provienen de memoria.

---

## 1. Qué es "Sign in with ChatGPT" (SIWC)

### 1.1 Dos capacidades distintas

| Capacidad | Qué da | Scopes | Fuente |
|---|---|---|---|
| **Identidad (sign-in)** | ID token OIDC con identificador estable (`sub`), nombre, email, foto. **No** da acceso a conversaciones de ChatGPT ni a recursos de la API de OpenAI. | `openid profile email` | https://developers.openai.com/siwc/quickstart ("Understand scopes") |
| **Uso del plan de ChatGPT ("ChatGPT plan usage", antes "token sharing")** | Un `access_token` OAuth con el que la app hace peticiones a la **Responses API** facturadas contra el plan ChatGPT del usuario. No da acceso a la API key del usuario ni a sus conversaciones. | `offline_access resource.invoke chatgpt.tokens.use.direct` (además de los de identidad) | https://developers.openai.com/siwc/quickstart, https://developers.openai.com/siwc/token-sharing-open-source/sign-in |

Cita (quickstart): "Identity scopes don't grant access to ChatGPT conversations or OpenAI API resources."

Tipos de integración documentados (https://developers.openai.com/siwc/quickstart):
1. **Sign-in en tu web** (identidad) → https://developers.openai.com/siwc/website
2. **Sign-in en tu plugin de ChatGPT** → https://developers.openai.com/siwc/chatgpt-plugin
3. **Uso del plan de ChatGPT en tu app open-source** → https://developers.openai.com/siwc/token-sharing-open-source

No existe en la documentación una variante "app móvil / iOS".

### 1.2 Endpoints (producción)

Del documento de descubrimiento https://auth.openai.com/.well-known/openid-configuration (y repetidos en https://developers.openai.com/siwc/website):

| Elemento | Valor |
|---|---|
| Issuer | `https://auth.openai.com` |
| Authorization endpoint | `https://auth.openai.com/api/accounts/authorize` |
| Token endpoint | `https://auth.openai.com/api/accounts/oauth/token` |
| Revocation endpoint | `https://auth.openai.com/api/accounts/oauth/revoke` |
| UserInfo endpoint | `https://auth.openai.com/api/accounts/oauth/userinfo` |
| JWKS | `https://auth.openai.com/.well-known/jwks.json` |
| `response_types_supported` | `code` |
| `code_challenge_methods_supported` | `S256` (PKCE obligatorio en la práctica) |
| `response_modes_supported` | `query` |
| `grant_types_supported` | `authorization_code`, `refresh_token` |
| `id_token_signing_alg_values_supported` | `RS256` |
| `token_endpoint_auth_methods_supported` | `client_secret_basic`, `client_secret_post`, `none` |
| `scopes_supported` (publicados) | `openid`, `profile`, `email`, `offline_access` |

⚠️ `resource.invoke` y `chatgpt.tokens.use.direct` **no aparecen** en `scopes_supported` del discovery, aunque la guía OSS los exige. Usar los de la guía.

### 1.3 Flujo A — Identidad en web/backend (socios comerciales)

Fuente: https://developers.openai.com/siwc/website

- **Disponibilidad:** "Sign in with ChatGPT is currently available to selected commercial partners through a limited trial." Lista de espera.
- **Requisitos previos** (sección "Before you begin"): un client ID de OpenAI "typically beginning with `oaiapp_`", **una callback URL exacta registrada por entorno**, el método de autenticación del token endpoint (cliente **público** → `none`, sin secret; o **confidencial** → `client_secret_basic`, secret solo en servidor) y un backend capaz de guardar estado transaccional de corta vida.
- **Pasos:**
  1. Botón que apunta a una ruta del backend (en web se añade el atributo `data-oai-siwc-button`, opcional `data-oai-siwc-button-client="oaiapp_…"`).
  2. El backend genera `state`, `code_verifier` PKCE, `code_challenge` S256 y `nonce`; transacción de un solo uso (el ejemplo caduca en 10 min).
  3. Redirección a `authorization_endpoint` con `client_id`, `redirect_uri`, `response_type=code`, `scope=openid profile email`, `state`, `code_challenge`, `code_challenge_method=S256`, `nonce`. Parámetros opcionales de diagnóstico: `ext_device_token`, `ext_login_session_id`, `ext_login_started_at_ms` (solo en la petición de autorización, no en el intercambio).
  4. Callback: validar `state`/caducidad, comprobar `error`, extraer `code`.
  5. Intercambio en el token endpoint (form-urlencoded): `grant_type=authorization_code`, `code`, `redirect_uri`, `client_id`, `code_verifier` (+ Basic auth si confidencial). "For standard identity-only sign-in, the required artifact is `id_token`. Don't require an OpenAI `access_token` or `refresh_token`."
  6. Verificar el ID token: firma con JWKS, `iss`, `aud` = client ID, `exp`, `nonce`; `sub` obligatorio; `sid` si existe debe ser string no vacío.
  7. Vincular/crear cuenta local usando `(issuer, client_id, sub)` como identidad externa; enlazar por email **solo** si `email_verified === true`.
  8. Emitir sesión propia (cookie `HttpOnly; Secure; SameSite=Lax` en web). No guardar ID tokens crudos salvo necesidad documentada.

**Claims del ID token** (ejemplo y tabla en https://developers.openai.com/siwc/website): `iss`, `sub`, `aud` (array con el client ID), `nonce`, `auth_time`, `email`, `email_verified`, `name`, `sid`, `https://api.openai.com/auth` → `{ per_user_salt }`, `iat`, `exp`, `jti`, `at_hash`. Con `profile` puede venir `picture` (el ejemplo de código lo lee; `claims_supported` del discovery incluye `picture`, `given_name`, `family_name`, `locale`, etc.). El email **puede faltar** o venir con `email_verified: false`; hay que manejarlo.

**Logout remoto ("Account security notification")** (https://developers.openai.com/siwc/account-security-notification): OIDC Back-Channel Logout. OpenAI hace `POST` form-encoded con `logout_token=<JWT>` (`typ: logout+jwt`, evento `http://schemas.openid.net/event/backchannel-logout`) a un endpoint del backend configurado en **OpenAI Platform → OAuth apps → Security notifications**. Con `sub` sin `sid` → cerrar todas las sesiones del usuario; con `sid` → solo esas. Responder `200/204`, `400` si token inválido, `503` si fallo temporal.

### 1.4 Flujo B — Uso del plan de ChatGPT en apps open-source/locales (OAuth "dinámico")

Fuentes: https://developers.openai.com/siwc/token-sharing-open-source, https://developers.openai.com/siwc/token-sharing-open-source/sign-in, https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions, https://developers.openai.com/siwc/token-sharing-open-source/token-reference

**Registro de cliente:** no hay que pedir client ID ni secret. La primera autorización se hace con `client_id=dynamic_agent_client`; el usuario nombra y autoriza el "agente" y la callback devuelve un **client ID emitido** (`oaiapp_…`) ligado a **ese usuario y ese workspace**. Se guarda y reutiliza en futuros inicios de sesión. "This direct flow needs neither a client secret nor a partner API key."

**Host ID (`ext_agent_host_id`)**: obligatorio, uno distinto por "host" (instalación/VM), generado y persistido **antes** del primer sign-in, opaco (sin email ni IDs de usuario). Formatos: `urn:ietf:params:oauth:jwk-thumbprint:…` (recomendado, RFC 9278), `urn:uuid:<UUIDv4>` (soportado), `did:key:<key>`. No es credencial; OpenAI no verifica posesión de clave.

**Petición de autorización** (abrir el **navegador del sistema** en `https://auth.openai.com/api/accounts/authorize`, cada valor URL-encoded):

| Parámetro | Valor |
|---|---|
| `client_id` | `dynamic_agent_client` (primer registro) o el client ID emitido (reautorización) |
| `agent_name_hint` | nombre real de la app (p. ej. `TripLune`), **solo** en el registro inicial |
| `ext_agent_host_id` | host ID persistido |
| `id_token_hint` | (reautorización) ID token retenido; salta el selector de cuenta |
| `login_hint` | (reautorización, opcional) email guardado |
| `response_type` | `code` |
| `redirect_uri` | **loopback HTTP en `127.0.0.1`**, p. ej. `http://127.0.0.1:1455/auth/callback`; solo puede variar el puerto; no usar `localhost`; misma URI exacta en autorización e intercambio |
| `scope` | `openid profile email offline_access resource.invoke chatgpt.tokens.use.direct` |
| `resource` | `https://api.openai.com/v1` |
| `state`, `nonce` | aleatorios por intento |
| `code_challenge_method` | `S256` |
| `code_challenge` | base64url(SHA-256(verifier)) sin padding |

**Callback (registro nuevo):** `?code=…&scope=chatgpt.tokens.use.direct+email+offline_access+openid+profile+resource.invoke&state=…&client_id=<ISSUED_CLIENT_ID>`. Si viene `error=access_denied`, parar. En reautorización la callback puede omitir `client_id`; si trae uno distinto, rechazar.

**Intercambio:** `POST https://auth.openai.com/api/accounts/oauth/token` (form-urlencoded) con `grant_type=authorization_code`, `client_id` (emitido, nunca `dynamic_agent_client`), `code`, `code_verifier`, mismo `redirect_uri`, mismo `resource`. Sin secret. Si `invalid_grant`, descartar el código y reiniciar.

**Respuesta del token endpoint** (https://developers.openai.com/siwc/token-sharing-open-source/token-reference): `access_token`, `refresh_token`, `id_token`, `token_type`, `expires_in`, `scope`, `earliest_refresh_at`.
- Access token: **1 hora** (`expires_in: 3600`). Claims: `sub`, `aud` (`https://api.openai.com/v1`), `client_id`, `scope`, `https://api.openai.com/auth` {`per_user_salt`, `encrypted_auth_metadata`} (opacos), `iss`, `iat`, `exp`, `jti`, `nbf`.
- Refresh token: **30 días**, **rotatorio** (cada refresh devuelve uno nuevo con 30 días; sin límite de rotaciones mientras sea válido).

**Validación** (https://developers.openai.com/siwc/token-sharing-open-source/sign-in §4): firma JWKS, issuer, audience = client ID emitido, expiración, nonce; usar `sub` validado. **Comprobar que `scope` contiene `chatgpt.tokens.use.direct`**: "A valid ID token alone does not authorize ChatGPT plan usage." Si falta, mantener el login pero marcar el uso del plan como deshabilitado y ofrecer otra vía de pago (p. ej. API key propia) (https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery). Para re-pedir consentimiento: `prompt=consent` (o `force_reconsent=true` solo cuando OpenAI confirme el despliegue para tu integración).

**Refresh** (https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions): `POST https://auth.openai.com/api/accounts/oauth/token` con `grant_type=refresh_token`, `client_id` emitido, `refresh_token`, `resource=https://api.openai.com/v1`; **omitir `scope`**. Guardar siempre el último refresh token y **serializar** refrescos de la misma sesión. Errores terminales: `invalid_grant`, `invalid_refresh_token`, `token_expired`, `refresh_token_expired`, `refresh_token_invalidated`, `refresh_token_reused` → borrar tokens y repetir OAuth con el client ID guardado; `invalid_client` → corregir configuración.

**Revocación / desconexión:**
- Cerrar sesión: `POST` form-encoded al `revocation_endpoint` (`https://auth.openai.com/api/accounts/oauth/revoke`) con `token=<REFRESH_TOKEN>`, `token_type_hint=refresh_token`, `client_id` emitido; éxito = **HTTP 200 vacío** (también si ya era inválido). Reintentar con backoff ante red/5xx. Revocar no borra el cliente registrado.
- El usuario puede desconectar la app en ChatGPT Settings (Help Center: *Settings > Security and login > Login connections > Sign in with ChatGPT*). **OpenAI no notifica a la herramienta OSS** cuando el usuario desconecta; se detecta cuando una petición o refresh falla (https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery).
- Help Center: cerrar sesión en la app **no** desconecta la app ni detiene su uso autorizado del plan.

### 1.5 Redirect URIs en iOS (custom schemes / universal links)

- **Flujo B (plan usage OSS):** la documentación **solo** admite callback loopback `http://127.0.0.1:<puerto>/auth/callback` ("Do not substitute with `localhost`"). **No menciona** custom URL schemes, universal links, iOS ni Android. Para VMs remotas indica completar OAuth en la máquina local y transferir credenciales (https://developers.openai.com/siwc/token-sharing-open-source/self-hosted-vms).
- **Flujo A (identidad, socios):** requiere "An exact registered callback URL for each environment"; todos los ejemplos son `https://…`. No se documentan custom schemes ni universal links.
- ⚠️ INCERTIDUMBRE: no hay soporte documentado para un redirect directo a una app iOS. Opciones (inferencia de diseño, no documentación de OpenAI):
  - Para el flujo A (si se obtiene client ID): redirect a **callback HTTPS del backend** de TripLune; el backend intercambia el código y luego devuelve el control a la app con un esquema/enlace **propio** (p. ej. `triplune://auth/done?…` o universal link), usando `ASWebAuthenticationSession`. Así OpenAI solo ve una URL HTTPS.
  - Para el flujo B en iPhone: un listener HTTP dentro de la app en `127.0.0.1` + `ASWebAuthenticationSession` podría funcionar técnicamente, pero **no está documentado ni garantizado**; confirmar con OpenAI antes de construir sobre ello. Alternativa documentada: hacer el OAuth en un Mac (loopback) con un script y transferir el fichero de credenciales a un backend **autoalojado** (patrón "Self-hosted VMs").

---

## 2. Elegibilidad

### 2.1 Lo que dice cada fuente

- Quickstart (https://developers.openai.com/siwc/quickstart): "Sign in with ChatGPT is currently available to selected commercial partners through a limited trial. ChatGPT plan usage is available to all open-source partners and selected private clients." Usuarios elegibles para usar su plan: "Eligible ChatGPT Plus and Pro users".
- Request a client ID (https://developers.openai.com/siwc/request-client-id): "currently offered to a select group of commercial partners. To join the waitlist, complete the Sign in with ChatGPT interest form" (https://openai.com/form/sign-in-with-chatgpt-interest/).
- Overview plan usage (https://developers.openai.com/siwc/token-sharing-open-source): "These docs explain ChatGPT plan usage for open-source and locally hosted apps. If you're interested in offering it in a **paid or remotely hosted app**, complete the interest form."
- Formulario de interés: pide email de trabajo, nombre, **empresa**, web, capacidades (solo sign-in o sign-in + uso del plan) y productos. No pregunta plataforma (iOS) ni define criterios. No hay mención de verificación de organización.
- Help Center (https://help.openai.com/en/articles/20001542-using-your-chatgpt-plan-in-other-apps-and-sites): suscriptores **Go, Plus, Pro y Business** pueden usar su plan en apps comerciales participantes; "Supported open-source tools remain available to all ChatGPT users."
- ⚠️ INCERTIDUMBRE: discrepancia de planes elegibles (docs de desarrollador: Plus y Pro; Help Center: Go, Plus, Pro, Business; herramientas OSS: "all ChatGPT users"). La respuesta real llega en ejecución: error `subscription_sharing_user_not_eligible` (403).

### 2.2 Veredicto para TripLune

**(a) Proyecto personal / open-source:**
- **Uso del plan (Flujo B): disponible sin aprobación, sin lista de espera, sin client secret**, vía registro dinámico (`dynamic_agent_client`). Condiciones: la app debe ser open-source y/o de alojamiento local/autoalojado; credenciales en almacenamiento local o "self-hosted runtime" protegido; restricciones de preview (§2.3).
- Encaje con TripLune: encaja si (i) la app iOS llama a `api.openai.com` directamente desde el dispositivo con el token del usuario guardado en Keychain, o (ii) cada usuario usa **su propio** backend autoalojado (como una "self-hosted VM"). El obstáculo práctico es que el único redirect documentado es loopback `127.0.0.1` (ver §1.5).
- **Un backend FastAPI central y multiusuario que guarde tokens de usuarios = "remotely hosted"** → fuera de la documentación OSS → formulario de interés.
- Usar SIWC como **login principal** de un servicio alojado (Flujo A) → socios comerciales (lista de espera).

**(b) App comercial en App Store:**
- **Identidad (Flujo A):** solo socios comerciales seleccionados en prueba limitada → **lista de espera** (formulario de interés); client ID `oaiapp_…` provisionado por OpenAI; no autoservicio.
- **Uso del plan:** "paid or remotely hosted app" → **formulario de interés** ("selected private clients"). No autoservicio. Además deben cumplirse las pautas UI/UX (https://developers.openai.com/siwc/ui-ux-guidelines): modal de primera vez "You're using your ChatGPT plan", indicador "Using ChatGPT plan" junto al compositor, enlace "Manage usage" a https://chatgpt.com/settings/usage, y en la página de precios indicar qué planes de la app admiten "Use your ChatGPT plan".
- ⚠️ INCERTIDUMBRE: si una app iOS **gratuita y open-source** distribuida por App Store cuenta como "paid" no está definido. Confirmar con OpenAI.
- Mientras no haya aprobación: la vía disponible es la **API estándar con API key del desarrollador en el backend** (TripLune paga la inferencia).
- Fuera del alcance de OpenAI, pero relevante (https://developer.apple.com/app-store/review/guidelines/): la 4.8 obliga a ofrecer una opción de login equivalente con privacidad (p. ej. Sign in with Apple) si se usa un login de terceros para la cuenta principal; la 5.1.2(i) obliga a informar y pedir permiso explícito antes de compartir datos personales con IA de terceros.

### 2.3 Limitaciones de la preview (uso del plan)

Fuente: https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations (+ https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference)

- **Ruta/endpoint:** solo `POST https://api.openai.com/v1/responses` (más `GET https://api.openai.com/v1/models` para el catálogo). No usar los endpoints `backend-api` de ChatGPT. Otras rutas → `subscription_sharing_route_not_supported` (403).
- **Obligatorio en HTTP:** `store: false` y `stream: true`. `input` como **array** con todo el contexto necesario.
- **Mensajes de sistema:** usar `instructions` o mensajes `developer`; `{type: "message", role: "system"}` se rechaza.
- **Campos no soportados (omitir):** `background`, `conversation`, `max_output_tokens`, `max_tool_calls`, `metadata`, `moderation`, `multi_agent`, `prompt`, `prompt_cache_retention`, `safety_identifier`, `temperature`, `top_logprobs`, `top_p`, `truncation`, `user`.
- **Estado de conversación:** omitir `previous_response_id` en HTTP y reenviar el historial en `input`. En WebSocket, la continuación solo referencia respuestas de la misma conexión autenticada (sin almacenamiento persistente).
- **Herramientas soportadas:** function tools / custom tools **agrupadas en namespaces** o suministradas vía items de input `additional_tools`. **Web search** "remains subject to model and account/workspace policy".
- **Herramientas NO soportadas:** image generation, file search, Code Interpreter, computer use nativo, MCP/conectores alojados, `tool_search` de Responses; `programmatic_tool_calling` no se acepta en `tools`.
- **Entradas:** texto, imágenes y ficheros si el modelo los acepta. **No**: audio/vídeo de entrada, Files upload API, API de transcripción.
- **Modelos:** dependen de la cuenta; listar con `GET /v1/models` (respuesta con array `models`, mostrar `display_name`, enviar `slug` como `model`, filtrar `visibility == "list"`). Los ejemplos oficiales usan `gpt-6.1-sol` y `gpt-6.2-sol`.
- **Límites de uso:** no hay cifras de RPM/TPM publicadas para este flujo. Plus: límite de 5 horas **compartido entre todas las apps** que usan el plan; no aplica a Pro. El usuario puede fijar un límite semanal por app (10%–100%) y permitir o no créditos al agotar el plan (desactivado por defecto). Error `subscription_sharing_usage_limit_exceeded` (429), que puede llegar como `response.failed` **a mitad del stream**.
- **Éxito:** solo cuando llega `response.completed`; tratar aparte `response.incomplete`, `response.failed`, errores y streams cortados.
- ⚠️ INCERTIDUMBRES:
  - "Group function/custom tools in namespaces or supply them through `additional_tools`": no queda claro si se aceptan functions planas en `tools` a nivel superior. Lo seguro es envolverlas en `{"type":"namespace",…}`.
  - `text.format` (`json_schema`), `reasoning`, `tool_choice`, `parallel_tool_calls` **no** figuran como no soportados, pero tampoco como soportados explícitamente. Si algo no está permitido, el error es `subscription_sharing_unsupported_capability` (400) con `error.param`.
  - Streaming: obligatorio (`stream: true`).
  - Imágenes generadas: no (image generation no soportada).

---

## 3. SDKs y cabeceras

- **SDK oficial iOS/Swift:** **no existe.** SDKs oficiales: TypeScript/JavaScript (`openai`), Python (`openai`), .NET, Java, Go, Ruby y la CLI (https://developers.openai.com/api/docs/libraries). En Swift solo hay librerías **comunitarias** sin verificar por OpenAI (AIProxySwift, OpenAIKit, MacPaw/OpenAI). No hay ningún SDK ni ejemplo SIWC para iOS.
- **Agents SDK:** solo Python (`openai-agents-python`) y TypeScript (`openai-agents-js`).
- **Ejemplos SIWC oficiales:** TypeScript y Python con el SDK `openai`, pasando el access token como `apiKey`/`api_key`, `baseURL`/`base_url = "https://api.openai.com/v1"` y `maxRetries`/`max_retries = 0` (https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference). Hay ejemplos de validación de logout token en TS/Python y de sign-in web en Node (`jose`).
- **Cabeceras con token compartido:** solo `Authorization: Bearer <ACCESS_TOKEN>` y `Content-Type: application/json`. No se documenta ninguna cabecera adicional obligatoria (ni de organización, ni de cuenta). Codex app-server añade `originator`/User-Agent a partir de `clientInfo` (https://developers.openai.com/siwc/token-sharing-open-source/codex-app-server). Conservar el request ID para diagnóstico (la guía web lee `openai-request-id` o `x-request-id`). Algunos errores previos al stream llegan como `{"detail":"…"}`, no con el objeto `error` estándar.

---

## 4. ¿Token en backend o solo en dispositivo? Datos y retención

- **Flujo B (OSS):** "Keep access, refresh, and retained ID tokens in **protected local or self-hosted runtime storage**. Keep tokens out of browser storage, source control, logs, analytics, and support transcripts." Nunca en URLs. Ficheros con permisos `0600` y escritura atómica (https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions, …/sign-in §5). Se permite una **VM autoalojada** transfiriendo las credenciales por canal seguro (SSH); la VM pasa a ser dueña de los refrescos (https://developers.openai.com/siwc/token-sharing-open-source/self-hosted-vms). La atribución por host y la revocación de sesiones transferidas aún no están disponibles.
  - En iOS, el equivalente natural es el **Keychain** (inferencia).
  - Un backend **operado por TripLune** que guarda tokens de muchos usuarios = "remotely hosted" → no cubierto; formulario de interés.
- **Flujo A (identidad):** el intercambio y la verificación se hacen en el backend; el client secret (si es confidencial) solo en el servidor; no exponer ID token ni verifier al cliente; "Avoid storing raw OpenAI ID tokens after verification unless a separately documented requirement demands it."
- **Retención en la API (general)** (https://developers.openai.com/api/docs/guides/your-data, https://developers.openai.com/api/docs/guides/conversation-state):
  - Los datos de la API no se usan para entrenar sin consentimiento explícito.
  - Logs de abuse monitoring: hasta 30 días por defecto (`/v1/responses` incluido).
  - Los objetos Response se guardan 30 días por defecto; `store: false` lo desactiva. Los objetos Conversation no tienen TTL de 30 días.
  - Zero Data Retention / Modified Abuse Monitoring requieren aprobación previa.
- **Con el plan de ChatGPT:** `store: false` es obligatorio; no hay otra regla de retención específica documentada. ⚠️ INCERTIDUMBRE.
- **Qué recibe la app (Help Center):** nombre, email y foto de perfil; no conversaciones, memorias ni API key.

---

## 5. API de OpenAI actual (con API key propia en el backend)

### 5.1 ¿Qué API usar para apps agénticas?

- "While Chat Completions remains supported, **Responses is recommended for all new projects**." (https://developers.openai.com/api/docs/guides/migrate-to-responses)
- Comparativa (https://developers.openai.com/api/docs/guides/agents):
  - **Responses API**: llamadas directas y agentes "desde cero"; integración alta; estado manual, encadenado o Conversations.
  - **Agents SDK** (Python/TS): bucle del agente, handoffs, guardrails y tracing dentro de tu aplicación.
  - **Agents API**: agentes de larga duración con el harness de Codex gestionado por OpenAI (sandbox, sesiones).
- **Recomendación para TripLune:** **Responses API** desde FastAPI (SDK Python `openai`), con un bucle de herramientas propio o el **Agents SDK de Python** si se quieren handoffs y tracing. Es el único camino compatible a la vez con la API key y con el plan de ChatGPT (que solo admite `/v1/responses`).

### 5.2 Function calling con esquemas estrictos

Fuente: https://developers.openai.com/api/docs/guides/function-calling

- La definición en `tools` es `{ "type": "function", "name", "description", "parameters": <JSON Schema>, "strict": true }`.
- **Strict:** cada objeto lleva `additionalProperties: false` y **todas** las propiedades en `required`; los opcionales se expresan con `"type": ["string","null"]`. "We recommend always enabling strict mode." Si se omite `strict`, Responses intenta normalizar a strict y, si no puede, vuelve a non-strict (la respuesta mostrará `strict: false`).
- `tool_choice`: `"auto"` (por defecto), `"required"`, `"none"`, `{"type":"function","name":"…"}` o `{"type":"allowed_tools","mode":"auto","tools":[…]}`. `parallel_tool_calls: false` → como mucho una llamada.
- **Namespaces:** `{"type":"namespace","name":"crm","description":"…","tools":[…functions…]}`. Esta es la forma recomendada para el flujo con plan de ChatGPT.
- La salida trae items `{"type":"function_call","id":"fc_…","call_id":"call_…","name":"…","arguments":"<JSON string>"}`. Puede haber varios; hay que ejecutar todos.
- Para devolver el resultado se añade al `input` (junto con **todos** los items de `output`, incluidos los de reasoning) un `{"type":"function_call_output","call_id":"call_…","output":"<string>"}`. `output` también admite un array de imágenes o ficheros.
- Se aconseja tener menos de unas 20 funciones disponibles al inicio de un turno.

### 5.3 Structured Outputs (`text.format`)

Fuente: https://developers.openai.com/api/docs/guides/structured-outputs

- Forma: `"text": { "format": { "type": "json_schema", "name": "…", "strict": true, "schema": { … } } }`. JSON mode: `{"type":"json_object"}`, aunque no se recomienda.
- Las functions sirven para conectar el modelo con tu sistema; `text.format` sirve para estructurar la respuesta final al usuario.
- Reglas: la raíz debe ser un objeto (no `anyOf`); todos los campos van en `required`; `additionalProperties: false` en cada objeto; máximo 5000 propiedades y 10 niveles de anidamiento; máximo 1000 valores de enum; se admiten `$defs` y esquemas recursivos; no se admiten `allOf`, `not`, `if/then/else`, `dependentRequired` ni `dependentSchemas`.
- Restricciones soportadas: en strings, `pattern` y `format` (`date-time`, `time`, `date`, `duration`, `email`, `hostname`, `ipv4`, `ipv6`, `uuid`); en números, `minimum`, `maximum`, `exclusiveMinimum`, `exclusiveMaximum` y `multipleOf`; en arrays, `minItems` y `maxItems`.
- Casos límite:
  - `status: "incomplete"` con `incomplete_details.reason: "max_output_tokens"`.
  - Contenido `{"type":"refusal","refusal":"…"}` en lugar de `output_text`.
  - El JSON viene como texto en `output[].content[].text` (los SDKs exponen `output_text`).

### 5.4 Petición completa (API key; backend)

```json
POST https://api.openai.com/v1/responses
Authorization: Bearer $OPENAI_API_KEY
Content-Type: application/json

{
  "model": "gpt-6.2-sol",
  "input": [
    {"role": "developer", "content": "Eres el planificador de viajes de TripLune. ..."},
    {"role": "user", "content": "Planifica 3 días en Lisboa en marzo"}
  ],
  "instructions": "Guía solo para esta petición (opcional)",
  "tools": [
    {
      "type": "function",
      "name": "search_places",
      "description": "Busca lugares en una ciudad.",
      "strict": true,
      "parameters": {
        "type": "object",
        "properties": {
          "city": {"type": "string"},
          "category": {"type": "string", "enum": ["food", "museum", "outdoors"]},
          "max_results": {"type": ["integer", "null"]}
        },
        "required": ["city", "category", "max_results"],
        "additionalProperties": false
      }
    },
    {"type": "web_search", "user_location": {"type": "approximate", "country": "PT", "city": "Lisbon"}}
  ],
  "tool_choice": "auto",
  "parallel_tool_calls": true,
  "reasoning": {"effort": "low"},
  "text": {
    "format": {
      "type": "json_schema",
      "name": "trip_plan",
      "strict": true,
      "schema": {
        "type": "object",
        "properties": {
          "days": {"type": "array", "items": {
            "type": "object",
            "properties": {"date": {"type": "string", "format": "date"}, "items": {"type": "array", "items": {"type": "string"}}},
            "required": ["date", "items"], "additionalProperties": false}},
          "summary": {"type": "string"}
        },
        "required": ["days", "summary"],
        "additionalProperties": false
      }
    }
  },
  "store": false,
  "stream": true
}
```

- Con `store: true` se puede encadenar con `"previous_response_id": "resp_…"` y enviar solo los `function_call_output` nuevos en `input`. Aun así, todos los tokens previos de la cadena se facturan como input.
- GPT-6.2: las `instructions` de nivel superior se **anexan después** de `input`. Lo reutilizable va como primer mensaje `developer` para aprovechar el prompt caching (https://developers.openai.com/api/docs/guides/latest-model/gpt-6.2-astra).
- GPT-6.2 Sol y Astra **rechazan** `reasoning.effort: "none"` (https://developers.openai.com/api/docs/guides/reasoning).

**Respuesta (no-stream) — extracto de forma** (https://developers.openai.com/api/reference/resources/responses/methods/create):
```json
{
  "id": "resp_…", "object": "response", "status": "completed",
  "output": [
    {"type": "reasoning", "id": "rs_…"},
    {"type": "function_call", "id": "fc_…", "call_id": "call_…", "name": "search_places",
     "arguments": "{\"city\":\"Lisbon\",\"category\":\"food\",\"max_results\":null}"}
  ],
  "usage": {"input_tokens": 0, "output_tokens": 0, "total_tokens": 0}
}
```
La respuesta final es un `{"type":"message","role":"assistant","content":[{"type":"output_text","text":"{…JSON del esquema…}","annotations":[]}]}`.

> El item `reasoning` aparece en modelos con razonamiento; su forma exacta no se detalla aquí. Hay que reenviarlo tal cual (https://developers.openai.com/api/docs/guides/conversation-state).

### 5.5 Eventos de streaming (SSE)

Fuentes: https://developers.openai.com/api/reference/resources/responses/streaming-events, https://developers.openai.com/api/docs/guides/streaming-responses

Cada evento es JSON con `type` y `sequence_number`. Los relevantes:
- Ciclo de vida: `response.created`, `response.in_progress`, `response.queued`, `response.completed`, `response.incomplete`, `response.failed`, `error`.
- Items: `response.output_item.added`, `response.output_item.done`, `response.content_part.added`, `response.content_part.done`.
- Texto: `response.output_text.delta` (`item_id`, `output_index`, `content_index`, `delta`), `response.output_text.done`, `response.output_text.annotation.added`, `response.refusal.delta`, `response.refusal.done`.
- Functions: `response.function_call_arguments.delta` (`item_id`, `output_index`, `delta`) y `response.function_call_arguments.done` (`arguments` completos). El nombre y el `call_id` llegan en `response.output_item.added` (con `item.type == "function_call"`).
- Custom tools: `response.custom_tool_call_input.delta` y `.done`.
- Razonamiento: `response.reasoning_summary_part.added` y `.done`, `response.reasoning_summary_text.delta` y `.done`, `response.reasoning_text.delta` y `.done`.
- Web search: `response.web_search_call.in_progress`, `.searching` y `.completed`.
- Otros: `response.file_search_call.*`, `response.code_interpreter_call.*`, `response.image_generation_call.*`, `response.mcp_call.*`, `response.mcp_list_tools.*`, `response.shell_call_*`, `response.compaction.compacting`, `response.audio.*`.

Hay además un **modo WebSocket** de Responses para baja latencia (https://developers.openai.com/api/docs/guides/websocket-mode).

### 5.6 Modelos recomendados y precios (USD por 1M tokens, Standard, contexto corto)

Fuentes: https://developers.openai.com/api/docs/models, https://developers.openai.com/api/docs/guides/model-selection, https://developers.openai.com/api/docs/pricing y las páginas de cada modelo.

| Uso en TripLune | Model ID | Input | Cached input | Output | Notas |
|---|---|---:|---:|---:|---|
| Orquestación barata/rápida, clasificación, extracción | `gpt-6-luna` | $0.10 | $0.01 | $0.50 | "most efficient model for focused, high-volume tasks"; `reasoning.effort` de `none` a `max` (por defecto `medium`); con tools usar Responses |
| Modelo principal (planificación, agentes) | `gpt-6.2-sol` | $2.00 | $0.10 | $10.00 | "For most API workflows, start with GPT-6.2 Sol at medium reasoning effort"; no admite `effort: none` |
| Máxima calidad | `gpt-6.2-astra` | $8.00 | $0.40 | $40.00 | buque insignia |
| Visión (fotos, capturas) | `gpt-6.1-terra` | $1.00 | $0.05 | $5.00 | tool calling solo en Responses |

- Todos: contexto de 1.050.000 tokens y 128.000 de salida máxima.
- Por encima de 272K tokens de input, el input se paga x2 y el output x1.5. Batch cuesta el 50%; Fast mode, el doble.
- Herramientas: `web_search` cuesta $10 por 1.000 llamadas más los tokens de contenido a tarifa del modelo; file search, $2.50 por 1.000 llamadas más $0.10 por GB y día (1 GB gratis).

### 5.7 Herramientas integradas (con API key)

Fuentes: https://developers.openai.com/api/docs/guides/tools, https://developers.openai.com/api/docs/models/gpt-6.2-sol

GPT-6.2 Sol/Astra, GPT-6 Luna y GPT-6.1 Terra soportan en Responses:
- `web_search`: admite `filters.allowed_domains` y `filters.blocked_domains` (hasta 100), `user_location` y `search_context_size`. `web_search_preview` queda como legado.
- `file_search`: requiere `vector_store_ids`.
- `computer_use`: tool `{"type":"computer"}`.
- `code_interpreter`, `image_generation`, `hosted_shell`, `apply_patch`, `skills`, `mcp` y `tool_search` (este último desde gpt-5.4).

Con el **plan de ChatGPT** solo queda `web_search`, sujeto a la política de la cuenta (§2.3).

### 5.8 Voz en iOS

Fuentes: https://developers.openai.com/api/docs/guides/audio, https://developers.openai.com/api/docs/guides/live, https://developers.openai.com/api/docs/guides/voice-agents, https://developers.openai.com/api/docs/guides/voice-webrtc, https://developers.openai.com/api/docs/guides/realtime

- **Recomendación oficial para voz conversacional nueva: GPT-Live** (`gpt-live-1.1`).
  - Full-duplex, con delegación a un backend (un modelo de Responses o tu propio agente).
  - Precio: $0.05/min activo y $0.02/min en standby, más el uso del modelo backend.
  - Conexión **WebRTC**, "recommended for audio connections in browser, mobile, and server applications". El servidor crea la sesión con `POST /v1/live/sessions` usando la **API key del proyecto**; la key nunca va al cliente.
  - Hay un SDK **de terceros** en React Native para iOS (Switchboard OpenAI Live Toolkit). **No hay SDK oficial nativo Swift.**
- **Realtime API** (`gpt-realtime-2.1` y `gpt-realtime-2.1-mini`): speech-to-speech con herramientas en una misma sesión.
  - Conexión WebRTC con **client secret efímero**, que el backend crea con `POST /v1/realtime/client_secrets`; el cliente conecta con `POST /v1/realtime/calls`.
  - Audio, por 1M tokens: 2.1 cuesta $32 de input y $64 de output; 2.1-mini, $10 y $20.
- **Pipeline encadenado** (STT → agente de texto → TTS): da más control sobre cada etapa.
- **Viabilidad en iOS:** sí, vía WebRTC. Se necesita una librería WebRTC nativa (inferencia; ver https://developers.openai.com/api/docs/guides/realtime-webrtc-warp para clientes nativos).
- **Con el plan de ChatGPT la voz NO está disponible:** "Audio/video input … and the transcription API are not supported by this flow." Opciones para un modo voz con el token compartido:
  - STT y TTS **en el dispositivo** (frameworks de Apple), enviando solo texto a Responses.
  - O facturar la voz a la API key de TripLune.

---

## 6. Recomendación de arquitectura para TripLune (resumen)

1. **Ahora (sin aprobación de OpenAI):** el backend FastAPI llama a la **Responses API con la API key de TripLune**.
   - Modelos: `gpt-6-luna` para router y extracción, `gpt-6.2-sol` para planificación.
   - Function tools `strict` y salida final con `text.format` `json_schema`.
   - `stream: true` hacia la app (SSE re-emitido).
   - Diseñar el cliente para funcionar **sin `previous_response_id`** (historial completo en `input`, `store: false`). Así es compatible con el modo "plan de ChatGPT".
   - Envolver las functions en un `namespace`.
   - Evitar `temperature`, `max_output_tokens`, `metadata`, `user` y `safety_identifier` en el camino compartido.
2. **Si TripLune es personal/open-source:** añadir un modo "Usar mi plan de ChatGPT" con el flujo dinámico.
   - En iOS, ⚠️ el redirect loopback no está documentado para móviles; validar con un prototipo o con OpenAI. Si no, hacer el OAuth desde un Mac y trasladar credenciales a un backend autoalojado.
   - Tokens en el Keychain o en un almacenamiento autoalojado con permisos restringidos; refresco serializado; revocación al cerrar sesión.
3. **Si TripLune es comercial (App Store):** rellenar el formulario de interés (https://openai.com/form/sign-in-with-chatgpt-interest/) para identidad y/o uso del plan.
   - Implementar el Flujo A en el backend con callback HTTPS y retorno a la app con un esquema o universal link propios.
   - Ofrecer Sign in with Apple (pauta 4.8) y el consentimiento de la 5.1.2(i).

## 7. Lista de incertidumbres a confirmar con OpenAI

1. Redirect para apps iOS: ¿se admiten custom schemes, universal links o el loopback desde `ASWebAuthenticationSession`?
2. Si una app iOS gratuita y open-source distribuida por App Store se considera "paid or remotely hosted".
3. Planes de usuario elegibles: Plus y Pro según las docs de desarrollador; Go, Plus, Pro y Business según el Help Center; "all ChatGPT users" para herramientas OSS.
4. Si en el flujo del plan se aceptan functions de nivel superior sin namespace, `text.format` `json_schema`, `reasoning.effort` y `tool_choice`.
5. Límites numéricos (RPM/TPM) del flujo con plan de ChatGPT: no publicados.
6. Reglas de retención específicas del flujo con plan, más allá de `store: false`.
7. Los scopes `resource.invoke` y `chatgpt.tokens.use.direct` no figuran en `scopes_supported` del discovery.
