# Investigación de competidores: TripLune

**Fecha de la investigación:** 29 de noviembre de 2026
**Alcance:** 14 apps de viaje (planificadores, compañeros de viaje con IA, seguimiento de vuelos y mercados de actividades) analizadas para diseñar TripLune, un compañero de viaje nativo de iOS con IA.

---

## 1. Método

**Fuentes consultadas (29-nov-2026):**

- **Fichas de la App Store de EE. UU.**: valoración, descripción, compras integradas, notas de la última versión y reseñas visibles de cada app.
- **Webs oficiales y notas de prensa**: Polarsteps, Tripsy, Wanderlog, Stippl, Layla, Google, FTC, Sabre, Tripadvisor/Viator y Hopper HTS.
- **Prensa especializada de 2025–2026**: 9to5Mac, Skift, Afar, Droid-Life, Euronews, DutchNews y otras.
- **Reseñas de usuarios**: Trustpilot y BBB.
- **Encuestas de 2026 sobre la confianza en la IA para viajar**: Greetwell/Stacker, Global Rescue y Cornell.

**Advertencias:**

- **No he probado las apps.** Todo procede de fuentes públicas. Lo que no pude comprobar está marcado como *(no verificado)*.
- **Reseñas de la App Store poco representativas.** La App Store solo muestra unas pocas reseñas destacadas, a menudo de 2019–2024. Por eso las quejas recientes vienen sobre todo de Trustpilot, BBB y la prensa.
- **Trustpilot tiene sesgo negativo.** Las muestras son pequeñas y suelen ser perfiles sin reclamar. Por ejemplo, Wanderlog tiene 4,9★ en la App Store y 2,0 en Trustpilot con solo 53 reseñas.
- **Reddit apenas aparece.** Las búsquedas no devolvieron hilos de Reddit utilizables, así que ese canal está infrarrepresentado. Las alusiones a Reddit proceden de resúmenes de terceros y lo indico en cada caso.
- **Precios.** Son los de la App Store de EE. UU. y cambian según el país y las promociones.
- **Fuentes de competidores.** Algunas comparativas las publican rivales (el blog de Stippl, Pilot, MonkeyTravel). No las he usado para afirmar nada sobre otras apps.
- **Fechas de versión relativas.** La App Store da fechas del tipo "hace 5 días", contadas desde el 29-nov-2026.

---

## 2. Fichas por app

### 2.1 Wanderlog
- **Funciones:**
  - Itinerario y mapa en una sola vista, con colaboración en tiempo real ("live syncing and collaborative editing") ([web](https://wanderlog.com)).
  - Presupuesto con división de gastos.
  - Importación de reservas reenviando correos o conectando Gmail.
  - Optimizador de rutas, acceso sin conexión ("automatically stored offline"), checklists, diario de viaje y guías ([App Store](https://apps.apple.com/us/app/wanderlog-travel-planner/id1476732439)).
  - La versión 2.230 añade "Import from anywhere": crea un itinerario a partir de un enlace o un reel.
  - La web incluye un "AI assistant". Sus límites y qué parte es de pago no están verificados.
- **Patrones UX:** pantalla dividida itinerario/mapa, arrastrar y soltar en el mapa, añadir lugares desde guías "con 1 clic".
- **Monetización:** freemium con Pro. La App Store lista planes anuales de 31,99 a 59,99 $ y mensuales de 5,99 y 16,99 $. Con Pro se puede exportar a Google Maps y vincular Gmail.
- **Fortalezas:** el mejor híbrido mapa más lista, y planificación en grupo con gastos compartidos. Tiene 4,9★ con 37 000 valoraciones.
- **Quejas (Trustpilot 2025–2026, [enlace](https://www.trustpilot.com/review/wanderlog.com)):**
  - Muro de pago y prueba gratuita que acaba en un cargo anual ("Cannot plan trip unless you sign up", ene-2026; cargo de un año, abr-2026).
  - Reservas reenviadas que no aparecen y provocan duplicados (jul-2026).
  - La app es lenta e inestable (may-2026).
  - Datos erróneos: museos marcados como gratuitos que cobran entrada (ago-2026) y la ubicación equivocada de un lugar de boda (ene-2026).

### 2.2 Tripsy
- **Funciones:**
  - Itinerario por días con vuelos, hoteles y actividades, y sincronización con el calendario.
  - Invitados con permisos por persona; cada invitado puede añadir sus propios gastos. Gastos en varias divisas.
  - Almacén de documentos, alertas de vuelo (retrasos, puerta, equipaje) y app para Mac y Apple Watch ([web](https://tripsy.app)).
  - **3.9 (ago-2026):** Smart Routes con aviso de "Tight Timing" cuando el desplazamiento pone en riesgo el siguiente plan, constructor de rutas multiparada con medio de transporte por tramo, colchón de llegada y tipos de actividad "Transfer" y "Subway" ([AlternativeTo](https://alternativeto.net/news/2026/8/tripsy-3-9-adds-smart-routes-multi-stop-travel-planning-saved-addresses-and-timing-alerts/)).
  - **3.10 (sep-2026):**
    - Smart Import convierte PDF, correos, capturas, posts de Instagram/TikTok y listas de Google/Apple Maps en reservas. El usuario elige qué añadir.
    - Smart Insights usa los Foundation Models de Apple en el dispositivo para extraer equipaje permitido, desayuno, parking, condiciones de cancelación y costes.
    - Widget extragrande de iOS 27 ([9to5Mac](https://9to5mac.com/2026/09/16/tripsys-ios-27-update-includes-smarter-imports-on-device-ai-insights-more/)).
  - **MCP y CLI (may-2026):** se puede editar el viaje desde ChatGPT, Claude u otros clientes MCP ([AlternativeTo](https://alternativeto.net/news/2026/5/tripsy-adds-mcp-integration-and-cli-support-for-ai-powered-travel-planning-and-organization/)).
  - Siri y Apple Intelligence: se le puede preguntar por la próxima actividad o el próximo vuelo ([App Store](https://apps.apple.com/us/app/-/id1429967544)).
  - Live Activities: no encontré confirmación.
- **Patrones UX:** adoptó Liquid Glass el mismo día que salió iOS 26, con barra de herramientas rediseñada ([MacMagazine](https://macmagazine.com.br/post/2025/09/15/liquid-glass-chega-ao-app-tripsy-com-o-lancamento-da-sua-versao-3-6/)). Mapa inmersivo y resumen anual "Tripsy Book".
- **Monetización:** Pro por 39,99 $/año y vitalicio por 149,99 $ en la App Store (9to5Mac cita 199 $).
- **Fortalezas:** la app más "nativa Apple" del grupo. IA en el dispositivo con un uso práctico (leer la letra pequeña), no un chat genérico. Tiene 4,7★.
- **Quejas (App Store):** reservas de hotel que no se importan del correo, escalas que aparecen como vuelos separados (ago-2025), versión gratuita limitada y exportación difícil.

### 2.3 Mindtrip
- **Funciones:**
  - Asistente por texto o voz (8 idiomas en la última versión).
  - Mapa interactivo con distancias, colecciones guardadas desde vídeos, artículos o pines de Google Maps, y "agents" configurables que vigilan cosas como nuevos restaurantes o eventos.
  - Seguimiento de precios de vuelos y hoteles con alertas de nueva reserva, y consejos proactivos durante el viaje ([App Store](https://apps.apple.com/app/id6503107567)).
  - **Mindtrip Flights (6-may-2026):** reserva conversacional con checkout dentro del chat, sobre Sabre y PayPal ([Sabre](https://investors.sabre.com/node/19876), [Skift](https://skift.com/2026/05/06/sabre-mindtrip-paypal-launch-agentic-ai-travel-booking/)).
  - **Mindtrip Stays (16-jul-2026):** búsqueda de hotel conversacional con alertas de bajada de precio y una explicación de por qué un hotel encaja o no ([Hotel Management Network](https://www.hotelmanagement-network.com/newsletters/mindtrip-launches-ai-based-mindtrip-stays-for-hotel-search)).
  - Chat de grupo con @Mindtrip desde 2024 ([PhocusWire](https://www.phocuswire.com/mindtrip-secures-12m-funding-launches-group-chat)).
- **Patrones UX:** el chat a la izquierda y los detalles o el mapa a la derecha. El itinerario se actualiza a medida que eliges y se puede ver como calendario o imprimir ([Afar, act. may-2025](https://www.afar.com/magazine/we-tested-ai-travel-planning-apps-here-are-the-3-that-actually-worked)).
- **Monetización:** la app aparece como gratuita. Ingresa por reservas a través de socios: Expedia/Hotels.com para hoteles y Viator para actividades, según [Datastudios](https://www.datastudios.org/post/mindtrip-ai-travel-planning-in-chat-booking-and-pricing). Esto último no está verificado con una fuente primaria.
- **Fortalezas:** es el planificar-y-reservar más completo. Afar lo llamó "the most sophisticated AI plan-and-book tool". Tiene 4,7★ con 891 valoraciones.
- **Quejas:**
  - Afar comprobó que dio las fechas del viaje por pasadas y que no cumplía dos restricciones a la vez (céntrico y por menos de 300 $).
  - Una reseña de la App Store habla de respuestas lentas o fallidas, filtros que se reinician, tener que reintroducir la ubicación y una sola ciudad de destino.
  - Datastudios aconseja tratar sus precios como una "planning estimate".

### 2.4 Layla
- **Funciones:**
  - Agente de viajes por chat que reserva vuelos, hoteles, actividades y coches dentro de la app.
  - Dictado y mapa de destinos.
  - Admite imágenes y PDF para enriquecer el viaje y permite reservar una llamada con un asesor ([App Store](https://apps.apple.com/app/id6758730467)).
  - La web actual vende viajes con precio por persona ("Flights are not included") y "advisors" humanos por WhatsApp sin coste ([layla.ai](https://layla.ai)).
- **Contexto:** Expedia Group la compró el 31-jul-2026. Seguirá funcionando como producto propio ([Skift](https://skift.com/2026/07/31/expedia-acquired-ai-trip-planner-layla-exclusive/)). La ficha antigua de la App Store (id6447275100) devuelve un 404.
- **Monetización:** 9,99 $/mes o 49,99 $/año, más los márgenes de las reservas.
- **Fortalezas:** combina la IA con humanos que revisan antes de cobrar, algo que los usuarios elogian en Trustpilot (4,3).
- **Quejas:**
  - "The AI frequently forgets earlier instructions" (sep-2026).
  - Semanas entre el pago y la recepción de los bonos (jun–jul-2026) ([Trustpilot](https://www.trustpilot.com/review/layla.ai)).
  - En la App Store: hoteles reservados que desaparecen del plan y hoteles que se añaden sin haberlos reservado.

### 2.5 Polarsteps
- **Funciones:**
  - Seguimiento automático de la ruta, pasos con fotos e historias, y estadísticas.
  - Trip Reels (vídeo automático) y libro de viaje impreso.
  - Planificador con IA y Travel DNA ([App Store](https://apps.apple.com/us/app/polarsteps/id947925763)).
  - Las confirmaciones de alojamiento se reenvían a un correo del plan ([Polarsteps](https://news.polarsteps.com/releases/planning-update-2025)).
  - **Versión de verano de 2026:**
    - Globo de descubrimiento "powered by real trips, not algorithms".
    - Planificación en la web y búsqueda de vuelos.
    - Timeline rediseñado con más espacio para las fotos.
    - Control de si la ubicación en vivo es visible o de compartir la ruta solo hasta el último paso.
    - Reels con sobrevuelos del mapa sobre el relieve real ([release](https://www.polarsteps.com/summer-release)).
- **Monetización:** la app es gratuita. Plus (mapas 3D, estilos, datos de desnivel) cuesta 9,99 $/mes o entre 34,99 y 44,99 $/año en EE. UU. También vende libros impresos.
- **Fortalezas:** la mejor experiencia de "revivir el viaje". Tiene 4,9★ y 23 millones de usuarios.
- **Quejas y riesgos:**
  - **Privacidad.** En sep-2026, Follow the Money informó de que se podía acceder a 230 millones de fotos y vídeos y a 1000 millones de puntos GPS. Se podían inferir domicilios a partir de los metadatos de las fotos y de dónde volvía el usuario cada noche ([DutchNews](https://www.dutchnews.nl/2026/09/amsterdam-travel-app-leaked-users-personal-data-for-months/)).
  - Polarsteps niega que fuera una brecha. Aun así, caducó todos los enlaces secretos, obliga a aprobar a cada seguidor y quitó la ubicación de las fotos de la API ([comunicado](https://www.polarsteps.com/comment-follow-the-money)).
  - Reseñas en la App Store sobre pasos que se saltan tramos y viajes que no sincronizan hasta volver a casa (2023).

### 2.6 Stippl
- **Funciones:**
  - Ruta multipaís con transporte entre paradas y planificador por horas con vista de calendario.
  - Presupuesto con división de cuentas ("works out who owes what").
  - Diario, reels automáticos y fotolibro, lista de equipaje, eSIM en más de 190 países, mapa para rascar.
  - Reservas de alojamiento, tours y trenes a través de socios (Booking.com, GetYourGuide, 12Go).
  - Sin conexión solo en lectura ([web](https://www.stippl.io), [App Store](https://apps.apple.com/us/app/id6443617088)).
  - La versión 3.1.16 importa enlaces de Instagram, TikTok y Google Maps.
- **Monetización:** Pro (IA ilimitada; la versión gratuita da 2 viajes con IA), comisiones de reservas, eSIM y fotolibros.
- **Fortalezas:** cubre todo el ciclo (planear, viajar, recordar) a buen precio. Tiene 4,6★ con 491 valoraciones.
- **Quejas (App Store):**
  - Vuelos nocturnos o con escala larga mal importados y fechas que se guardan en el día equivocado (jul).
  - Cierres inesperados y sincronización entre iPhone y iPad.
  - No permite representar una travesía marítima de dos días.

### 2.7 Flighty
- **Funciones:**
  - Seguimiento de vuelos con alertas que dice que llegan "2–90 minutes faster than airline apps".
  - Predicción de retrasos con el motivo, Live Activities y widgets en directo (Pro).
  - Flighty Friends para compartir en privado y Passport con estadísticas.
  - Importa vuelos por correo, calendario y TripIt ([App Store](https://apps.apple.com/us/app/flighty-live-flight-tracker/id1358823008)).
  - **Mar-2026:** Airport Intelligence, alertas de incidencias en 14 000 aeropuertos ([TechCrunch](https://techcrunch.com/2026/03/24/flightys-new-update-gives-you-real-time-alerts-about-airport-disturbances/)).
  - **Jul-2026:** Connection Assistant, con pasos y tiempos típicos de cada conexión personalizados según el pasaporte, y predicción de puertas ([9to5Mac](https://9to5mac.com/2026/07/07/flighty-update-adds-powerful-new-connection-assistant-feature/)).
  - **Nov-2026 (v4.12):** "When to Leave". Calcula hacia atrás desde la salida (devolver el coche, facturar, control de seguridad), avisa con "Leave Soon" 20 minutos antes y reajusta si empeora el tráfico ([Euronews](https://www.euronews.com/2026/11/12/when-should-you-leave-for-the-airport-this-app-can-tell-you-exactly-when)). Incluye búsqueda de vuelos pasados en lenguaje natural.
- **Monetización:** Pro por 59,99 $/año, 9,99 $/mes o 299 $ vitalicio, más una opción "Pay-As-You-Go" de 4,99 $ (9to5Mac la describe como semanal; no está claro). Plan familiar disponible. "Pro is free on your first flight".
- **Fortalezas:** el referente en información de un vistazo y en avisos en el momento justo. Tiene 4,8★ con 165 000 valoraciones y es Editors' Choice. Adoptó Liquid Glass al salir iOS 26 ([MacMagazine](https://macmagazine.com.br/post/2025/09/15/app-flighty-para-rastreio-de-voos-ganha-novo-design-e-recursos-de-monitoramento-mais-precisos/)).
- **Quejas:**
  - Casi todo el valor está tras el muro de pago.
  - Fallos de sincronización con el calendario y soporte que no responde (App Store).
  - "Data import doesn't work" y sin Android en abr-2026, según un resumen de [Trustpilot JP](https://jp.trustpilot.com/review/www.flighty.com) (no verificado).

### 2.8 Hopper
- **Funciones:**
  - Predicción de "comprar ya o esperar" y calendario de precios por colores.
  - Reserva de vuelos, hoteles, casas y coches.
  - "Cancel and Change for Any Reason" y garantía ante incidencias en el vuelo ([App Store](https://apps.apple.com/us/app/hopper-flights-hotels-cars/id904052407)).
  - En 2026 las novedades de IA se centran en HTS, su división B2B, con agente de voz y chat, y no en la app de consumo ([HTS](https://hts.hopper.com/news/summer-2026-platform-update)).
- **Monetización:** márgenes de reserva y productos financieros como Price Freeze, protecciones y "VIP Support".
- **Fortalezas:** buena experiencia de seguimiento y alertas de precio. Tiene 4,8★ con 1,2 millones de valoraciones.
- **Quejas y riesgos:**
  - El 2-jul-2026 la FTC anunció un acuerdo por 35 M$. Le acusa de cobrar "Tip" y "VIP Support" premarcados y ocultos bajo el botón "Swipe to Book".
  - También de no aclarar que Price Freeze solo protege hasta un tope y si la reserva sigue disponible.
  - Hopper deberá mostrar el precio total de forma clara ([FTC](https://ftc.gov/news-events/news/press-releases/2026/07/travel-app-hopper-pay-35-million-settle-ftc-allegations-it-charged-fees-without-consent-deceived)).
  - En la App Store: predicciones que fallan y colores de precio confusos.

### 2.9 Roadtrippers
- **Funciones:**
  - Planificador de road trips (EE. UU. y Canadá) con descubrimiento en ruta.
  - Autopilot, un asistente de IA basado en "38 million trips".
  - Navegación apta para autocaravanas, mapas sin conexión y colaboración (Premium).
  - La versión 6.6.1 permite planificar por número de días ([App Store](https://apps.apple.com/us/app/-/id944060491)).
- **Monetización:** Basic, Pro o Premium por 35,99, 49,99 o 59,99 $/año. La versión gratuita permite 3 paradas y Premium hasta 150.
- **Fortalezas:** el mapa es el centro de la experiencia y la comunidad es fuerte. Tiene 4,6★ con 62 000 valoraciones.
- **Quejas:**
  - Renovaciones cobradas tras creer haber cancelado (feb-2026) en [Trustpilot](https://au.trustpilot.com/review/www.roadtrippers.com) (3/5) y en el [BBB](https://prod.bbb.org/us/oh/cincinnati/profile/information-technology-services/roadtrippers-llc-0292-90012042/complaints).
  - La navegación descarta la ruta planificada, la estimación de combustible es poco precisa y cambiar las fechas es difícil (App Store).

### 2.10 PackPoint
- **Funciones:** genera la lista de equipaje según la duración, el tiempo previsto y las actividades. La v2.1.0 (Premium) une viajes multiparada con fechas y tiempo distintos en una sola lista ([App Store](https://apps.apple.com/app/packpoint-packing-list/id896337401)).
- **Monetización:** compras únicas (Premium por 2,99 $ e integración con TripIt por 0,99 $).
- **Fortalezas:** una sola tarea bien resuelta (4,7★).
- **Quejas:**
  - No se podían cambiar las fechas y se perdían listas sin copia de seguridad (App Store, 2019–2024).
  - Hasta hace poco no unía destinos.
  - En [Google Play](https://play.google.com/store/apps/details?id=com.YRH.PackPoint), en ago-2026, un usuario dice que "ha empeorado" (no verificado).

### 2.11 TripIt
- **Funciones:**
  - Itinerario maestro creado reenviando correos a plans@tripit.com.
  - Documentos (PDF, tarjetas de embarque, QR del pasaporte), funcionamiento sin conexión, sincronización con el calendario y mapas.
  - Widgets y complicaciones de Apple Watch ([App Store](https://apps.apple.com/us/app/-/id311035142)).
  - Pro: alertas en tiempo real, aviso de bajada de tarifa con derecho a reembolso, alertas de riesgo y "Go Now".
  - **Abr-2026:** convierte capturas, fotos y PDF en planes con Apple Intelligence en el dispositivo, según el [blog de TripIt](https://www.tripit.com/web/blog/news-culture/automate-travel-plans-tripit-pro-apple-intelligence) (la página no cargó y lo tomo del extracto del buscador).
  - Inner Circle: comparte automáticamente los viajes con contactos elegidos.
- **Monetización:** Pro por 48,99 $/año. Pertenece a SAP Concur.
- **Fortalezas:** el estándar para viajeros de negocios. Tiene 4,8★ con 314 000 valoraciones y 22 millones de usuarios ([TripIt 20 años](https://tripit.com/web/blog/news-culture/tripit-turns-20)).
- **Quejas ([Trustpilot](https://uk.trustpilot.com/review/www.tripit.com), 1,7):**
  - "Four of eight" correos reenviados con fechas o vuelos erróneos (oct-2025).
  - Un tour de 5 días convertido en uno de 1 hora (jun-2026).
  - Un cambio de puerta erróneo (jun-2026).
  - Renovaciones sin aviso.
  - Interfaz anticuada.

### 2.12 Google (Maps, Flights/Hotels y Gemini)
- **Funciones:**
  - **Ask Maps (mar-2026):** preguntas conversacionales sobre lugares, personalizadas con lo que el usuario ha guardado. Permite reservar restaurantes ([blog de Google](https://blog.google/products-and-platforms/products/maps/ask-maps-immersive-navigation/)).
  - **16-nov-2026:**
    - Itinerarios por días con pines numerados.
    - "Live Itinerary Updates": tráfico y si los lugares están abiertos.
    - "Know Before You Go" (parking, peajes, tiempo; solo EE. UU.).
    - Búsqueda dentro de las listas guardadas.
    - Expansión a España ([Online Tech Tips](https://www.online-tech-tips.com/google-ask-maps-holiday-features-itineraries-route-tips-saved-lists/)).
  - **Gemini (ago-2026):** cruza Maps, Flights, Hotels y YouTube. Con Personal Intelligence lee las reservas de Gmail. El agente Spark arma el itinerario en un Google Doc, hace listas de equipaje y rellena formularios de aerolíneas, pero el usuario es quien pulsa "reservar" ([blog de Google](https://blog.google/products-and-platforms/products/gemini/how-gemini-plans-trips/)).
  - Garantía de precio de Flights: piloto limitado a vuelos con salida desde EE. UU. ([soporte](https://support.google.com/travel/answer/9430556)). Su estado en 2026 no está verificado.
- **Monetización:** publicidad y referidos.
- **Fortalezas:** datos de lugares frescos y a gran escala. Timeline guardado en el dispositivo con borrado automático ([soporte](https://support.google.com/maps/answer/10077010)).
- **Quejas:**
  - Droid-Life (mar-2026) recibió un restaurante cerrado hace dos años y un bar que "nunca ha vendido pizza". El modelo mezcla datos antiguos con actuales ([Droid-Life](https://www.droid-life.com/2026/03/31/googles-new-ask-maps-screwed-up-the-first-thing-i-asked-it/)).
  - Google advierte de que es "experimental".

### 2.13 GetYourGuide
- **Funciones:**
  - Entradas en el móvil sin conexión, confirmación instantánea y cancelación gratuita hasta 24 h antes en la mayoría de actividades.
  - "Reserve now, pay later" ([App Store](https://apps.apple.com/us/app/id705079381)).
  - **Primavera de 2026:** resúmenes de reseñas con IA a partir de clientes verificados y búsqueda personalizada ([Skift](https://skift.com/2026/04/22/getyourguide-ai-updates/)).
  - Presencia como app en ChatGPT y como conector de [Claude](https://claude.com/marketplace/connectors/getyourguide). En Gemini no está verificado.
- **Monetización:** comisión por reserva.
- **Fortalezas:** el inventario y el formato de ficha más pulidos. Tiene 4,9★ con unas 340 000 valoraciones.
- **Quejas:** cancelaciones del operador la víspera o 45 minutos antes, puntos de encuentro sin personal, reembolsos lentos o en forma de cupón ([Trustpilot](https://ie.trustpilot.com/review/www.getyourguide.com?page=2), 4/5; App Store).

### 2.14 Viator
- **Funciones:**
  - Entradas sin conexión, cancelación gratuita hasta 24 h antes, reservar y pagar después, Klarna.
  - Avisos el mismo día con indicaciones hasta el punto de recogida ([App Store](https://apps.apple.com/us/app/id434832826)).
  - Primera "connected app" de experiencias en Gemini y Gemini Spark, con más de 425 000 experiencias (30-jul-2026) ([Tripadvisor](https://tripadvisor.mediaroom.com/2026-07-30-Viator-Becomes-Googles-First-Connected-App-for-Travel-Experiences)).
  - Presencia en Claude, ChatGPT, Perplexity y Alexa+, según PhocusWire (no verificado).
  - Acuerdo para vender tours dentro de Airbnb ([Travelers Today](https://www.travelerstoday.com/articles/60819/20260812/airbnb-will-add-viator-tours-its-app-strategy-shift-away-diy.htm)).
- **Monetización:** comisión.
- **Fortalezas:** gran escala y distribución dentro de los asistentes de IA. Tiene 4,9★ con 302 000 valoraciones.
- **Quejas:** puntos de recogida lejanos, reembolsos denegados y el ping-pong entre Viator y el operador ([Trustpilot supplier](https://uk.trustpilot.com/review/supplier.viator.com), 2,2; App Store).

---

## 3. Matriz comparativa

Leyenda: ✅ disponible y verificado · ◐ parcial, limitado o solo de pago · ❌ no ofrecido o no encontrado en las fuentes oficiales · ? no verificado

Siglas: WL Wanderlog · TS Tripsy · MT Mindtrip · LY Layla · PS Polarsteps · ST Stippl · FL Flighty · HO Hopper · RT Roadtrippers · PP PackPoint · TI TripIt · GO Google Maps/Travel/Gemini · GYG GetYourGuide · VI Viator

| Capacidad | WL | TS | MT | LY | PS | ST | FL | HO | RT | PP | TI | GO | GYG | VI |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Planificación con IA en lenguaje natural | ◐ | ◐ | ✅ | ✅ | ◐ | ✅ | ◐ | ❌ | ◐ | ❌ | ◐ | ✅ | ◐ | ◐ |
| Precios en tiempo real | ? | ❌ | ✅ | ◐ | ❌ | ◐ | ❌ | ✅ | ❌ | ❌ | ❌ | ✅ | ✅ | ✅ |
| Reserva dentro de la app | ? | ❌ | ✅ | ✅ | ❌ | ◐ | ❌ | ✅ | ? | ❌ | ❌ | ◐ | ✅ | ✅ |
| Itinerario por día/hora | ✅ | ✅ | ✅ | ✅ | ◐ | ✅ | ❌ | ❌ | ◐ | ❌ | ✅ | ✅ | ◐ | ◐ |
| Mapa + optimización de ruta | ✅ | ◐ | ◐ | ◐ | ◐ | ◐ | ❌ | ❌ | ✅ | ❌ | ◐ | ✅ | ? | ? |
| Vistas de calendario | ? | ✅ | ✅ | ? | ❌ | ✅ | ◐ | ◐ | ❌ | ❌ | ✅ | ? | ❌ | ❌ |
| Colaboración / votación | ◐ | ◐ | ◐ | ? | ◐ | ◐ | ◐ | ❌ | ◐ | ❌ | ◐ | ◐ | ? | ? |
| División de gastos | ✅ | ◐ | ❌ | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Presupuesto | ✅ | ◐ | ◐ | ◐ | ❌ | ✅ | ❌ | ❌ | ◐ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Importación de reservas (email/PDF) | ✅ | ✅ | ◐ | ◐ | ◐ | ◐ | ✅ | ❌ | ❌ | ◐ | ✅ | ✅ | ❌ | ❌ |
| Documentos / sin conexión | ✅ | ✅ | ? | ? | ✅ | ◐ | ? | ? | ◐ | ? | ✅ | ✅ | ✅ | ✅ |
| Seguimiento y alertas de vuelo | ◐ | ✅ | ? | ❌ | ◐ | ? | ✅ | ◐ | ❌ | ❌ | ✅ | ◐ | ❌ | ❌ |
| Alertas de precio | ? | ❌ | ✅ | ? | ❌ | ❌ | ❌ | ✅ | ❌ | ❌ | ◐ | ✅ | ❌ | ❌ |
| Listas de equipaje | ✅ | ? | ❌ | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ✅ | ❌ | ◐ | ❌ | ❌ |
| Seguimiento con fotos / diario | ✅ | ◐ | ❌ | ❌ | ✅ | ✅ | ◐ | ❌ | ❌ | ❌ | ◐ | ◐ | ❌ | ❌ |
| Vídeo resumen automático | ❌ | ❌ | ❌ | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Widgets / Live Activities | ? | ◐ | ? | ? | ◐ | ? | ✅ | ? | ? | ? | ◐ | ? | ? | ? |
| Controles de privacidad | ? | ◐ | ? | ? | ✅* | ◐ | ◐ | ? | ? | ? | ◐ | ✅ | ? | ? |

Notas a la matriz:

- **Planificación con IA (◐):**
  - Tripsy: IA para importar y extraer datos, más MCP externo, pero sin chat propio.
  - Polarsteps: generador de itinerarios con IA, no conversación.
  - Flighty: búsqueda de vuelos pasados en lenguaje natural.
  - TripIt: análisis de documentos con Apple Intelligence.
  - GetYourGuide y Viator: IA en resúmenes de reseñas y presencia en asistentes externos.
- **Hopper, calendario (◐):** es un calendario de precios, no del viaje.
- **Polarsteps, privacidad (✅\*):** tiene controles granulares, pero sufrió el incidente de FTM de 2026 (§2.5).
- **Roadtrippers, presupuesto (◐):** solo estima el combustible, y los usuarios dicen que es poco preciso.
- **Collaboración / votación:** ninguna de las apps principales muestra votación de lugares en las fuentes consultadas. Google Maps tuvo votación en grupo en 2018 y su estado actual no está verificado.

---

## 4. Problemas comunes no resueltos

1. **La IA se inventa datos o los da caducados y no lo dice.**
   - En la encuesta de Greetwell (ago-2026, 485 usuarios de IA), el 27 % recibió precios u horarios erróneos, el 16 % un lugar o tour inexistente y el 10 % un negocio cerrado definitivamente ([Stacker](https://stacker.com/stories/travel/survey-ai-hallucinated-travel-destinations-1-6-users)).
   - Casi el 60 % solo confía en la IA tras verificar ([Global Rescue](https://www.globalrescue.com/common/blog/detail/international-travelers-rapidly-embrace-ai-for-travel-planning-but-trust-remains-conditional/)).
   - La precisión es la primera barrera para más del 60 %, y la falta de transparencia para más del 40 % ([Cornell](https://www.hospitalitynet.org/report/4132670/not-one-size-fits-all-how-travelers-are-actually-using-ai-to-plan-trips-cornell-research)).
   - Hay casos concretos en Ask Maps, Wanderlog (museos "gratis" que cobran) y Mindtrip (fechas "pasadas").
2. **Ninguna app muestra cuándo se verificó un dato ni de dónde sale.** No encontré ninguna app que ponga en cada horario o precio un "verificado a las 14:05 en la fuente X". Los viajeros con presupuesto ajustado piden "transparent source citations and real-time price verification" (Cornell). Las propias plataformas trasladan la responsabilidad al usuario: Google lo etiqueta como "experimental" y Datastudios trata los precios de Mindtrip como estimaciones.
3. **El chat como única interfaz pierde el estado.** Layla "forgets earlier instructions" y sus hoteles aparecen y desaparecen del plan. En Mindtrip hay que reintroducir la ubicación y los chats fallan. Afar detectó que no cumple restricciones combinadas. Las mejores experiencias, como Mindtrip con chat más panel o Ask Maps con chat más pines, ya muestran que el chat debe alimentar un lienzo estructurado, no sustituirlo.
4. **No se puede comparar el coste total real.**
   - Hopper tuvo que pagar 35 M$ por tasas premarcadas y por no mostrar el total.
   - Layla anuncia precios por persona sin vuelos.
   - El combustible de Roadtrippers es poco preciso.
   - Ninguna app compara opciones puerta a puerta: traslado del aeropuerto, equipaje, tasa turística, transporte local. Tripsy solo añadió el tipo de actividad "Transfer", sin costes.
5. **Importar reservas falla en los casos difíciles.**
   - TripIt: 4 de 8 correos con datos erróneos.
   - Wanderlog: reservas reenviadas que no aparecen.
   - Tripsy: hoteles no importados y escalas como vuelos separados.
   - Stippl: vuelos nocturnos en el día equivocado.
   - Flighty: "Data import doesn't work".
   - Ninguna app muestra la confianza de la extracción ni pide confirmar los campos dudosos.
6. **Replanificar durante el viaje es débil.**
   - Los planificadores son estáticos. Solo Flighty (When to Leave, Connection Assistant), Tripsy (Tight Timing), Ask Maps (abierto/cerrado en vivo) y Mindtrip (consejos proactivos) reaccionan.
   - Cuando GetYourGuide o Viator cancelan la víspera, nadie propone una alternativa equivalente ni reorganiza el día.
   - La navegación de Roadtrippers descarta la ruta planificada.
7. **Compartir la ubicación es arriesgado.** El caso Polarsteps (domicilios inferidos de los metadatos de las fotos y de dónde se pernocta, enlaces secretos predecibles) muestra que "privado por defecto" no basta si la API filtra. Hay reseñas de Wanderlog que denuncian nombres y fotos publicados sin consentimiento. Los viajeros "aspirational" solo usan IA si se garantiza la privacidad (Cornell).
8. **Cobros y suscripciones hostiles.** Hay pruebas gratuitas convertidas en cobros anuales (Wanderlog), renovaciones sin aviso (Roadtrippers, TripIt), tasas ocultas (Hopper) y quejas de que todo está tras el muro de pago (Flighty). Esto destruye la confianza, que es justo lo que necesita una app con IA.
9. **Los viajes complejos quedan fuera.** Cruceros y un solo destino (Mindtrip), travesías de varios días (Stippl), multiparada (PackPoint, ya en Premium), escalas (Tripsy) y fechas difíciles de mover (Roadtrippers, PackPoint).
10. **La experiencia está fragmentada.** Según un resumen secundario de hilos de Reddit, se usa Wanderlog para planificar y TripIt para gestionar ([Pilot/otros, no verificado](https://www.pilotplans.com/compare/tripit-alternative)). Un usuario de Tripsy dice que meterlo todo en la app "felt like a chore". Las actividades de GetYourGuide y Viator viven en otra app.
11. **Los usuarios quieren a un humano cerca en los momentos críticos.** El 65 % quiere a una persona para cambios o reembolsos, y entre el 63 y el 68 % no deja que la IA reserve sola vuelos, hoteles o tours (Greetwell). Layla es la única que lo integra.

---

## 5. Mejores ideas y cómo las mejoraremos en TripLune

| Idea | Apps que la inspiran | Cómo la mejora TripLune (identidad propia) |
|---|---|---|
| Chat que construye un plan visible | Mindtrip, Ask Maps | Cada respuesta de la IA crea o modifica **tarjetas estructuradas** (lugar, horario, precio) con una vista previa de los cambios antes de aplicarlos y la opción de deshacer. El chat nunca es la única fuente de verdad. |
| Datos verificables | Ask Maps "Live Itinerary Updates", resúmenes de GetYourGuide | **Sello de frescura** en cada dato ("verificado hace 3 h · fuente") y una revisión automática la víspera y la mañana de cada día. Si no hay fuente, se muestra "sin verificar" en lugar de inventar. |
| Importar desde cualquier sitio | Tripsy Smart Import, Wanderlog "Import from anywhere", Stippl, Mindtrip | Análisis en el dispositivo con **puntuación de confianza por campo**. Se piden solo los campos dudosos (vuelos nocturnos, escalas, zonas horarias) en una pantalla de revisión. |
| Leer la letra pequeña | Tripsy Smart Insights | La cancelación gratuita "hasta X" se convierte en un **recordatorio y un hito en la línea temporal**, junto con el equipaje permitido y el check-in. |
| Avisos de tiempo justo | Tripsy Tight Timing, Flighty When to Leave | **Colchones dinámicos** en todo el viaje, no solo para volar: tráfico, cierre o cola, con un "Replanificar" de un toque que propone 2 o 3 alternativas. |
| Guía paso a paso de conexiones | Flighty Connection Assistant | Se aplica a **cualquier traslado**: aeropuerto→hotel, cambio de estación, último metro. Pasos, tiempos típicos y coste. |
| Alertas de precio | Mindtrip Stays, Hopper, Google Flights | Alertas siempre con el **precio total final** (tasas incluidas). Nada de productos financieros opacos ni opciones premarcadas. |
| Comparación de coste total | Lección de la FTC a Hopper | **Comparador puerta a puerta**: vuelo + equipaje + traslado + tasa turística + transporte local, con rangos y la fuente de cada componente. |
| Colaboración y gastos | Wanderlog, Stippl, chat de grupo de Mindtrip | Votación de opciones con **restricciones de cada miembro** (presupuesto, movilidad). La IA propone un compromiso explicado y los gastos se liquidan al final. |
| Revivir el viaje | Polarsteps Trip Reels (sobrevuelos del mapa), Stippl, Tripsy Book, Flighty Passport | **Resumen generado en el dispositivo**, privado por defecto. Antes de compartir oculta automáticamente el domicilio y los lugares de pernocta y elimina el EXIF. |
| Privacidad de la ubicación | Controles de ubicación en vivo de Polarsteps (2026) | **Compartir con retraso** (por ejemplo, 24 h), zonas sensibles ocultas por defecto, enlaces revocables y con caducidad, y un panel de "quién ve qué". |
| Descubrimiento con procedencia | Polarsteps "real trips, not algorithms", GetYourGuide | Cada recomendación explica **por qué** ("encaja con tu ritmo; reseñas recientes de 2026") y su antigüedad. |
| Humano cuando importa | Asesores de Layla | Para cambios o reembolsos, TripLune guía con un **paso a paso hacia el proveedor** (contacto, plazos, guion). Una revisión humana opcional queda como posible acuerdo futuro. |
| Información de un vistazo | Live Activities de Flighty, widget XL de Tripsy | Una **Live Activity de "siguiente paso"** para todo el viaje (el próximo traslado, actividad o check-in), no solo para vuelos. |
| Asistentes externos | MCP de Tripsy, GetYourGuide y Viator en ChatGPT, Claude y Gemini | **App Intents** para Siri y Spotlight y un MCP propio. El usuario puede usar su asistente favorito sin perder la estructura del viaje. |
| Equipaje inteligente | PackPoint, listas de Gemini Spark | La lista sale del **itinerario real y de la previsión**, y se actualiza si cambia el tiempo o se añade una actividad. |
| Monetización honesta | Contraejemplos: Wanderlog, Roadtrippers, Hopper | Prueba sin tarjeta, aviso antes de renovar, cancelación en un toque y lo esencial del viaje en curso siempre gratis. |

---

## 6. Lecciones de diseño y UX para iOS 26/27

- **Liquid Glass para navegar y contenido sólido.**
  - Flighty y Tripsy lo adoptaron el mismo día que salió iOS 26, con barras de herramientas y botones más grandes.
  - iOS 27 añade un control para personalizar Liquid Glass y un material más legible ([9to5Mac](https://9to5mac.com/2026/06/12/heres-everything-new-in-ios-27-and-more-per-apples-keynote-list/)).
  - Para TripLune: barras y controles flotantes en vidrio, y tarjetas de contenido opacas, para que el texto se lea siempre sobre fotos y mapas, incluso con el modo más transparente.
- **Imágenes grandes.** El timeline rediseñado de Polarsteps da "más espacio" a las fotos. Las fichas de GetYourGuide y Viator se apoyan en la foto, la valoración y el precio. TripLune debería usar cabeceras inmersivas por destino y por día, con texto en una capa legible.
- **Tarjetas que responden a quién, cuándo y dónde.** En TripIt se quejan de que el resumen no muestra el nombre del pasajero. Cada tarjeta debe mostrar la hora (con la zona horaria si cambia), el lugar, las personas, el estado (confirmado, pendiente o cancelable hasta…) y el sello de frescura.
- **Mapa y lista juntos.** Wanderlog une itinerario y mapa en una sola vista. Ask Maps usa pines numerados por parada. Tripsy permite elegir el medio de transporte por tramo. Para TripLune: una hoja deslizante sobre el mapa con los pasos numerados y la línea de ruta, sin tapar las etiquetas (el defecto que se señaló en Roadtrippers).
- **Respuestas de IA progresivas.** Los usuarios castigan los chats lentos o que fallan (Mindtrip). Hay que mostrar primero el esqueleto de las tarjetas e irlas rellenando a medida que llegan los datos verificados, con opciones de cancelar o regenerar y conservando el estado si se cierra la app.
- **Avisos en dos tiempos.** El "Leave Soon" y "Time to Leave" de Flighty es un buen patrón: un aviso previo, otro definitivo y una actualización si cambian las condiciones.
- **Widgets y Live Activities.** iOS 27 trae widgets extragrandes, widgets que se actualizan en tiempo real con la app abierta y Live Activities en la Dynamic Island en horizontal. Un widget XL "Hoy en el viaje" y una Live Activity del siguiente paso son una ventaja clara frente a los planificadores web.
- **IA en el dispositivo.** Tripsy (Smart Insights) y TripIt (Apple Intelligence) procesan los documentos en local. Es un argumento de privacidad que encaja con la marca y que conviene comunicar en la interfaz ("procesado en tu iPhone").
- **Mapas de Apple de iOS 27.** Mapas añade búsqueda de rutas en lenguaje natural, mejores mapas sin conexión y Flyover mejorado. Integrar MapKit permite ofrecer sin conexión por defecto y recaps con sobrevuelos sin depender de terceros.
- **Accesibilidad.** PackPoint tuvo que arreglar las pantallas con texto grande (Google Play, nov-2026). Hay que diseñar desde el principio con Dynamic Type, VoiceOver en el mapa y contraste verificado sobre el vidrio.

---

*Documento elaborado a partir de fuentes públicas consultadas el 29-nov-2026. Los datos marcados con "?" o "no verificado" deben confirmarse antes de usarlos en decisiones de producto o en comunicación externa.*
