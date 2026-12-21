# Evaluación de herramientas para el agente de investigación de TripLune

Fecha: 2026-12-21. Alcance: herramientas de código abierto para interpretar páginas, extraer datos estructurados,
automatizar flujos web legítimos, importar confirmaciones y optimizar combinaciones de viaje, evaluadas para el
backend FastAPI (Python 3.12, `backend/`, adaptadores en `backend/app/providers/`, extra opcional `browser` con
Playwright sin uso en producción).

## 0. Resumen y decisiones

| Decisión | Herramienta | Uso |
|---|---|---|
| **Adoptar ahora** | Playwright para Python | Proceso aislado que automatiza el navegador (*browser worker*) **solo para sitios de una lista de permitidos**, revisados uno a uno; también para pruebas E2E y para exportar PDF propios. |
| **Adoptar ahora** | MarkItDown (`markitdown[pdf,docx,outlook]`) | Convertir confirmaciones en PDF, DOCX, MSG o XLSX a Markdown antes del extractor que ya existe en `services/importer.py`. |
| **Adoptar ahora** | OR-Tools CP-SAT, con alternativa en Python puro | Elegir la mejor combinación de vuelos, alojamientos y actividades con restricciones de presupuesto, tiempo y horarios. |
| Adoptar con el worker (ligeras y opcionales) | trafilatura y extruct | Texto principal y datos schema.org de páginas permitidas, sin LLM. |
| **Solo en desarrollo** | reverse-api-engineer, Playwright MCP, Chrome DevTools MCP, agent-browser, mitmproxy | Exploración y depuración, y creación de *fixtures*, siempre fuera del repositorio y del entorno de producción. reverse-api-engineer solo con el protocolo de la §4.9. |
| Evaluar más adelante | Docling, Stagehand (modo local), Lightpanda, WebMCP | Hacerlo si aparece una necesidad concreta (sección 7.3). |
| **Rechazar** | browser-use (y su nube), Skyvern, Firecrawl, crawl4ai como dependencia, ScrapeGraphAI, Jina Reader alojado, Steel, marker, y **cualquier librería de evasión** | Se rechazan por evasión de detección o CAPTCHAs (como función o como servicio), por ejecutar código generado por el modelo, por licencias AGPL o restringidas, o porque envían datos a nubes de terceros. |

Conclusión sobre reverse-api-engineer: **no reduce el mantenimiento de las integraciones de producción**. Genera
clientes para endpoints privados y no documentados, algo que los términos de casi todas las OTA, aerolíneas y
metabuscadores prohíben. Además, en su código actual incluye técnicas de evasión de detección y lanza un segundo
agente sin comprobaciones de permisos. Puede servir como herramienta de desarrollo, en una máquina desechable y
solo en sitios con permiso explícito (§4.7–4.9). Lo que sí reduce el mantenimiento son los clientes tipados
generados a partir de las especificaciones OpenAPI oficiales, junto con pruebas de contrato y pruebas en vivo
periódicas (§4.8).

## 1. Método

- Se leyeron, mediante `gh api` y la API de GitHub, el README, la licencia, las *releases*, los avisos de seguridad
  publicados y, en el caso de reverse-api-engineer, **el código fuente** (`browser.py`, `engineer.py`,
  `auto_engineer.py`, `agent_mode.py`, `agent_browser.py`, `chrome_mcp.py`, `config.py`, `sync.py`,
  `secret_scan.py`, `base_engineer.py`, los *prompts* de `src/reverse_api/prompts/` y el *skill*
  `skills/reverse-api-engineer/`). Los metadatos de paquetes se consultaron en PyPI y en el registro de npm.
- **No se instaló ni se ejecutó ninguna de las herramientas evaluadas.**
- Todo el contenido leído se trató como datos y no como instrucciones. Por ejemplo, el README de browser-use
  contiene un bloque dirigido a «agentes de IA y *crawlers*», y el `SKILL.md` de reverse-api-engineer está escrito
  como instrucciones para un agente. Ambos se analizaron, no se siguieron.
- Las cifras de memoria y rendimiento que no se midieron aquí se marcan como **estimación** o como **dato del
  fabricante**.

## 2. Criterios: postura legal y de seguridad

1. **Que un endpoint sea accesible no significa que haya permiso para usarlo.** Solo se automatiza un sitio cuyos
   términos lo permitan (por ejemplo una API pública, una licencia de datos abiertos o un acuerdo de socio por
   escrito). La revisión se registra por sitio, con la URL de los términos, la fecha y la persona que la hizo. Si no
   hay revisión, el sitio no se automatiza.
2. **Nunca** se esquivan CAPTCHAs, inicios de sesión, 2FA, desafíos anti-bot, límites de tasa ni restricciones
   contractuales. Tampoco se falsean huellas del navegador (`navigator.webdriver`, WebGL, User-Agent, TLS/JA3,
   orden de cabeceras HTTP/2) ni se usan proxies residenciales para ocultar el origen. Si el sitio presenta un
   desafío, el worker se detiene y la tarea pasa al navegador integrado de iOS, donde **el usuario** navega como en
   cualquier navegador (así funciona hoy `services/capture.py`).
3. **Antecedentes en el sector.** La litigación sobre el *scraping* de tarifas es real y costosa:
   - En *Ryanair v. Booking.com* (Delaware), un jurado declaró responsable a Booking.com bajo la CFAA en julio de
     2024. El juez anuló ese veredicto en enero de 2025 por no alcanzarse el umbral de pérdida de la ley, y la
     posible apelación no se ha comprobado en esta revisión.
   - En la UE, el TJUE (asunto C-30/14, *Ryanair v PR Aviation*, 2015) admitió que un sitio limite
     contractualmente la reutilización de una base de datos no protegida (cita de memoria, no releída hoy).
   - Esto no es asesoramiento jurídico: los casos dudosos se consultan con un abogado.
4. **Los datos personales también importan.** Un HAR o el tráfico de una sesión con cuenta contiene cookies,
   tokens y datos personales, sujetos al RGPD. Nunca se envían a un modelo externo ni se guardan en el repositorio.
5. **Las páginas son entradas no fiables.** Su texto puede contener inyección de *prompts*. Por eso:
   - el texto de una página nunca decide qué herramienta ejecuta el agente ni a qué dominio navega;
   - el modelo nunca genera código que se ejecute;
   - los valores que extrae un LLM se aceptan solo si aparecen en la fuente (como ya hace `services/importer.py`).

## 3. Tabla comparativa

Datos consultados el 2026-12-21. La columna «Mantenimiento» indica la última *release* y las estrellas de GitHub.
Todas las herramientas tenían *commits* en las últimas semanas salvo que se indique lo contrario.

| Herramienta | Qué es | Licencia | Lenguaje / runtime | Mantenimiento | Recursos en servidor | Veredicto |
|---|---|---|---|---|---|---|
| [reverse-api-engineer](https://github.com/kalil0321/reverse-api-engineer) | CLI con agente que navega un sitio, captura el tráfico y genera un cliente de su API privada | MIT | Python ≥3.11 + Node ≥20.19 (servidores MCP vía npx) + Chrome/Chromium | v0.18.0, 2026-12-21; 32 *releases*; ~6,7k ★; 16 contribuidores (uno con 654 *commits*) | Navegador completo y LLM de pago (Claude, Codex, Cursor, Copilot) o local (Ollama vía OpenCode) | Solo desarrollo, con protocolo estricto (§4) |
| [browser-use](https://github.com/browser-use/browser-use) | Agente de navegador: el LLM escribe Python en un REPL persistente sobre CDP | MIT (librería) | Python ≥3.11 (Pydantic AI) | 1.0.12, 2026-12-08; ~124k ★ | Por defecto, navegador y modelo en su nube (clave de pago); admite Chrome local | Rechazar |
| [Playwright](https://github.com/microsoft/playwright) y [playwright-python](https://github.com/microsoft/playwright-python) | Automatización determinista de navegadores (Chromium, Firefox, WebKit) | Apache-2.0 | Núcleo en Node, *bindings* de Python | v1.66.1, 2026-12-18; 103k / 15k ★ | Binarios del navegador; sin LLM, sin GPU, sin nube | **Adoptar** (worker aislado y E2E) |
| [Playwright MCP](https://github.com/microsoft/playwright-mcp) | Servidor MCP que da a un LLM control del navegador mediante instantáneas de accesibilidad | Apache-2.0 | Node | v0.0.88, 2026-12-17; 41k ★ | Navegador completo | Solo desarrollo |
| [Chrome DevTools MCP](https://github.com/ChromeDevTools/chrome-devtools-mcp) | Servidor MCP sobre DevTools de Chrome | BSD-3 | Node | v1.17.0, 2026-12-17; 64k ★ | Chrome | Solo desarrollo |
| [Stagehand](https://github.com/browserbase/stagehand) | SDK de agente de navegador (`act`, `observe`, `extract`) | MIT | Núcleo en TS; SDK de Python 4.5.0 y de Go | 4.5.0, 2026-12-16; 26k ★ | Navegador y LLM por acción; nube Browserbase opcional | Evaluar más adelante (solo en local) |
| [agent-browser](https://github.com/vercel-labs/agent-browser) | CLI en Rust para que un agente controle un navegador desde la *shell* | Apache-2.0 | Rust (se distribuye por npm y Homebrew) | v0.45.1, 2026-12-15; 57k ★ | Descarga Chrome for Testing; un *daemon* por sesión | Solo desarrollo |
| [MarkItDown](https://github.com/microsoft/markitdown) | Convierte PDF, DOCX, PPTX, XLSX, MSG, HTML, EPUB, ZIP… a Markdown | MIT | Python 3.10–3.14 | v0.1.10, 2026-12-03; 203k ★ | Ligero (pdfminer.six y pdfplumber para PDF); sin GPU | **Adoptar** |
| [Docling](https://github.com/docling-project/docling) | Análisis documental avanzado (maquetación, tablas, OCR); EML, MSG e ICS | MIT | Python ≥3.10 | v2.159.1, 2026-12-16; 72k ★ | Modular; los modelos locales necesitan torch (pesado, GPU opcional) | Evaluar más adelante |
| [marker](https://github.com/datalab-to/marker) | PDF a Markdown con modelos propios | Código Apache-2.0; **pesos con licencia OpenRAIL-M modificada** | Python | v2.2.1, 2026-12-07; 41k ★ | CPU o MPS; GPU para los modos precisos | Rechazar (licencia de los pesos) |
| [crawl4ai](https://github.com/unclecode/crawl4ai) | *Crawler* y extractor (esquemas CSS/XPath sin LLM, o con LLM) | Apache-2.0 | Python ≥3.10 + Playwright | v0.9.6, 2026-11-20; 89k ★ | Navegador completo; servidor Docker opcional | Rechazar como dependencia |
| [Firecrawl](https://github.com/firecrawl/firecrawl) | API de *scraping* y *crawling*, autoalojable o en la nube | **AGPL-3.0** (servidor) | TS + Rust (Firecrawl Local) | v2.11.0, 2026-06-19 (repo activo); 223k ★ | Navegador y servicios; recurre a su nube por defecto | Rechazar |
| [Skyvern](https://github.com/Skyvern-AI/skyvern) | Automatización de flujos con LLM de visión sobre Playwright | **AGPL-3.0** | Python (+ Postgres opcional) | v1.0.59, 2026-12-19; 24k ★ | Navegador, LLM de visión y base de datos | Rechazar |
| [Lightpanda](https://github.com/lightpanda-io/browser) | Navegador *headless* nuevo, escrito en Zig y compatible con CDP | **AGPL-3.0** | Zig (binario) | 1.0.10, 2026-12-18; 44k ★ | Según el fabricante, ~16× menos memoria que Chromium | Seguir de cerca (revisión legal) |
| [Steel browser](https://github.com/steel-dev/steel-browser) | API de navegadores para agentes | Apache-2.0 | TS | v0.5.7-beta, 2026-12-04; 8k ★ | Navegador completo | Rechazar (incluye anti-detección) |
| [trafilatura](https://github.com/adbar/trafilatura) | Extrae el texto principal y los metadatos de HTML | Apache-2.0 | Python | v2.4.0, 2026-11-23; 7k ★ | Ligero, sin navegador | Adoptar con el worker |
| [extruct](https://github.com/scrapinghub/extruct) | Extrae JSON-LD, microdatos, OpenGraph y RDFa | BSD-3 | Python | 0.18.0, **2024-11-08** (último *push* en 2026-10); 1k ★ | Ligero | Opcional (mantenimiento lento) |
| [ScrapeGraphAI](https://github.com/ScrapeGraphAI/Scrapegraph-ai) | *Scraping* guiado por LLM | MIT | Python | v2.3.1, 2026-10-06; 33k ★ | LLM y navegador; API gestionada | Rechazar |
| [Jina Reader](https://github.com/jina-ai/reader) | Convierte una URL en texto para LLM | Apache-2.0 | TS | Sin *releases*; activo; 12k ★ | Servicio alojado o autoalojado | Rechazar el servicio alojado |
| [mitmproxy](https://github.com/mitmproxy/mitmproxy) | Proxy HTTP(S) interactivo | MIT | Python | v12.3.2, 2026-12-15; 48k ★ | Ligero | Solo desarrollo (*fixtures* propios) |
| [OR-Tools](https://github.com/google/or-tools) | Optimización: CP-SAT, MIP y rutas | Apache-2.0 | C++ con *wheels* de Python (cp39–cp314) | v9.15, 2026-01-12; etiqueta v10.0-rc.1; *commits* diarios; 15k ★ | *Wheel* de 22–30 MB; solo CPU; sin red | **Adoptar** |
| [HiGHS / highspy](https://github.com/ERGO-Code/HiGHS) | Solver LP/MIP | MIT | C++ / Python | v1.16.1, 2026-12-02 | *Wheel* de ~3 MB | Alternativa ligera |
| [PuLP](https://github.com/coin-or/pulp) | Capa de modelado LP/MIP | MIT | Python | 4.3.1, 2026-11-19 | ~1 MB; necesita un solver | Alternativa |
| [Pyomo](https://github.com/Pyomo/pyomo) / [python-mip](https://github.com/coin-or/python-mip) | Modelado algebraico | BSD / EPL-2.0 | Python | 6.11.0 / v2.0.2 | Necesitan un solver | Innecesario para TripLune |

## 4. reverse-api-engineer en detalle

### 4.1 Qué es y qué ejecuta el usuario

Es una CLI (`reverse-api-engineer`, alias «rae») que convierte un sitio web en un cliente de API tipado.

- **Entrada:** el usuario da un objetivo («obtener todas las ofertas de empleo de Apple») y una URL.
- **Captura:** un navegador visita el sitio, guiado por el usuario o por un agente.
- **Generación:** el modelo configurado lee el tráfico y escribe un cliente en Python, JS, TS, Go, Java, C#, PHP,
  Ruby, C o PowerShell, junto con un README y un ejemplo de uso.
- **Instalación:** `uv tool install reverse-api-engineer`. El modo manual necesita además el extra `[manual]` y
  `playwright install chromium`.
- **Comandos:** una sesión de pantalla completa con los modos `manual`, `agent` y `engineer`, y subcomandos
  pensados para scripts: `agent -p … -u … --json-stream`, `list`, `show`, `engineer <run_id>` y
  `run <run_id> --file … [--auto-install]`.
- **Dónde guarda los resultados:**
  - la configuración, en `~/.reverse-api/config.json`;
  - las ejecuciones, en `~/.reverse-api/runs/` (HAR en `runs/har/<run_id>/recording.har` y clientes en
    `runs/scripts/<run_id>/`);
  - y, como `real_time_sync` está activado por defecto, también una copia en **`./scripts/<nombre>/` del
    directorio actual**. En TripLune ese directorio ya existe en la raíz del repositorio, así que se mezclarían.

### 4.2 Cómo captura el tráfico

| Modo / proveedor | Mecanismo | ¿HAR? | Observaciones |
|---|---|---|---|
| `agent` + `chrome-mcp` (**valor por defecto en configuraciones nuevas**) | `chrome-devtools-mcp@1.12.0` con `--autoConnect` al **Chrome real del usuario** (Chrome 146+ con depuración remota activada) | No: el agente lee las peticiones con `list_network_requests` y `get_network_request` | Usa todas las sesiones y cookies del usuario. El *prompt* le dice al agente: *«leverage existing auth from the user's browser sessions»*. Con `--headless` arranca un Chrome aparte, sin sesiones. Pasa `--no-usage-statistics`. |
| `agent` + `auto` | `rae-playwright-mcp@0.0.9`, una capa fina sobre Playwright MCP que añade `recordHar` (revisado: no encontré parches de ocultación) | Sí | No pasa `--isolated` ni `--allowed-origins`. El *prompt* lista `browser_run_code_unsafe`, que Playwright MCP documenta como «equivalente a RCE». |
| `agent` + `agent-browser` | CLI de Vercel invocada **desde Bash** por el agente (`network har start/stop`) | Sí | Si no está instalado, rae hace `npm install -g agent-browser@0.45.1` y, si falla, recurre a `npx -y`. |
| `manual` | Playwright para Python en el proceso local; el usuario navega y cierra el navegador | Sí, con cuerpos incrustados (`record_har_content="embed"`) | **Incluye evasión de detección** (§4.6.1). Copia el perfil de Chrome del usuario a un directorio temporal. |

No usa un proxy MITM. La captura se hace siempre con el registro HAR de Playwright o con la red de CDP.

### 4.3 Qué genera

- Un cliente (por ejemplo `api_client.py` con `requests.Session`), un `README.md` y un ejemplo. Las credenciales
  capturadas (cookies, *bearer tokens*, CSRF, claves) se guardan en `<scripts_dir>/.env`, junto con `.env.example`
  y un `.gitignore`.
- Los *prompts* piden al modelo que implemente la **reautenticación automática** si en el tráfico aparece un flujo
  de *login* o de renovación del token.
- Al terminar, `secret_scan.py` busca credenciales fuera de `.env`. En modo `--json`, la ejecución falla con
  `secret_in_output`.

### 4.4 Qué permisos usa al ejecutarse (verificado en el código)

- **Modo agente con el SDK de Claude:** `ClaudeAutoEngineer.permission_mode = "bypassPermissions"`. El agente
  interno usa todas las herramientas sin pedir aprobación.
- **Modo engineer:** usa `acceptEdits`, pero con un `can_use_tool` que **aprueba automáticamente cualquier
  herramienta**, Bash incluido (`engineer.py`, `_handle_tool_permission`: *«Auto-approve all other tools»*).
- **Codex:** el README dice que el agente corre *«without Codex's sandbox or approval prompts»*.
- **Aislamiento a medias:** `setting_sources=[]` impide que el `CLAUDE.md`, los *hooks* y los plugins del usuario
  dirijan al agente. Pero, por la misma razón, **tampoco se aplican las reglas de permisos ni las listas de
  denegación del usuario**.
- **Directorio de trabajo:** el agente interno trabaja en el directorio de ejecuciones y tiene:
  - las herramientas del navegador, incluidas `evaluate_script` y `browser_run_code_unsafe`;
  - Bash, Write, Edit, WebFetch y WebSearch (en el modo agent-browser, la lista es explícita).
- **Ejecuta lo que genera:** los *prompts* le ordenan probar el cliente generado (*«You have up to 5 attempts»*).
  O sea, **ejecuta automáticamente código escrito por el modelo**, aunque el README pida revisarlo antes.
- **Accesos de red:** el sitio objetivo, el proveedor del modelo (al que **se envía el contenido del HAR y de las
  páginas**) y el registro de npm (con versiones fijadas, lo cual está bien).

### 4.5 Qué implica instalarlo como *skill* (`npx skills add kalil0321/reverse-api-engineer`)

1. **El instalador:** `npx` descarga y ejecuta la CLI `skills` de Vercel Labs (MIT, Node ≥22.20). Esta copia
   `skills/reverse-api-engineer/` (un `SKILL.md` y tres archivos Markdown en `references/`, **sin scripts**) en
   `.claude/skills/` del proyecto, o en `~/.claude/skills/` con `-g`, y escribe `skills-lock.json`. Envía
   telemetría anónima con los identificadores del repositorio y del *skill*, salvo que se defina
   `DISABLE_TELEMETRY=1` o `DO_NOT_TRACK=1`.
2. **El *skill* en sí** solo contiene instrucciones. Su *frontmatter* tiene únicamente `name` y `description`, sin
   `allowed-tools`, así que **no aprueba ninguna herramienta de antemano**. Claude Code pedirá permiso para cada
   comando según la configuración del usuario. Las instrucciones llevan a Claude a:
   - comprobar la versión e instalar la CLI con `uv tool install`, preguntando antes;
   - lanzar en segundo plano `reverse-api-engineer agent … --json-stream > rae-run.ndjson`, dejando
     `rae-run.ndjson`, `rae-run.log` y `rae-run.pid` en el directorio actual;
   - leer el cliente generado y ejecutarlo con `run`;
   - y, con el acuerdo del usuario, editar `~/.reverse-api/config.json`, por ejemplo para cambiar a `chrome-mcp`,
     que usa su Chrome con sesión iniciada.
3. **Lo importante:** cuando el usuario aprueba el comando exterior, rae lanza **un segundo agente autónomo** con
   `bypassPermissions`, **fuera del sistema de permisos de Claude Code**. Ese agente:
   - tiene acceso a la *shell* con los privilegios del usuario;
   - recibe contenido web no fiable;
   - y, con `chrome-mcp`, puede actuar en el navegador real del usuario.

   Las reglas de denegación del proyecto no le afectan. El propio repositorio tiene abierta la petición #223
   (2026-12-20), que solicita un modo aislado y local, con perfil desechable, sin ejecución automática y con
   orígenes permitidos. A día de hoy ese modo **no existe**.

### 4.6 Riesgos

1. **Evasión de detección (incompatible con la política de TripLune).**
   - `browser.py` (modo manual) inyecta `STEALTH_JS`, comentado como *«bypasses common detection methods»*:
     - oculta `navigator.webdriver`;
     - falsea los *plugins*, el *vendor* y el *renderer* de WebGL, `hardwareConcurrency` y `deviceMemory`;
     - borra las variables `cdc_` de ChromeDriver y fuerza los *shadow roots* cerrados a abiertos.
   - Además, aplica `playwright-stealth`, rota los User-Agent, lanza Chrome con
     `--disable-blink-features=AutomationControlled` y elimina `--enable-automation`.
   - Los *prompts* de generación indican que, si el sitio bloquea al cliente:
     - en Python se use `httpcloak` para *«cloak your HTTP fingerprint (TLS, HTTP/2, header order)»*;
     - en JS/TS, `wreq-js`, que *«impersonates a real browser's fingerprint»*;
     - en C, `libcurl-impersonate`.
   - El `SKILL.md` dice *«Do not try to bypass»* sobre CAPTCHAs y 2FA, pero **el código y los *prompts* sí
     suplantan huellas** cuando hay bloqueo.
2. **De la inyección de *prompts* a la ejecución de código.** El contenido de las páginas y de los cuerpos del HAR
   entra en el contexto de un agente que tiene Bash, no pasa por comprobaciones de permisos y dispone de
   herramientas equivalentes a RCE. Playwright MCP declara: *«not a security boundary»*.
3. **Exposición de credenciales y datos personales.**
   - El HAR guarda en claro cookies, cabeceras de autenticación y cuerpos de respuesta.
   - El modelo lo lee, de modo que todo eso **sale hacia el proveedor del LLM**.
   - Con `chrome-mcp`, el agente ve todas las sesiones del Chrome personal (correo, banca…).
   - El `.env` con las cookies capturadas se copia a `./scripts/` del directorio actual. El `.gitignore` raíz de
     TripLune ignora `.env`, pero la copia queda dentro del árbol de trabajo.
   - Los clientes «con reautenticación automática» convierten la sesión de una persona en una credencial de
     servicio.
4. **Cadena de suministro.** Hay instalaciones globales con `npm install -g`, varias descargas con `npx`, y
   `run --auto-install` instala dependencias elegidas por el modelo, con riesgo de *typosquatting*.
5. **Legalidad y fragilidad.** Los clientes generados atacan endpoints privados sin contrato. Pueden cambiar en
   cualquier momento, cada regeneración produce código distinto (el LLM no es determinista) y no hay versionado.
   La incidencia #172 del repositorio pide precisamente cómo saltarse la negativa del modelo a violar los términos
   de LinkedIn.

Puntos a favor: es activo y tiene MIT, versiones fijadas, `--dry-run`, salida JSON, escáner de secretos y aislamiento
de la configuración del usuario.

### 4.7 Cuándo es legítimo usarlo

Solo se cumplen todas las condiciones en casos como estos:

- **Sistemas propios** de TripLune (su web o su backend), por ejemplo para documentar o probar un flujo.
- **Un socio que autoriza por escrito** el acceso automatizado a su web y no tiene API documentada, como un pequeño
  operador local. Aun así, primero se le piden documentación o un *feed*.
- **Servicios de datos abiertos** cuya licencia permita la reutilización automatizada pero que estén mal
  documentados. Se prefiere siempre su GTFS, su API o su *feed* oficial.
- **Entornos *sandbox*** de proveedores con los que ya hay cuenta y cuyos términos lo permiten, para entender un
  flujo. En la práctica, su OpenAPI o su SDK oficial son mejores.

Nunca para OTAs, aerolíneas, metabuscadores, sitios con *login*, anti-bot o términos que lo prohíban, ni con cuentas
reales de usuarios.

### 4.8 ¿Puede reducir el mantenimiento de las integraciones?

**En producción, no.** El mantenimiento de las integraciones de TripLune se concentra en tres puntos:

- los cambios de contrato o de API de cada proveedor;
- la traducción a los modelos normalizados de TripLune (ofertas, evidencias, reservas);
- las pruebas.

rae solo acelera el primer borrador de un cliente para una API **no documentada**, que es precisamente la parte que
TripLune no debe hacer. Además, sustituye un adaptador determinista y revisado por código regenerable no
determinista.

Para los proveedores reales (Duffel, LiteAPI, Viator con su OpenAPI 3.0.2, Ignav, Transitous, Xotelo), lo que de
verdad reduce el mantenimiento es esto:

1. Generar modelos o clientes a partir de su OpenAPI oficial, con una herramienta todavía no evaluada aquí, como
   `datamodel-code-generator`, y mantener la lógica en `backend/app/providers/*`.
2. Hacer pruebas de contrato con respuestas reales grabadas desde el *sandbox* (ya existen con `respx`).
3. Ejecutar cada noche las pruebas en vivo (`make test-live`) para detectar desviaciones.
4. Añadir alertas cuando cambie el esquema de una respuesta.

Utilidad marginal en desarrollo: explorar un sitio con permiso y producir un primer HAR, que luego se reescribe a
mano. Para eso también sirven Playwright (`record_har_path`), Playwright MCP o mitmproxy, sin un segundo agente sin
permisos.

### 4.9 Protocolo si se usa en desarrollo

1. Debe existir una entrada aprobada en el registro de sitios (§7.1), con la evidencia del permiso.
2. Se trabaja en una VM o un contenedor desechable, sin acceso a `~/.ssh`, al llavero, al repositorio de TripLune
   ni al perfil de Chrome. Se usa `RAE_HOME` apuntando a un directorio temporal y `-o <scratch>`.
3. Solo `agent_provider: "auto"` y `--headless`. **Prohibidos `chrome-mcp` (Chrome real) y el modo `manual`
   (código de evasión).** Nunca se inicia sesión con cuentas reales.
4. `real_time_sync: false` y nunca se ejecuta desde la raíz del repositorio.
5. Se añade al objetivo: «usa solo `requests`/`httpx` sin suplantación; si te bloquean, detente e informa».
6. **Se rechaza** cualquier cliente que importe `httpcloak`, `wreq-js`, `curl_cffi`, `*-impersonate` o
   `*-stealth`.
7. Se revisa el código antes de ejecutarlo, y sin `--auto-install`.
8. Se borra el HAR y el `.env` al terminar. Nunca se adjuntan a incidencias ni se suben al repositorio.
9. El código generado nunca se importa tal cual: se reescribe como adaptador en `backend/app/providers/`, con
   pruebas y siguiendo el estilo de `base.py`.

## 5. Evaluación del resto de herramientas

**Playwright (Python).**
- Es la base correcta para la automatización legítima: determinista, sin LLM, con API asíncrona compatible con
  FastAPI y arq, y con contextos efímeros, registro HAR, `route()` para bloquear dominios, trazas e informes en PDF.
- Riesgos:
  - el navegador procesa contenido hostil, así que debe ejecutarse **con el sandbox de Chromium activado**, como
    usuario sin privilegios y en un contenedor;
  - se necesita control de salida de red a nivel de red, no solo dentro del navegador.
- Memoria por navegador concurrente: estimación de cientos de MB, a medir. La imagen con navegadores pesa más de
  1 GB.
- Ya está como extra en `pyproject.toml` (`playwright>=1.49`). Conviene fijar una versión menor (`==1.66.*`) y usar
  la imagen Docker oficial de la misma versión.

**Playwright MCP / Chrome DevTools MCP.**
- Son útiles para que un desarrollador explore con Claude Code un sitio permitido o depure páginas propias.
- No sirven en producción:
  - Playwright MCP se declara *«not a security boundary»*;
  - `--allowed-origins` *«does not serve as a security boundary»*;
  - `browser_run_code_unsafe` es equivalente a RCE;
  - Chrome DevTools MCP expone el navegador entero y **envía estadísticas de uso a Google por defecto** (se
    desactiva con `--no-usage-statistics`).
- Siempre con `--isolated` y sin perfil personal.

**browser-use.**
- Se presenta como *«stealth browser infrastructure for AI agents»*. Su demo dice *«handle the CAPTCHA»*, y la nube ofrece
  *stealth*, resolución de CAPTCHAs y proxies residenciales.
- En la librería, el modelo escribe Python que se ejecuta en un REPL contra CDP: es ejecución de código generado
  por el modelo, sin aislamiento.
- `allowed_domains` es *«a guard for an aligned model, not a sandbox»*, según su README, y tuvo el CVE-2025-47241
  (salto del filtro mediante el usuario de autenticación HTTP).
- Por defecto envía telemetría y usa su nube.
- Decisión: **rechazar**.

**Stagehand.**
- Tiene buen diseño para flujos con LLM: `observe()` devuelve selectores reales, de modo que las credenciales no
  pasan por el modelo, y `extract()` valida contra un esquema.
- Puede usarse en local con un Chrome propio y la clave de un modelo propio.
- Las funciones de Browserbase *Verified mode* y proxies residenciales son de identidad y evasión, y quedan
  prohibidas. La caché y el *Model Gateway* envían datos a Browserbase.
- Cada `act` o `extract` tiene coste de LLM y no es determinista.
- Decisión: **evaluar más adelante**, solo si los guiones Playwright deterministas de un socio permitido se rompen
  a menudo, y siempre en modo local.

**agent-browser.**
- CLI de Rust de calidad, con instantáneas por referencias, sesiones aisladas, *vault* de credenciales, listas de
  dominios permitidos y políticas de acción (según su documentación de seguridad).
- Se maneja desde la *shell* y no tiene API de Python, así que no encaja en el backend.
- Decisión: **útil en desarrollo** (Claude Code, QA de páginas propias).
- No se deben usar sus proveedores de nube ni motores alternativos sin revisión.

**MarkItDown.**
- Ligero, con licencia MIT y Python 3.12; encaja con `services/importer.py`.
- Advertencias de su README:
  - realiza E/S con los privilegios del proceso;
  - hay que usar la función de conversión más estrecha (`convert_stream()`), porque `convert()` acepta URIs
    remotas y abre la puerta al SSRF;
  - los *plugins* están desactivados por defecto;
  - la descripción de imágenes y la transcripción usan servicios web;
  - los límites de recursos corren a cargo de quien lo llama.
- No tiene conversor de `.eml`: TripLune mantiene el paquete `email` de la biblioteca estándar, como ya hace.
- No hay avisos de seguridad publicados en GitHub.

**Docling.**
- Es superior en PDFs complejos o escaneados, maquetación y tablas, y admite EML, MSG e ICS.
- Los modelos locales necesitan torch.
- Tiene 43 avisos de seguridad publicados (6 altos), varios de noviembre de 2026. Por ejemplo, su CLI carga un `.env` del directorio actual,
  y su renderizado HTML con Playwright no era seguro. Esto muestra tanto una respuesta activa como una superficie de
  ataque grande.
- Decisión: si se adopta, en un worker aparte. Hoy, iOS ya hace OCR con Vision.

**marker.** El código es Apache-2.0, pero los pesos solo son gratuitos para empresas con menos de 5 M$ de
financiación o ingresos. Se rechaza por esa carga de licencia.

**crawl4ai.**
- Tiene buenas ideas, como los esquemas CSS/XPath sin LLM y la generación de esquemas.
- Pero anuncia un *stealth mode*, un adaptador *undetected-browser* y rotación de proxies.
- Tiene 36 avisos de seguridad publicados (5 críticos y 13 altos), muchos en su servidor Docker: SSRF, fuga de
  variables de entorno, escritura de archivos.
- Decisión: **no como dependencia**; el worker de Playwright con extruct y trafilatura cubre lo necesario.

**Firecrawl.**
- Licencia AGPL-3.0 en el servidor, delicada para un backend propietario (`license = "Proprietary"`).
- Firecrawl Local recurre **por defecto** a Firecrawl Cloud cuando una página no carga en local, con lo que envía
  URLs a un tercero.
- Respeta `robots.txt` por defecto, y eso es positivo.
- Decisión: **rechazar**.

**Skyvern.** Licencia AGPL-3.0, y su nube incluye *«anti-bot detection mechanisms, proxy network, and CAPTCHA
solvers»*. Se **rechaza**.

**Steel browser.** Incluye *«stealth plugins and fingerprint management»*. Se **rechaza**.

**ScrapeGraphAI / Jina Reader.**
- Sus servicios gestionados incluyen anti-bot y proxies; el README de ScrapeGraphAI anuncia incluso descuentos en
  proxies residenciales.
- El servicio alojado de Jina Reader rota IPs residenciales y *«handles common anti-bot challenges»*.
- Decisión: **rechazar**.

**Lightpanda.**
- Es un navegador ligero compatible con CDP y con `--obey-robots`.
- Tiene licencia AGPL y una cobertura de APIs web inferior a Chromium.
- Decisión: seguirlo como opción para abaratar el renderizado de páginas permitidas, previa revisión legal de usarlo
  como proceso separado sin modificar.

**trafilatura / extruct.**
- trafilatura: texto principal y metadatos sin navegador.
- extruct: datos schema.org (JSON-LD, microdatos, RDFa); su última *release* es de 2024.
- El importador ya analiza JSON-LD por su cuenta: extruct solo se añade si hacen falta microdatos o RDFa.

**mitmproxy.** Sirve para grabar el tráfico de **nuestra** app iOS o de *sandboxes* contratados y convertirlo en
*fixtures* de `respx`. Solo en desarrollo.

**WebMCP.** Lo citan agent-browser y Stagehand: es un mecanismo en el que **el sitio decide** exponer herramientas a
los agentes. Encaja con la postura de TripLune; conviene seguirlo.

## 6. Lista negra explícita (prohibida en TripLune)

`playwright-stealth`, `puppeteer-extra-plugin-stealth`, `undetected-chromedriver`, `nodriver`, `camoufox`,
`httpcloak`, `curl_cffi` (su función es la suplantación TLS), `wreq` y `wreq-js`, `libcurl-impersonate` y
`curl-impersonate`, `tls-client`, los servicios de resolución de CAPTCHAs (2Captcha, CapSolver, Anti-Captcha…), las
redes de proxies residenciales, los modos *stealth*, *verified* o *anti-bot* de browser-use Cloud, Browserbase,
Skyvern Cloud, Steel, Jina Reader y ScrapeGraphAI, y las opciones *stealth* o *undetected* de crawl4ai.

Control verificable propuesto:
- Una prueba en CI que falle si alguno de estos paquetes aparece en `backend/uv.lock`.
- La misma prueba, o un `grep`, que falle si aparecen en `backend/` las cadenas `AutomationControlled`,
  `navigator.webdriver` o `add_init_script(` con sobrescrituras de `navigator`.

## 7. Recomendación

### 7.1 Adoptar ahora (y cómo)

**A. Workers de navegador aislados con Playwright, solo para sitios permitidos.**

1. **Registro de políticas en código** (`backend/app/browser/policy.py`, por ejemplo). Sin una entrada, el sitio no
   se automatiza:

   ```python
   @dataclass(frozen=True)
   class SitePolicy:
       site_id: str                      # "renfe_open_data", "partner_x"
       hosts: frozenset[str]             # exact hostnames, no wildcards
       basis: Literal["public_api", "open_licence", "written_permission", "own_property"]
       terms_url: str
       reviewed_on: date
       reviewed_by: str
       purposes: frozenset[str]          # "read_prices", "read_schedule"...
       max_rps: float = 0.2              # well below any published limit
       obey_robots: bool = True
       allows_login: bool = False        # by default, never with accounts
   ```

2. **Proceso separado.** Una cola arq `browser` y una imagen Docker `browser-worker` con Playwright, que no corre en
   el proceso de la API. Condiciones:
   - usuario sin privilegios y sandbox de Chromium activo (nunca `--no-sandbox`);
   - límites de CPU, memoria y tiempo, y un contexto **efímero** por tarea, sin perfil persistente ni credenciales
     de usuarios.
3. **Salida de red restringida a nivel de red**, con un proxy de salida o un *firewall* limitado a los `hosts` de la
   política. Además, `page.route()` aborta todo lo demás. Se bloquean IPs privadas y metadatos de la nube (SSRF).
4. **Identificación honesta.** User-Agent del tipo `TripLuneBot/1.0 (+https://…/bot)`, lectura de `robots.txt` y
   límite de tasa por sitio en Redis.
5. **Parada ante cualquier desafío.** Si aparece un CAPTCHA, un *login*, un 403/429 o una página de desafío, el
   worker se detiene, marca la tarea como `needs_user` y ofrece en iOS «Ver precios en vivo» (navegador integrado,
   el usuario presente). Nunca reintenta con otra identidad.
6. **Extracción determinista primero.** El orden es: JSON-LD y microdatos (extruct o el parser actual), selectores
   CSS fijados por sitio y trafilatura para el texto.
   - Un LLM solo se usa con un esquema estricto, con valores verificados contra la fuente.
   - El texto de la página se le pasa marcado como datos no fiables.
   - El agente **nunca** recibe una herramienta para «navegar a cualquier URL»: solo
     `fetch_allowed(site_id, purpose, params)`.
7. **Evidencias para `PRICE_VERIFICATION`.** Se guardan la URL, la hora, el hash del HTML, una captura de pantalla
   y los campos extraídos, con `verification="observed_automated"`. La oferta se vuelve a comprobar antes de pagar.
8. **Pruebas.** Páginas sintéticas locales (como las de `capture.py`) en CI, más una prueba de que se bloquean los
   dominios fuera de la política y de que la ejecución se detiene ante un desafío.

**B. MarkItDown para importar confirmaciones.**

- Dependencia `markitdown[pdf,docx,outlook]==0.1.*` (de momento, sin `[all]`).
- Recorrido de un correo `.eml`:
  1. el paquete estándar `email` separa sus partes;
  2. en el HTML se busca primero JSON-LD schema.org (ya implementado);
  3. los adjuntos PDF, DOCX, MSG o XLSX pasan por `MarkItDown(enable_plugins=False).convert_stream(...)`, **sin
     `llm_client`** y nunca con `convert()` sobre URIs;
  4. el Markdown resultante, que conserva las tablas mejor que `pypdf`, alimenta las reglas actuales y, después, la
     pasada LLM validada.
- La conversión se ejecuta en un subproceso con límite de tiempo y de memoria (`resource.setrlimit`) y con límite de
  tamaño de entrada. `pypdf` se mantiene como alternativa.
- Para `.ics` y `.pkpass` (ZIP con `pass.json`), son preferibles analizadores específicos y pequeños.

**C. Optimización de combinaciones con OR-Tools CP-SAT.**

- Instalación como extra opcional: `optimizer = ["ortools>=9.15,<10"]`. El *wheel* pesa unos 22–30 MB, solo usa
  CPU y no necesita red.
- Interfaz `TripOptimizer` en `backend/app/services/optimizer.py`, con dos implementaciones:
  1. `CpSatOptimizer`;
  2. `GreedyOptimizer` en Python puro (frontera de Pareto entre vuelo y hotel más una mochila por programación
     dinámica para las actividades), que se usa como alternativa si `ortools` no está o se agota el tiempo, y como
     referencia en las pruebas.
- Modelo, en forma de esquema:
  - Booleanos: `x_f` por cada opción de vuelo de ida y de vuelta, `y_h,s` por hotel y tramo de noches, `z_a` por
    actividad.
  - Restricciones: exactamente una opción por tramo (`AddExactlyOne`); Σ precio ≤ presupuesto; llegada del vuelo +
    traslado ≤ inicio de la actividad o *check-in*.
  - Actividades: variables de intervalo opcionales dentro de su horario de apertura (`opening_hours.py`), con
    `AddNoOverlap` por día y tiempos de desplazamiento entre zonas (desde `routing.py`) como separaciones mínimas.
  - Ritmo: máximo de actividades por día según `pace`.
  - Objetivo: maximizar Σ puntuación de preferencia (`scoring.py`) − λ·precio − μ·horas de viaje.
- Parámetros: `max_time_in_seconds=2`, `num_workers=1` y semilla fija, para que el resultado sea reproducible y
  explicable. Se devuelven las tres mejores soluciones, con las restricciones activas, para explicar en la app «por
  qué esta combinación».
- Más adelante, el *routing* de OR-Tools con ventanas temporales puede sustituir a la heurística de
  `itinerary.optimize_order`.
- Si se prefiere no depender de OR-Tools, la alternativa más ligera es `highspy` (MIT, ~3 MB). Los intervalos y
  el «no solapamiento» se modelan entonces a mano con *big-M*, que es más frágil.

### 7.2 Solo en desarrollo

- **reverse-api-engineer:** solo con el protocolo de la §4.9 y solo para los casos de la §4.7. Fuera del
  repositorio, nunca en CI ni en producción.
- **Playwright MCP y Chrome DevTools MCP** (con `--isolated` y `--no-usage-statistics`) y **agent-browser:** para
  explorar sitios permitidos y páginas propias con Claude Code, y para escribir pruebas E2E.
- **Playwright codegen y su visor de trazas**, y **mitmproxy:** para grabar el tráfico de la app propia o de
  *sandboxes* contratados y convertirlo en *fixtures*.

### 7.3 Evaluar más adelante

- **Docling**, si MarkItDown falla en PDFs reales de aerolíneas u hoteles: medir antes con un corpus de
  confirmaciones anonimizadas.
- **Stagehand** en modo local, solo para flujos de socios permitidos cuyos selectores cambien a menudo.
- **Lightpanda**, si el coste de memoria del worker resulta relevante (requiere revisión de la AGPL).
- **WebMCP**, para sitios que expongan herramientas por voluntad propia.

### 7.4 Rechazar

browser-use (librería y nube), Skyvern, Firecrawl (autoalojado o en la nube), crawl4ai como dependencia,
ScrapeGraphAI, Jina Reader alojado, Steel, marker (sin licencia comercial) y todo lo de la §6.

## 8. Fuentes consultadas (2026-12-21)

- Repositorios, *releases* y avisos de seguridad en GitHub (enlazados en la tabla de la §3), leídos con `gh api`.
- Código de reverse-api-engineer en `main` (v0.18.0): `src/reverse_api/{browser,engineer,auto_engineer,agent_mode,agent_browser,chrome_mcp,config,sync,secret_scan,base_engineer}.py`,
  `src/reverse_api/prompts/**`, `skills/reverse-api-engineer/**`, `pyproject.toml`, `CHANGELOG.md`, y las
  incidencias [#172](https://github.com/kalil0321/reverse-api-engineer/issues/172) y
  [#223](https://github.com/kalil0321/reverse-api-engineer/issues/223).
- [rae-playwright-mcp](https://github.com/kalil0321/rae-playwright-mcp) (`har.js`, `cli.js`) y su ficha en el
  registro de npm.
- CLI `skills`: [vercel-labs/skills](https://github.com/vercel-labs/skills) (README, `docs/agents.md` y
  `docs/troubleshooting.md`, sección de telemetría).
- Secciones de seguridad de Playwright MCP y Chrome DevTools MCP y «Security Considerations» de MarkItDown (en sus
  README).
- Metadatos de PyPI: `ortools`, `highspy`, `pulp`, `markitdown`, `docling`, `browser-use`, `crawl4ai`, `playwright`,
  `stagehand`, `extruct` y `trafilatura`.
- Caso Ryanair v. Booking.com:
  [veredicto (Bloomberg Law)](https://news.bloomberglaw.com/litigation/ryanair-wins-jury-verdict-in-scraping-case-against-booking-com),
  [anulación en 2025 (Bloomberg Law)](https://news.bloomberglaw.com/litigation/booking-com-wins-reversal-of-verdict-for-ryanair-scraping-case)
  y [análisis (Eric Goldman)](https://blog.ericgoldman.org/archives/2025/03/court-overturns-a-bad-jury-verdict-against-scraping-ryanair-v-booking-guest-blog-post.htm).
- TJUE C-30/14, *Ryanair v PR Aviation* (2015): cita de memoria, no releída en esta sesión.
