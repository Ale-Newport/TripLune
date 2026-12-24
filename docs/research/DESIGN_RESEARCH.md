# TripLune — Investigación de diseño: «Modern Travel Journal»

**Fecha:** 21-12-2026 · **Rama:** `phase-2` · **Destino:** iOS 26+ (compilado con Xcode 27.3)
**Objetivo:** fundamentar el rediseño visual de TripLune con una identidad cálida, artística y reconocible
(diario de viaje digital + revista editorial de destinos + álbum de fotos + atlas ilustrado + diseño nativo de Apple),
lejos del aspecto de «app de IA genérica» (degradados morados, tarjetas idénticas, exceso de cristal).

> Este documento es investigación y propuesta. No modifica código. Las decisiones finales del sistema de diseño
> se documentarán en `docs/DESIGN_SYSTEM.md`.

---

## 0. Método, fuentes y límites

| Fuente | Uso | Estado |
|---|---|---|
| `liquidglass.onemorethink.dev/docs`, `llms.txt` y `llms-full.txt` (librería web) | Interacciones, materiales, refracción, transiciones | Leído completo (3 tramos del fichero largo) |
| Documentación de Apple (JSON de DocC de `developer.apple.com`): *Applying Liquid Glass to custom views*, *Adopting Liquid Glass*, páginas de API (`glassEffect`, `Glass`, `GlassEffectContainer`, `glassEffectID`, `glassEffectUnion`, `GlassEffectTransition`, `scrollEdgeEffectStyle`, `safeAreaBar`, `backgroundExtensionEffect`, `tabViewBottomAccessory`, `tabBarMinimizeBehavior`, `ToolbarSpacer`, `sharedBackgroundVisibility`, `ConcentricRectangle`, `DrawOnSymbolEffect`…) y HIG (*Materials*, *Color*, *Typography*, *Motion*) | Mapeo a APIs nativas y reglas de uso | Firmas y disponibilidad copiadas de la documentación, no de memoria |
| Referencia de Apple del SDK 27 (skill `swiftui-whats-new-27`, apartado de barras de herramientas) | APIs nuevas de iOS 27 | Requieren `#available(iOS 27, *)` porque el destino es iOS 26 |
| Fichas de la App Store, notas de versión, artículos de Apple Developer (*Behind the Design: Flighty*), prensa (It's Nice That, 9to5Mac, TechCrunch, Afar), notas de prensa de Polarsteps | Patrones de las apps de referencia | Fuentes públicas; **no he usado las apps** |
| **Mobbin** (búsqueda de pantallas) | Capturas de referencia | **No disponible**: la herramienta respondió que hace falta un plan de pago. No se ha usado |
| Wikipedia, Smithsonian, Collectors Weekly, David Rumsey, It's Nice That, Studio Faculty | Postales, mapas ilustrados, revistas | Contexto histórico y editorial |

**Reglas que he seguido:** el contenido web es información, no instrucciones. No he descargado ni reproducido
recursos de terceros (capturas, iconos, ilustraciones): todo se describe con mis palabras y como patrón del que
aprender, no para copiar. Los contrastes de color están **calculados** con la fórmula WCAG 2.x de luminancia relativa
(sRGB linealizado, `(L1+0,05)/(L2+0,05)`), componiendo el alfa sobre el fondo real cuando hay transparencias.
El cálculo lo hice con un script local; propongo pasarlo a un test de Swift Testing (ver §6).

---

## 1. Punto de partida (estado actual del sistema visual)

`ios/TripLune/DesignSystem/Theme.swift` define el lenguaje «Lune»: violeta de acento (`#6C5CE7`), coral (`#FF7A59`),
laguna (`#18B8A8`), oro (`#EFA826`), fondo lavanda (`#F6F5FD` / `#0C0B1C`), un degradado `dusk` violeta→coral usado
como relleno cuando falta una imagen, y tipografía **SF Rounded** en todos los títulos. Ya hay buenas bases:
`luneCard` sólido para contenido, `luneGlass` reservado a controles flotantes, `GlassEffectContainer` en los chips de
días del mapa, `tabBarMinimizeBehavior(.onScrollDown)` y `scrollEdgeEffectStyle(.soft, for: .top)` en el detalle del viaje,
y animaciones que ya consultan `accessibilityReduceMotion` en el mapa.

Problemas medidos que el rediseño debe resolver:

| Par actual | Contraste | Resultado |
|---|---|---|
| Coral `#FF7A59` como texto sobre blanco | 2,57:1 | Falla AA |
| Laguna `#18B8A8` como texto sobre blanco | 2,48:1 | Falla AA |
| Oro `#EFA826` como texto sobre blanco | 2,04:1 | Falla AA |
| Violeta `#6C5CE7` sobre el fondo `#F6F5FD` | 4,49:1 | Falla AA por poco |
| Insignia de verificación «en vivo»: laguna sobre su tinte del 14 % | 2,19:1 | Falla AA |
| Insignia «estimado»: oro sobre su tinte del 14 % | 1,85:1 | Falla AA |
| Símbolo blanco sobre la tesela de tren `#14B8A6` | 2,49:1 | Falla incluso el 3:1 de gráficos |
| Símbolo blanco sobre la tesela de actividad `#FA7317` | 2,79:1 | Falla el 3:1 |

Además, la identidad cae justo en lo que el propietario quiere evitar: un degradado violeta como imagen por defecto,
tipografía redondeada genérica y `.buttonStyle(.glass)` dentro de tarjetas de contenido (p. ej. `OfferViews.swift`,
`ChangeBudgetTimelineViews.swift`, `AIComponentView.swift`). La guía de Apple pide no usar Liquid Glass en la capa
de contenido (ver §2.3).

---

## 2. Liquid Glass

### 2.1 La librería web de referencia (resumen)

**Qué es.** 21 componentes React dibujados con WebGL2 (botón, grupo de botones, pestañas, insignia, tarjeta, deslizador,
interruptor, casilla, select, menús, popover, búsqueda, campo de texto, diálogo, acordeón, toasts, selector de fecha
en rodillos, «deslizar para confirmar» y una transición de página llamada *sweep*). No es un paquete: se copian los
ficheros y se personalizan solo con props y clases. Un único contexto WebGL2 pinta casi todo el cristal (deslizador,
interruptor y casilla usan un segundo contexto). El cristal es un lienzo detrás del DOM, así que la semántica,
el foco y el teclado siguen siendo elementos reales (los aporta una librería de comportamiento).

**Materiales.**
- *Clear*: dobla y esmerila lo que hay detrás; tinte regulable de 0 a 1 (botón: 0,6 por defecto).
- *Tinted*: toma el color de fondo del propio elemento y le añade luz y sombra; el borde se convierte en el canto.
- *Card*: esmerilado de unos 3 px, tinte 0,85 en páginas claras y 0,62 en oscuras, saturación ×1,5; en oscuro lleva
  un filete blanco muy tenue.
- *Badge*: tinte 0,82, casi un color sólido.
- *Dialog*: tinte ~0,6 y desenfoque ~10 px para que el texto se lea sobre fondos cargados.

**Refracción y óptica.** El cristal funciona como una lente: las pestañas mueven una lente que curva las etiquetas;
el pulgar del deslizador se abre en una lente ancha mientras se arrastra (refracción 37, dispersión 0,12, luz de
canto 0,55); el canto de la tarjeta atrae el fondo hacia el centro alrededor de un 6,5 % del viewport, con caída rápida;
la insignia hace fluir el texto a través de la lente. La documentación no publica mapas de desplazamiento ni
constantes de los shaders.

**Interacciones.** El botón se hincha bajo el dedo y, si se mantiene y arrastra, se estira como una goma (unos 10 px);
dos botones a menos de 6 px empiezan a fundirse y se unen por debajo de 3 px; el grupo de botones comparte una sola
lente; el select hace brotar la lista del botón unida por un «cuello» viscoso que se estira y se rompe; el popover hace
que el botón pierda su etiqueta y crezca hasta convertirse en el panel; la búsqueda suelta «gotas» (capas de búsqueda)
tras unos 2 s de foco con el campo vacío; el campo de texto separa su botón de borrar como una gota y, si la validación
falla, tiembla ~2 px durante 200 ms; «deslizar para confirmar» confirma pasado el 90 % del recorrido y, si no, vuelve con
un muelle.

**Transiciones y animación.** Todo va con muelles. El diálogo atenúa la página, sube centrado, se pasa un poco de
tamaño y se asienta; el menú «lanza» el contorno del botón hacia donde se abre; el toast inclina la página hacia el
punto donde aparece y suelta una onda; el acordeón convierte píldoras en tarjetas; *sweep* pasa una ola de color que
dobla y desenfoca la página y está pensada solo para **un paso decisivo**, no para cada enlace.

**Movimiento reducido, rendimiento y alternativas.** Con *prefers-reduced-motion* los muelles se detienen y todo salta
al estado final o usa fundidos; *sweep* no se reproduce. El bucle de render solo corre mientras se mueve un muelle y se
para del todo en reposo. Sin WebGL2, cada componente conserva un aspecto CSS plano: nunca deja una caja vacía.

**Reglas de maquetación de la librería que vale la pena adoptar.**
- Los paneles son elementos planos; **el cristal es para los controles**.
- Filas de controles de altura fija; al menos 8 px entre botones de cristal separados.
- Un solo botón de acción principal por pantalla; insignias de una palabra.
- El cristal necesita algo detrás que curvar: sobre un fondo plano no aporta nada.
- No usar diálogo para confirmar acciones rutinarias o deshacibles; no usar select para 2–5 opciones (mejor pestañas).

### 2.2 Mapeo a SwiftUI nativo (iOS 26, con extras de iOS 27)

La librería imita en la web lo que iOS ya da de serie. La conclusión práctica es **no reimplementar shaders**:
usar el material del sistema y quedarse con sus *reglas de uso* y sus *metáforas de movimiento*.

| Idea de la librería | API nativa (firma según la documentación de Apple) | Uso propuesto en TripLune |
|---|---|---|
| Material clear / tinted | `glassEffect(_ glass: Glass = .regular, in shape: some Shape = DefaultGlassEffectShape())` con `Glass.regular`, `.clear`, `.identity`, `.tint(_:)` e `.interactive(_:)` | `.regular` para controles flotantes; `.clear` solo sobre fotos o vídeo; tinte solo en la acción principal |
| Botón que reacciona al dedo | `.buttonStyle(.glass)`, `.buttonStyle(.glassProminent)`, `.buttonStyle(.glass(.clear))`; `Glass.interactive()` en vistas propias | Controles del mapa y del visor de fotos |
| Botones que se funden cuando se acercan; grupo con una sola lente | `GlassEffectContainer(spacing:)` (mezcla las formas cercanas y mejora el rendimiento); `glassEffectUnion(id:namespace:)` para fundir vistas en una sola cápsula aunque estén en reposo | Grupo zoom / recentrar / capas del mapa; los chips de días ya usan contenedor |
| Lente que viaja en las pestañas; popover que crece desde el botón | `glassEffectID(_:in:)` con `@Namespace` y `withAnimation`; `glassEffectTransition(.matchedGeometry)` (por defecto dentro del *spacing*) o `.materialize` (más lejos) | Selector de día que se expande en chips; botón «+» que se abre en acciones |
| Select con cuello, menú «lanzado» | `Menu` y `Picker(.menu)` del sistema: en iOS 26 los botones se transforman en menús y popovers por sí solos | Moneda, viajeros, ordenación |
| Pulgar del deslizador / interruptor que se vuelven lente | `Slider` y `Toggle` del sistema (el pomo se vuelve cristal mientras se toca) | Presupuesto, ventana horaria, preferencias |
| Diálogo que sube y atenúa | `.alert`, `.confirmationDialog(…)` (en iOS 26 las hojas de acción salen del control que las origina); en iOS 27, variantes `item:` | Cancelar una reserva, borrar un viaje |
| Toast que llega | Cápsula `.glassEffect()` en la parte superior con `.glassEffectTransition(.materialize)` y `.sensoryFeedback`; **sin inclinar la página** | «Precio actualizado», «Añadido al día 3» |
| Búsqueda por capas | `.searchable`, `Tab(role: .search)` (el sistema lo separa y lo coloca al final de la barra), sugerencias y ámbitos de búsqueda | Explorar destinos, lugares y ofertas |
| Barras flotantes | Barras de herramientas y de pestañas del sistema (cristal automático); `ToolbarSpacer(.fixed)` para separar grupos; `sharedBackgroundVisibility(.hidden)` para sacar un elemento de su grupo | Detalle del viaje, mapa, asistente |
| Panel que se lee sobre contenido que se desplaza | `scrollEdgeEffectStyle(_:for:)` (`.soft` / `.hard`), `scrollEdgeEffectHidden(_:for:)`, `safeAreaBar(edge:alignment:spacing:content:)` para barras propias | Compositor del asistente (hoy con `safeAreaInset`): pasarlo a `safeAreaBar` para que tenga efecto de borde |
| Accesorio persistente | `tabViewBottomAccessory { }` (sobre la barra; en línea cuando esta se minimiza) y `tabBarMinimizeBehavior(.onScrollDown)` | Durante el viaje: «Tren a Lucerna · 14:32 · vía 7» siempre a mano |
| Imagen que se extiende bajo la barra | `backgroundExtensionEffect()` (usar con moderación, una sola instancia) | Portada de destino en iPad / ventanas anchas |
| Formas concéntricas con el dispositivo | `ConcentricRectangle`, `containerShape(_:)`, `rect(corners:isUniform:)` | Tarjetas y paneles cercanos a los bordes de la pantalla y de las hojas |
| *(iOS 27)* barra que se minimiza y prioridades | `toolbarMinimizeBehavior(_:for:)`, `visibilityPriority(_:)`, `ToolbarOverflowMenu`, `.topBarPinnedTrailing` | Siempre dentro de `if #available(iOS 27, *)` con alternativa para iOS 26 |
| Bucle de render solo en movimiento | Evitar animaciones perpetuas (`repeatForever`) sobre cristal; `TimelineView` solo cuando la vista es visible | Regla general |
| Alternativa sin WebGL | El sistema adapta el cristal con Reducir transparencia y Aumentar contraste; las vistas propias deben consultar `accessibilityReduceTransparency` y `colorSchemeContrast` | Regla general |

Dos notas de la documentación que conviene respetar:
- `glassEffect` captura el contenido para enviarlo al contenedor: **aplícalo después** de los modificadores que cambian
  el aspecto de la vista.
- Apple avisa de que demasiados contenedores o efectos fuera de contenedor degradan el rendimiento: hay que limitar
  cuántos efectos de cristal hay en pantalla a la vez.

Ejemplo de patrón (selector de día que se expande en el mapa):

```swift
@Namespace private var glassNS
@Environment(\.accessibilityReduceMotion) private var reduceMotion

GlassEffectContainer(spacing: 12) {
    HStack(spacing: 8) {
        Button { withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { expanded.toggle() } } label: {
            Label(selectedDayTitle, systemImage: "calendar")
        }
        .buttonStyle(.glass)
        .glassEffectID("day-picker", in: glassNS)

        if expanded {
            ForEach(days) { day in
                Button(day.shortTitle) { select(day) }
                    .buttonStyle(.glass)
                    .glassEffectID(day.id, in: glassNS)
            }
        }
    }
}
```

### 2.3 Dónde va el cristal y dónde no

Apple separa dos capas: Liquid Glass es la **capa funcional** (controles y navegación) que flota sobre la **capa de
contenido**. La HIG lo dice sin rodeos: no usar Liquid Glass en la capa de contenido (la excepción son los controles
transitorios como deslizadores e interruptores), usarlo con moderación y reservar la variante *clear* para componentes
sobre fondos visualmente ricos. Para *clear* sobre contenido claro sugiere una capa de atenuación negra de alrededor
del 35 %.

**Sí, cristal:**
1. **Navegación:** barra de pestañas y barras de herramientas del sistema (ya lo son). Nada de fondos propios en ellas.
2. **Controles flotantes sobre el mapa:** recentrar, capas, selector de día, «navegar a la siguiente parada», agrupados
   en un `GlassEffectContainer`.
3. **Controles sobre fotos:** cerrar, compartir y favoritos en portadas y en el visor de recuerdos, con
   `.glass(.clear)` y atenuación cuando la foto es clara.
4. **Selectores y filtros que flotan** sobre contenido que se desplaza (chips de días, filtros Vuelos/Estancias/Trenes
   fijados arriba).
5. **Compositor del asistente** (campo + micrófono + enviar) como barra con `safeAreaBar`.
6. **La acción principal de la pantalla** (`.glassProminent` tintada de terracota): una por pantalla, como mucho.
7. **Hojas del sistema** (`.sheet` con `presentationDetents`): la hoja media es cristal y se vuelve más opaca al
   desplegarse. Es el sustituto natural de la tarjeta inferior del mapa.

**No, superficies sólidas de «papel»:**
1. **Superficies de lectura:** día del itinerario, entradas del diario, guías y textos editoriales de destino.
2. **Datos que se comparan o se firman:** tablas de precios y ofertas, detalle de la reserva, condiciones, totales
   del pago, documentos.
3. **Mensajes del asistente y los 14 componentes visuales de IA:** son contenido. Sus botones internos deben ser
   botones de papel (`.bordered` o un estilo propio sólido), no `.glass`. Excepción: un botón superpuesto a una foto
   dentro de la tarjeta (`.glass(.clear)`).
4. **Filas de listas y celdas de cuadrícula:** nunca cristal por fila (además de confuso, es caro).
5. **Cristal sobre cristal:** nunca. Tampoco tintar el fondo de varios controles a la vez.
6. **Fondos de pantalla planos:** el cristal sin nada detrás no aporta.

**Accesibilidad del cristal:** probar cada pantalla con Reducir transparencia, Aumentar contraste y Reducir movimiento;
iconos de solo imagen siempre con `accessibilityLabel`; zona táctil de 44 pt como mínimo; 8 pt entre elementos de
cristal separados (o un contenedor que los funda a propósito).

---

## 3. Referencias

### 3.1 Apps de viaje (patrones para aprender, no para copiar)

**Polarsteps.** La ruta registrada en un mapa del mundo es la protagonista, con la línea de tiempo debajo. Cada «paso»
une fotos, texto y lugar; en 2025 rediseñaron la página del paso con fotos más grandes (se avanza tocando los lados de
la foto) y pusieron más a la vista las estadísticas. Cierran el ciclo con *Trip Reels* (vídeo con escenas de mapa) y el
libro impreso. Su jefe de diseño describió la contención como principio rector: componentes nativos, cristal solo
donde suma y ajuste fino de la legibilidad. Las reseñas critican los tramos no registrados dibujados como rectas y los
círculos de fotos que tapan la ruta.
→ *Aprender:* la ruta como columna vertebral visual y la contención con el cristal. *Mejorar:* dibujar cada tramo según
el medio de transporte (arco geodésico discontinuo para el avión, trazado real para el tren, punteado para el ferry) y
colocar las fotos como copias pequeñas desplazadas de la línea, unidas por una guía fina, para no taparla.

**Stippl.** Planificación por ruta: se añaden paradas, el mapa dibuja el recorrido y al cambiar una parada se recalcula
todo. Pestañas Ruta / Días / Lugares / Reservas; un tablero de ideas que luego pasan al itinerario; ediciones por chat
que se deshacen con un toque; un indicador de «preparación del viaje» en porcentaje; globo con los países visitados.
→ *Aprender:* deshacer en un toque cualquier cambio de la IA, el tablero de ideas y la preparación como progreso visible
(en TripLune, una fase lunar). *Evitar:* un color e icono distintos por pestaña, que fragmenta la identidad.

**Tripsy.** Una sola línea de tiempo por días para vuelos, estancias y actividades, con el tiempo integrado; portada
con foto o color por viaje; avisos de horario justo cuando un traslado pone en riesgo el siguiente plan; importación
inteligente y extracción en el dispositivo de datos como equipaje o cancelación; resumen anual de estadísticas;
presencia en widgets, reloj y Mac. Fue finalista en los App Store Awards 2024.
→ *Aprender:* los avisos dentro de la línea de tiempo (en el punto exacto del conflicto) y los datos extraídos
mostrados como chips en la reserva.

**Airbnb (rediseño de 2025).** Estancias, servicios y experiencias como tres pilares al mismo nivel; un sistema
«dimensional» con iconos propios lúdicos y una interfaz animada; formas más suaves y redondeadas; la pestaña Viajes
pasa a ser un itinerario vivo con reservas, códigos de puerta e indicaciones. El equipo buscó que la app se sintiera
humana, con pequeñas sorpresas.
→ *Aprender:* la personalidad nace de un **juego de iconos propio** y de un itinerario vivo durante el viaje.
*No copiar:* su estilo 3D es su firma. El de TripLune será de línea y tinta (sellos, matasellos, atlas).

**Mindtrip.** Chat, mapa e itinerario combinados: en las pruebas de Afar, el chat a la izquierda y el plan con enlaces
de reserva a la derecha, con un mapa que muestra lugares recomendados, guardados y del itinerario. Guarda lugares desde
vídeos, artículos o capturas en colecciones y reserva con aprobación del usuario. Las reseñas piden un mapa del mundo y
más detalle en las tarjetas de lugar, y señalan respuestas lentas.
→ *Aprender:* lo que genera la IA se convierte en **objetos visuales** (mapas, listas, tarjetas), no en párrafos;
cada reserva pide aprobación explícita. *Evitar:* una portada dominada por el chat y tarjetas de lugar sin detalle.

**Wanderlog.** Documento e itinerario sobre el mapa en tres estados (documento completo, mitad y mitad, solo mapa);
lo que se añade aparece al instante en el mapa; planificar días por zonas; arrastrar y soltar. Las reseñas critican
el retraso al tocar días o chinchetas.
→ *Aprender:* el patrón de tres estados se resuelve en nativo con una hoja con `presentationDetents` sobre el mapa.
El retraso que critican confirma que la respuesta inmediata al tocar importa más que la decoración.

**Flighty.** Toma las convenciones de los paneles de salidas de los aeropuertos: una línea por vuelo y lo esencial
siempre a la vista. Apple describe el objetivo como una interfaz «boringly obvious». Sus Live Activities muestran
cuenta atrás de salida, insignia de puerta y un arco de progreso del vuelo; el «Passport» convierte vuelos y millas en
una obra compartible, con el grosor de la línea según la frecuencia de cada ruta; tiene detalles ocultos para quien
busca (arte que aparece con la luz apagada). El equipo dibuja unos 20 bocetos en papel antes de diseñar. En iOS 26
adoptó la barra de pestañas de cristal y una barra de acciones de vuelo.
→ *Aprender:* filas tipo panel de salidas con horas en cifras monoespaciadas para los transportes; cuenta atrás en la
Dynamic Island; un «pasaporte» anual como pieza para compartir; el color reservado para el estado.

### 3.2 Cultura impresa y cartográfica

**Revistas de viaje contemporáneas (p. ej. Cereal, Kinfolk).** Márgenes generosos, tipografía serif contenida,
fotografía grande con bordes blancos regulares, pocos colores y diálogos o citas en cursiva. Kinfolk revisó en su
rediseño de 2021 incluso su famoso blanco superior e inferior: el espacio en blanco es una decisión, no una plantilla.
→ *Para TripLune:* cada viaje se presenta como un **número de revista** (portada con nombre y fechas a modo de número),
cada día abre con un «despiece» editorial (foto a sangre + titular serif + pie con crédito) y los textos largos se leen
en serif.

**Postales vintage (large letter, linen).** Entre los años treinta y cincuenta, en Norteamérica, el nombre del lugar en
letras enormes dibujadas a mano, rellenas de escenas, sobre abanicos de bandas de color y papel con textura de lino
(Curt Teich fue el gran impresor del género).
→ *Para TripLune:* solo en **tarjetas para compartir y recuerdos**: el nombre del destino en serif muy grande usado como
máscara de una foto propia del usuario (`Text` como `mask` de la imagen), textura de papel muy suave, sello y matasellos.
Nunca en listas.

**Mapas ilustrados y pictóricos.** Cartela decorativa con el título, rosa de los vientos que indica la orientación,
viñetas de monumentos, flora, fauna y costumbres en los espacios vacíos, y monumentos dibujados a mano.
→ *Para TripLune:* una **vista Atlas** del viaje con una cartela (título, fechas, distancia), la rosa de los vientos
como glifo del botón de recentrar, glifos de categoría en lugar de chinchetas genéricas y líneas de ruta con trazo
cartográfico.

**Cuadernos de explorador.** Notas de campo con fecha, lugar, coordenadas y tiempo en la cabecera; bocetos y fotos
pegadas con cinta o esquineras; anotaciones a mano en el margen; medidas y distancias.
→ *Para TripLune:* cada entrada del diario lleva una **línea de cabecera de campo** (fecha · lugar · coordenadas · tiempo)
en cifras monoespaciadas y versalitas, fotos con esquineras discretas y, como opción, una anotación manuscrita corta.

### 3.3 Patrones sintetizados para TripLune

1. **La ruta es la columna vertebral:** una línea que une itinerario, mapa, reservas y recuerdos, y que cambia de trazo
   según el transporte.
2. **Capas inequívocas:** el contenido son copias fotográficas y papel (esquinas pequeñas, bordes blancos y sombras
   cálidas); la navegación es cristal redondo (cápsulas). La forma ya dice a qué capa pertenece cada cosa.
3. **El viaje como número de revista:** portada, despieces por día y pies de foto con crédito.
4. **Panel de salidas para lo urgente:** filas densas, horas monoespaciadas y el color reservado al estado.
5. **Fases lunares para el ciclo de vida:** idea → planificación → reservado → listo → en viaje → recuerdos, siempre
   con texto al lado.
6. **Lo que hace la IA se ve como objetos editables** (tarjetas, mapas, tablas), con aprobación y deshacer en un toque.
7. **Un momento memorable por flujo, no por pantalla:** el sello que cae al confirmar una reserva, la ruta que se
   dibuja al abrir el atlas.
8. **Para compartir, pieza de autor:** postal, pasaporte anual, recap. Ahí sí cabe la ornamentación.

**Antipatrones prohibidos:** degradados morados o «de IA»; brillos y halos; cristal en tarjetas, filas o textos;
cuadrículas de tarjetas idénticas; emojis como iconografía; tipografía manuscrita en información esencial; texturas
de papel por encima del 3 % de opacidad; imitar los iconos 3D de Airbnb o el aspecto de cualquier competidor.

---

## 4. Propuesta

### 4.1 Identidad «Lune»

- **Luna** (el nombre): marca el ciclo del viaje (fases), da el modo nocturno (cielo tinta y luz de luna) y es el
  glifo de marca (creciente + línea de ruta).
- **Rutas:** la línea discontinua de atlas es el elemento gráfico recurrente: separadores de sección, progreso,
  pantallas vacías, fondos de compartir.
- **Papel y tinta:** marfil y arena como superficies; azul tinta casi negro como texto; terracota como único acento
  fuerte; coral, salvia y luz de luna solo como rellenos de apoyo.

### 4.2 Tokens semánticos de color

Paleta construida con marfil cálido, arena, terracota, coral suave, oliva/salvia y azul profundo.

| Token | Rol | Claro | Oscuro | Claro (Aumentar contraste) | Oscuro (Aumentar contraste) |
|---|---|---|---|---|---|
| `bg.paper` | Fondo de pantalla («papel») | `#F7F2E8` | `#12161E` | = | = |
| `bg.surface` | Tarjetas y superficies de lectura | `#FFFCF5` | `#1B2029` | = | = |
| `bg.inset` | Grupos, campos y cabeceras de sección | `#EFE7D8` | `#0D1016` | = | = |
| `bg.elevated` | Tarjeta sobre tarjeta (solo oscuro) | `#FFFCF5` | `#242A35` | = | = |
| `fill.sand` | Chips neutros, cintas, etiquetas | `#E3D4BC` | `#3B3328` | = | = |
| `line.hairline` | Separadores decorativos (no informativos) | `#D6C8B0` | `#343B47` | más grueso | más grueso |
| `text.primary` (tinta) | Texto principal | `#1C2534` | `#F3EDE2` | = (ya AAA) | = (ya AAA) |
| `text.secondary` | Metadatos, subtítulos | `#575349` | `#BCB4A6` | `#45413A` | `#D6CFC2` |
| `text.tertiary` | Pies de foto, marcas de tiempo | `#6B655A` | `#9C9588` | `#4F4A42` | `#BDB6A9` |
| `accent.text` (terracota) | Enlaces, texto de acento, tinte del sistema (`AccentColor`) | `#A44628` | `#EE916C` | `#86361C` | `#F6AE90` |
| `accent.fill` | Relleno de la acción principal (etiqueta blanca) | `#A44628` | `#B4532F` | `#86361C` | `#8E3D21` |
| `fill.coral` | Resalte cálido (favoritos, momentos); texto encima en tinta | `#E9876B` | `#F09D84` | — | — |
| `fill.sage` | Naturaleza, calma; texto encima en tinta | `#A3B18F` | `#9FB08A` | — | — |
| `fill.moon` | Glifos lunares y destacados de marca | `#EDE3C8` | `#EFE4C6` | — | — |
| `atlas.blue` | Líneas de ruta, enlaces del mapa, información | `#1F3A5F` | `#9CBBE0` | — | — |
| `status.success` (oliva) | Confirmado, precio en vivo | `#4A6528` | `#A9C47F` | — | — |
| `status.warning` (ocre) | Estimado, revisar, horario justo | `#835600` | `#E6B35A` | — | — |
| `status.danger` (ladrillo) | Cancelado, caducado, error | `#A3352A` | `#F2907F` | — | — |
| `status.info` (azul) | Precio reciente, aviso neutro | `#24507E` | `#9CBBE0` | — | — |
| `on.accent` | Texto o símbolo sobre `accent.fill` | `#FFFFFF` | `#FFFFFF` | — | — |
| `on.fill` | Texto sobre coral, salvia, luna (también en oscuro) | `#1C2534` | `#1C2534` | — | — |

**Contrastes calculados (texto ≥ 4,5:1; AAA ≥ 7:1).**

| Par (modo claro) | Ratio | | Par (modo oscuro) | Ratio |
|---|---|---|---|---|
| tinta / papel | 13,80 | | tinta / papel | 15,55 |
| tinta / superficie | 15,03 | | tinta / superficie | 14,02 |
| secundario / papel | 6,87 | | secundario / papel | 8,81 |
| secundario / inset | 6,24 | | secundario / superficie | 7,95 |
| terciario / papel | 5,18 | | terciario / papel | 6,10 |
| terciario / inset (peor caso) | 4,70 | | terciario / superficie (peor caso) | 5,50 |
| terracota / papel | 5,40 | | terracota `#EE916C` / papel | 7,68 |
| terracota / inset (peor caso) | 4,90 | | terracota / superficie | 6,93 |
| blanco / `accent.fill` | 6,03 | | blanco / `accent.fill` `#B4532F` | 4,98 |
| azul atlas / papel | 10,29 | | azul atlas / papel | 9,14 |
| oliva (éxito) / papel | 5,91 | | éxito / papel | 9,39 |
| ocre (aviso) / papel | 5,71 | | aviso / papel | 9,45 |
| ladrillo (peligro) / papel | 6,07 | | peligro / papel | 7,83 |
| info / papel | 7,46 | | info / papel | 9,14 |
| tinta / coral | 5,97 | | tinta clara `#1C2534` / coral oscuro | 7,23 |
| tinta / salvia | 6,78 | | tinta clara / salvia oscura | 6,64 |
| tinta / arena | 10,57 | | tinta oscura / arena oscura | 10,66 |
| tinta / luna | 12,04 | | tinta clara / luna | 12,16 |
| Insignia éxito (texto sobre tinte 14 % / superficie) | 5,27 | | Insignia éxito (tinte 18 %) | 5,74 |
| Insignia aviso (14 %) | 5,09 | | Insignia aviso (18 %) | 5,86 |
| Insignia peligro (14 %) | 5,30 | | Insignia peligro (18 %) | 5,10 |
| Insignia info (14 %) | 6,49 | | Insignia info (18 %) | 5,63 |
| Insignia terracota (14 %) | 4,81 | | Insignia terracota (18 %) | 5,04 |

Variantes de Aumentar contraste (objetivo ≥ 7:1): secundario 9,09 / 11,70; terciario 7,87 / 9,00; terracota de texto
7,36 / 9,81; blanco sobre relleno 8,21 / 7,40 (claro / oscuro).

**Reglas que salen de los números:**
1. **Acento partido en oscuro.** No existe un único terracota oscuro que sirva a la vez como texto sobre la noche
   (necesita luminancia ≥ 0,21) y como relleno con etiqueta blanca (necesita ≤ 0,18). Por eso hay dos tokens:
   `accent.text` va en `AccentColor` (enlaces, interruptores, selección) y `accent.fill` se aplica explícitamente
   (`.tint(Lune.accentFill)`) en `.glassProminent` y en el botón principal. Hay que comprobar en el simulador el color
   que el sistema da a la etiqueta de `.glassProminent` con cada tinte.
2. **Coral, salvia y luna son rellenos**, nunca trazo ni texto sobre papel (2,31:1 y 2,04:1 no llegan ni al 3:1 de
   gráficos en claro). Las rutas e iconos que informan usan terracota, azul atlas u oliva (≥ 5:1).
3. **Insignias:** tinte al 14 % en claro y al 18 % en oscuro, con el color de estado como texto. Así pasan todas.
4. **Texto sobre fotos:** con una foto blanca en el peor caso, el blanco necesita una veladura negra de al menos
   **0,55** bajo el texto (4,74:1; con 0,60, 5,74:1; con 0,65, 7,00:1). La veladura del 35 % que sugiere Apple sirve
   para la legibilidad de los *controles de cristal*, que el sistema refuerza además; por sí sola no basta para texto
   (2,43:1). El `imageScrim` actual (0,65 abajo) ya es correcto.
5. **Teselas de categoría.** En claro: símbolo blanco sobre relleno oscuro (vuelo `#24507E` 8,32; estancia `#52662C`
   6,37; transporte `#1D625D` 7,10; actividad `#A44628` 6,03; restaurante `#7A3B5C` 8,05; compras `#835600` 6,37;
   otros `#575349` 7,67). En oscuro: tinte del 22 % sobre la superficie con el símbolo en la variante clara (vuelo
   `#9CBBE0` 5,14; estancia `#B5C78E` 5,43; transporte `#7CC4BB` 5,11; actividad `#EE916C` 4,62; restaurante `#E3A3C2`
   5,05; compras `#E6B35A` 5,32; otros `#BCB4A6` 4,99). Las categorías nunca se distinguen solo por color: siempre
   llevan su símbolo.
6. **Verificación de precios:** en vivo → éxito; reciente y visto en la web → info; estimado y a revisar → aviso;
   caducado → peligro; sin verificar → secundario neutro. Cada estado conserva además su símbolo.
7. **Implementación:** colorsets del catálogo con apariencias Light / Dark y la opción «High Contrast» para los tokens
   que la tienen. Así el sistema elige solo y el cristal se adapta (la HIG pide variantes claras, oscuras y de alto
   contraste para cualquier color propio).

### 4.3 Temas de destino

Un tema **no cambia la tinta ni las superficies de lectura**: solo tiñe el papel (≤ 5 %), sustituye el acento y aporta
un relleno de apoyo y un color de ruta. Las tablas de precios, reservas y textos largos se quedan con los tokens base.

| Tema | Papel claro | Acento (texto y relleno) | Relleno de apoyo | Ruta | Papel oscuro | Acento de texto oscuro | Relleno oscuro (blanco) | Apoyo oscuro | Ruta oscura |
|---|---|---|---|---|---|---|---|---|---|
| **Suiza** (alpino, azul hielo, verde bosque) | `#F3F5F2` | bosque `#2F5D4A` | hielo `#CFE1EA` | glaciar `#2B6A94` | `#10171A` | `#8CC7A8` | `#2F6B53` | `#2A3D47` | `#8EC3E6` |
| **Italia** (terracota, crema, oliva) | crema `#FAF3E4` | terracota `#A8432A` | oliva claro `#BCC294` | oliva `#55652B` | `#16130F` | `#EE9878` | `#B04B30` | `#3A3B26` | `#C7CF97` |
| **Japón** (tonos naturales, rojo suave, tinta) | washi `#F6F2EA` (tinta `#1B1B1D`) | rojo suave `#B23A33` | kinari `#D9CBB0` | índigo `#2D4467` | sumi `#131314` (tinta `#F2EEE8`) | `#EE8C80` | `#B23A33` | `#3A342B` | `#9DB2D6` |
| **Grecia** (azul mediterráneo, blanco cálido) | `#FBF9F4` | Egeo `#155A93` | cielo `#BFD9EC` | `#155A93` | `#0F151D` | `#8DBDEB` | `#1D65A3` | `#22354A` | `#8DBDEB` |
| **Marruecos** (arena, terracota) | arena `#F5ECDC` | arcilla `#A3401E` | azafrán `#E3B061` | zellige `#1D625D` | `#17130E` | `#EE9466` | `#A9461F` | `#4A3A20` | `#7CC4BB` |

Contrastes verificados por tema (claro / oscuro):

| Tema | Tinta/papel | Acento/papel | Blanco/relleno | Tinta/apoyo | Ruta/papel (≥ 3) | — | Tinta/papel | Acento/papel | Blanco/relleno | Tinta/apoyo | Ruta/papel |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Suiza | 14,05 | 6,88 | 7,54 | 11,45 | 5,33 | | 15,54 | 9,36 | 6,27 | 9,71 | 9,57 |
| Italia | 13,94 | 5,43 | 6,00 | 8,27 | 5,79 | | 15,89 | 8,29 | 5,39 | 9,83 | 11,29 |
| Japón | 15,40 | 5,30 | 5,92 | 10,74 | 8,81 | | 16,07 | 7,69 | 5,92 | 10,65 | 8,64 |
| Grecia | 14,64 | 6,85 | 7,20 | 10,52 | 6,85 | | 15,74 | 9,26 | 6,10 | 10,75 | 9,26 |
| Marruecos | 13,14 | 5,41 | 6,35 | 7,81 | 6,06 | | 15,87 | 7,98 | 5,86 | 9,40 | 9,22 |

**Regla para cualquier otro destino (por región y clima).**

1. **Familia de paisaje.** El backend asigna una familia a partir de la clasificación climática de Köppen y la altitud
   de las coordenadas del destino (o de una tabla por país o región como alternativa):

   | Familia | Disparador | Tonos candidatos (matiz OKLCH) |
   |---|---|---|
   | Alpina / montaña | E, D a más de 1.500 m | bosque 155°, glaciar 235° |
   | Mediterránea | Csa, Csb | terracota 38°, Egeo 250°, oliva 120° |
   | Árida / desierto | BWh, BWk, BSh, BSk | arcilla 40°, azafrán 75°, turquesa 185° |
   | Tropical | Af, Am, Aw | laguna 185°, palmera 150°, hibisco 20° |
   | Oceánica / templada | Cfb, Cfc | musgo 145°, pizarra 255°, brezo 345° |
   | Continental / urbana | Dfa, Dfb, Cfa | ladrillo 30°, pizarra 255°, latón 85° |
   | Nórdica / polar | Dfc, ET, EF | fiordo 230°, aurora 160° (poca croma) |
   | Monzónica húmeda | Cwa, Cwb | rojo suave 25°, índigo 260°, tonos naturales 80° |

   Las familias describen paisaje y clima, no estereotipos culturales. Los cinco temas curados de arriba tienen
   prioridad sobre la regla.
2. **Ajuste con la foto (opcional).** Se toma el matiz dominante de la foto de portada (media de área o k-means sobre
   una miniatura) y, si cae a ±25° de un tono de la familia, se usa ese matiz; si no, el de la familia.
3. **Luminosidad y croma fijas por rol, en OKLCH:**
   - papel claro L 0,965 · C 0,012; papel oscuro L 0,19 · C 0,012
   - acento (texto y relleno con blanco) L 0,48–0,50 · C ≤ 0,13
   - acento de texto oscuro L 0,78 · C ≤ 0,10
   - apoyo claro L 0,86 · C 0,06; apoyo oscuro L 0,33 · C 0,04
   - ruta = acento (claro) o acento de texto (oscuro)
   - Aumentar contraste: acento L 0,40; acento oscuro L 0,86

   Si un color cae fuera del gamut sRGB, se reduce la croma en pasos de 0,005 sin tocar L ni el matiz.
4. **Verificación obligatoria.** Se calcula el contraste de cada par; si alguno no pasa, se ajusta L en pasos de 0,01
   (más oscuro en claro, más claro en oscuro) hasta cumplir y, en último caso, se vuelve al tema base terracota.

**Prueba de la regla:** la simulé con los 72 matices de 0° a 355° (de 5 en 5) y **todos pasan sin ajustes**. Peor caso
por par: blanco/acento 5,64; acento/papel tintado 5,58; acento/superficie base 6,00; tinta/papel 13,80; acento
oscuro/papel oscuro 8,79; acento oscuro/superficie oscura 7,78; tinta/apoyo 9,79 (claro) y 10,25 (oscuro); acento como
gráfico sobre papel 5,11. Con los valores de Aumentar contraste: blanco/acento 8,79, acento/papel 7,98 y acento
oscuro/papel 11,64.

Implementación sugerida: un `struct DestinationTheme` con los roles anteriores, una pequeña utilidad OKLCH en Swift y un
test de Swift Testing que recorra los 360 matices y los cinco temas curados con `#expect(contrast >= 4.5)`. Sustituye
a `Lune.tripColor(hue:)`, que hoy usa HSB sin control de contraste.

### 4.4 Tipografía

Solo fuentes del sistema por defecto: Dynamic Type, Texto en negrita y tamaños ópticos sin coste, y sin peso extra
en el paquete. La HIG indica que New York se obtiene con `Font.Design.serif` y que las fuentes del sistema no deben
incrustarse en la app.

| Rol | SwiftUI | Uso |
|---|---|---|
| Display editorial | `.font(.system(.largeTitle, design: .serif, weight: .semibold))` | Nombre del destino, portada del viaje |
| Título editorial | `.system(.title2, design: .serif, weight: .semibold)` | «Día 3 · Lucerna», cabeceras de capítulo |
| Cita / entradilla | `.system(.title3, design: .serif).italic()` | Entradillas del destino y citas del diario |
| Lectura larga | `.system(.body, design: .serif)` + `.lineSpacing(4)` | Diario, guías y textos editoriales generados |
| Interfaz | `.body`, `.headline`, `.subheadline` (SF Pro) | Listas, formularios, chat, botones |
| Etiqueta / antetítulo | `.caption.weight(.semibold)` + `.textCase(.uppercase)` + `.tracking(1.2)` | «RESERVADO», «DÍA 3», sellos |
| Billete y matasellos | `.font(.headline.width(.expanded))` | «MAD → ZRH», cabeceras tipo billete |
| Datos densos | `.font(.subheadline.width(.condensed))` | Filas tipo panel de salidas |
| Cifras (precio, hora, cuenta atrás) | `.monospacedDigit()` + `.contentTransition(.numericText(value:))` | Totales, horarios, Live Activities |
| Códigos | `.system(.callout, design: .monospaced, weight: .medium)` | IATA, localizador, número de vuelo, coordenadas |
| Versalitas de campo | `.font(.footnote.lowercaseSmallCaps())` | Cabecera de campo del diario |

Reglas: los estilos de texto siempre con Dynamic Type (nada de tamaños fijos en textos que se leen); la serif nunca en
controles ni en botones; jerarquía consistente en tamaños de accesibilidad (pasar a disposición apilada con
`dynamicTypeSize.isAccessibilitySize`); se retira **SF Rounded** (hoy en `Font.display` y `luneTitle*`), que contribuye
al aspecto genérico.

Opcional, solo si el propietario lo aprueba (todas con **licencia SIL Open Font License 1.1**, comprobada en los ficheros
`OFL.txt` del repositorio `google/fonts`; exige incluir el aviso de licencia en *Ajustes › Licencias* y no vender la
fuente suelta):
- **Caveat** (Impallari Type, SIL OFL 1.1): anotaciones manuscritas cortas en recuerdos y postales, nunca para
  información esencial; con `Font.custom("Caveat", size: 20, relativeTo: .title3)` para que escale.
- **Fraunces** (Undercase Type, SIL OFL 1.1) o **Instrument Serif** (SIL OFL 1.1): solo si New York se queda corta para
  una portada muy expresiva. Mi recomendación es empezar con New York.

### 4.5 Iconografía

**SF Symbols para todo lo funcional:** modo `.hierarchical` en tinta o acento, peso igualado al texto contiguo y
escalado con Dynamic Type. Fases lunares del sistema (`moonphase.new.moon`, `moonphase.waxing.crescent`,
`moonphase.first.quarter`, `moonphase.waxing.gibbous`, `moonphase.full.moon`, `moonphase.waning.gibbous`…) para el
**ciclo del viaje**:

| Estado | Fase |
|---|---|
| Idea | luna nueva |
| Planificando | creciente |
| Reservado | cuarto creciente |
| Listo | gibosa creciente |
| En viaje | llena |
| Recuerdos | menguante |

Siempre con texto al lado: la fase refuerza, no sustituye.

**Glifos de marca propios (8–10, como símbolos personalizados de SF Symbols):**
1. Marca Lune (creciente atravesado por una ruta discontinua)
2. Sello de pasaporte (circular y rectangular)
3. Matasellos (círculo + ondas)
4. Esquina de postal con sello dentado
5. Línea de ruta con origen y destino
6. Rosa de los vientos mínima (recentrar)
7. Talón de billete
8. Chincheta con creciente (parada del viaje)
9. Esquinera de foto (álbum)
10. Brújula o cartela (vista Atlas)

**Construcción:** plantilla SVG exportada desde la app SF Symbols, tres pesos maestros para la interpolación, capas
para `.hierarchical`, y anotaciones de **Draw** (puntos guía de inicio y fin por trazado, con puntos intermedios en
trazados complejos) para animarlos con `.symbolEffect(.drawOn)` (`DrawOnSymbolEffect`, iOS 26). El *Variable Draw* de SF
Symbols 7 permite representar el progreso dibujando la línea de ruta por capas. Línea de 1,5 pt equivalente al peso
Regular, terminaciones redondeadas y sin rellenos 3D ni degradados. Las ilustraciones de estados vacíos y de destinos
sin foto siguen el mismo estilo de línea y tinta con un único relleno del tema; pueden dibujarse en `Canvas` (curvas de
nivel, ruta, luna) sin recursos externos. Sustituyen al degradado `dusk`.

### 4.6 Movimiento

**Principios:**
1. **El movimiento viaja:** las cosas se desplazan a lo largo de rutas. Las líneas se dibujan (`trim` de 0 a 1 en
   0,8–1,2 s) y las chinchetas aparecen en orden.
2. **Física de papel en el contenido:** asentamiento suave, sin rebote (`.smooth(duration: 0.35)`). La física líquida
   es del cristal y la pone el sistema.
3. **Un momento por flujo:** el sello cae al confirmar una reserva (escala 1,15 → 1, giro −6° → −3°, `.spring(duration:
   0.5, bounce: 0.25)` + `.sensoryFeedback(.success, …)`), la ruta se dibuja al abrir el Atlas y se revela la portada
   del recap. Nada de animaciones en interacciones frecuentes (la HIG lo desaconseja).
4. **Siempre interrumpible:** nunca bloquear la interacción esperando a una animación.
5. **Continuidad espacial:** foto → detalle con `matchedTransitionSource(id:in:)` + `navigationTransition(.zoom(sourceID:in:))`;
   chincheta → tarjeta con morph de cristal; precios con `contentTransition(.numericText(value:))`.
6. **Parallax mínimo:** `scrollTransition` en las portadas con un desplazamiento ≤ 8 % y sin escalar el texto.

Tokens de animación: `quick` = `.snappy(duration: 0.25)` (selección), `standard` = `.smooth(duration: 0.35)`
(navegación interna), `expressive` = `.spring(duration: 0.5, bounce: 0.25)` (solo el momento del flujo).

**Reducir movimiento** (`@Environment(\.accessibilityReduceMotion)`; la documentación pide evitar animaciones grandes,
sobre todo las que simulan tercera dimensión):

| Animación | Con Reducir movimiento |
|---|---|
| Zoom foto → detalle, morph de cristal | Fundido; o `glassEffectTransition(.identity)` / animación `nil` |
| Línea de ruta que se dibuja | Aparece completa con un fundido de 0,2 s |
| Sello que cae | Fundido sin escala ni giro; se mantiene la vibración |
| Parallax, Ken Burns, cámara del mapa en vuelo | Desactivados (el mapa ya lo respeta) |
| Recap en vídeo con reproducción automática | En pausa, con botón de reproducir |
| `symbolEffect` decorativos | Desactivados; los informativos se sustituyen por un cambio de estado estático |

**Reducir transparencia:** el cristal del sistema se adapta solo; las veladuras y texturas propias pasan a superficies
sólidas. **Aumentar contraste:** variantes «High Contrast» de los colorsets y separadores más gruesos.

### 4.7 Superficies y forma

- **Papel:** superficies sólidas marfil; textura de grano opcional, estática y ≤ 3 % de opacidad, que se desactiva con
  Aumentar contraste.
- **Formas por capa:** contenido como papel y copias fotográficas (radio 16–20 en tarjetas; fotos tipo copia con radio
  4–6 y borde marfil de 6–8 pt); navegación como cápsulas de cristal; `ConcentricRectangle` junto a los bordes del
  dispositivo y de las hojas.
- **Sombras cálidas** en claro (color `#3B2A14`, opacidad 0,08, radio 8, y 2); en oscuro sin sombra y con filete.
- **Variedad editorial en lugar de tarjetas idénticas:**
  - despiece a sangre para destinos y días
  - collage de tamaños mixtos para recuerdos
  - filas de libro de cuentas para el dinero
  - talones de billete para las reservas
  - línea de tiempo con ruta para el itinerario
  - panel de salidas para los transportes del día
- **Ornamento con límite:** marcos de postal, perforaciones de sello y matasellos solo en compartir, recuerdos y la
  confirmación de reserva.

---

## 5. Aplicación pantalla por pantalla (resumen)

| Pantalla | Cristal | Papel y contenido | Momento |
|---|---|---|---|
| Inicio | Barra de pestañas; botones `.glass(.clear)` sobre la portada del viaje activo | Portada de número de revista, «Lo siguiente» en fila tipo panel | Fase lunar del viaje |
| Explorar | `Tab(role: .search)`, filtros flotantes | Despieces de destino con serif y crédito de foto | — |
| Detalle del viaje | Barra de herramientas agrupada (`ToolbarSpacer`), selector de sección | Línea de tiempo con ruta; avisos en el punto del conflicto | Dibujo de la ruta al abrir el Atlas |
| Mapa / Atlas | Contenedor de controles; tarjeta inferior como hoja con *detents* | Cartela del viaje; glifos de categoría | Rosa de los vientos para recentrar |
| Asistente | Compositor con `safeAreaBar` | Mensajes y componentes de IA en papel; botones internos sólidos | — |
| Reservas y pago | Hoja del sistema; una sola `.glassProminent` | Talones de billete; totales en cifras monoespaciadas | Sello al confirmar |
| Hoy (en viaje) | `tabViewBottomAccessory` con el siguiente paso; botón flotante «Navegar» | Panel de salidas del día; tiempo | Live Activity con cuenta atrás |
| Recuerdos | Controles del visor `.glass(.clear)` | Diario en serif con cabecera de campo; collage | Postal y recap para compartir |
| Onboarding | Botón de continuar | Atlas ilustrado en `Canvas` (sin degradado) | Fases lunares como progreso |

---

## 6. Siguientes pasos en el código (propuesta, sin aplicar)

1. Nuevos colorsets semánticos con variantes Light / Dark / High Contrast; `AccentColor` = `accent.text`; retirar
   `Lune.dusk` y `Lune.night` como rellenos (dejar `night` solo como cielo de marca) y `tripColor(hue:)`.
2. Reasignar los colores de `EventKind`, `BookingStatus` y `Verification` (hoy laguna, oro y colores del sistema que
   fallan) a los tokens de §4.2.
3. `Font.display` y `luneTitle*` en serif; añadir `Font.lune.eyebrow`, `.ticket` y `.codes`.
4. Estilos de botón de papel para el contenido; sustituir `.buttonStyle(.glass)` dentro de las tarjetas de IA y de
   ofertas; mantener el cristal en controles flotantes y sobre fotos.
5. `DestinationTheme` + utilidad OKLCH + test de contraste (Swift Testing) que recorra los temas y los 360 matices.
6. Glifos de marca como símbolos personalizados con anotaciones Draw; ilustraciones de estados vacíos en `Canvas`.
7. Auditoría de accesibilidad en el simulador con Reducir movimiento, Reducir transparencia, Aumentar contraste y
   el tamaño de texto AX5, con capturas como prueba.

---

## 7. Fuentes

**Liquid Glass (web):**
[Documentación](https://liquidglass.onemorethink.dev/docs) ·
[llms.txt](https://liquidglass.onemorethink.dev/llms.txt) ·
[llms-full.txt](https://liquidglass.onemorethink.dev/llms-full.txt)

**Apple:**
[Applying Liquid Glass to custom views](https://developer.apple.com/documentation/SwiftUI/Applying-Liquid-Glass-to-custom-views) ·
[Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) ·
[glassEffect(_:in:)](https://developer.apple.com/documentation/swiftui/view/glasseffect(_:in:)) ·
[Glass](https://developer.apple.com/documentation/swiftui/glass) ·
[GlassEffectContainer](https://developer.apple.com/documentation/swiftui/glasseffectcontainer) ·
[GlassEffectTransition](https://developer.apple.com/documentation/swiftui/glasseffecttransition) ·
[glass(_:)](https://developer.apple.com/documentation/swiftui/primitivebuttonstyle/glass(_:)) ·
[scrollEdgeEffectStyle(_:for:)](https://developer.apple.com/documentation/swiftui/view/scrolledgeeffectstyle(_:for:)) ·
[safeAreaBar](https://developer.apple.com/documentation/swiftui/view/safeareabar(edge:alignment:spacing:content:)) ·
[backgroundExtensionEffect()](https://developer.apple.com/documentation/swiftui/view/backgroundextensioneffect()) ·
[tabViewBottomAccessory(content:)](https://developer.apple.com/documentation/swiftui/view/tabviewbottomaccessory(content:)) ·
[sharedBackgroundVisibility(_:)](https://developer.apple.com/documentation/swiftui/toolbarcontent/sharedbackgroundvisibility(_:)) ·
[ConcentricRectangle](https://developer.apple.com/documentation/swiftui/concentricrectangle) ·
[DrawOnSymbolEffect](https://developer.apple.com/documentation/symbols/drawonsymboleffect) ·
[HIG Materials](https://developer.apple.com/design/human-interface-guidelines/materials) ·
[HIG Color](https://developer.apple.com/design/human-interface-guidelines/color) ·
[HIG Typography](https://developer.apple.com/design/human-interface-guidelines/typography) ·
[HIG Motion](https://developer.apple.com/design/human-interface-guidelines/motion) ·
[WWDC25 · What's new in SF Symbols 7](https://developer.apple.com/videos/play/wwdc2025/337/) ·
[Annotating custom SF Symbols](https://developer.apple.com/documentation/technologyoverviews/annotating-custom-sf-symbols.md)

**Apps:**
- Polarsteps: [App Store](https://apps.apple.com/us/app/polarsteps-travel-tracker/id947925763) ·
  [Summer 2025 release](https://www.polarsteps.com/news/polarsteps-summer-2025-release-is-here) ·
  [Enfoque de diseño destacado por Apple](https://www.polarsteps.com/news/apple-spotlights-polarsteps-as-one-of-its-most-loved-travel-apps-and-applauds-its-design-approach) ·
  [Nuevo diseño del paso](https://support.polarsteps.com/hc/en-us/articles/27359026422930-How-to-use-the-new-step-design-video)
- Stippl: [App Store](https://apps.apple.com/app/id6443617088)
- Tripsy: [App Store](https://apps.apple.com/us/app/-/id1429967544) · [9to5Mac](https://9to5mac.com/2025/02/20/tripsy-trip-planner/)
- Airbnb: [It's Nice That](https://www.itsnicethat.com/articles/airbnb-app-redesign-140525) ·
  [9to5Mac](https://9to5mac.com/2025/05/13/airbnb-app-redesign-services-experiences-originals/)
- Mindtrip: [App Store](https://apps.apple.com/app/mindtrip-ai-travel-companion/id6503107567) ·
  [Afar](https://www.afar.com/magazine/we-tested-ai-travel-planning-apps-here-are-the-3-that-actually-worked) ·
  [TechCrunch](https://techcrunch.com/2023/09/07/mindtrip-ai-travel-agent/)
- Wanderlog: [App Store](https://apps.apple.com/us/app/wanderlog/id1476732439) ·
  [Lanzamiento en Product Hunt](https://ship.producthunt.com/p/wanderlog/wanderlog-for-ios-and-android) ·
  [Travel maps](https://wanderlog.com/travel-maps)
- Flighty: [Behind the Design (Apple)](https://developer.apple.com/news/?id=970ncww4) ·
  [App Store](https://apps.apple.com/us/app/flighty-live-flight-tracker/id1358823008)

**Cultura impresa:**
[Large-letter postcard (Wikipedia)](https://en.wikipedia.org/wiki/Large-letter_postcard) ·
[Smithsonian: «Greetings from»](https://www.smithsonianmag.com/travel/immigrant-story-behind-classic-greetings-from-postcards-180970894/) ·
[Collectors Weekly](https://collectorsweekly.com/articles/when-postcards-made-every-town-seem-glamorous) ·
[Pictorial map (Wikipedia)](https://en.wikipedia.org/wiki/Pictorial_map) ·
[David Rumsey: cartouches](https://www.davidrumsey.com/blog/2010/2/25/cartouches-decorative-map-titles) ·
[Kinfolk: rediseño de Alex Hunting (It's Nice That)](https://itsnicethat.com/articles/alex-hunting-studio-kinfolk-graphic-design-211117) ·
[Kinfolk: rediseño del décimo aniversario (It's Nice That)](https://itsnicethat.com/news/kinfolk-tenth-anniversary-redesign-schick-toikka-publication-graphic-design-230621) ·
[Cereal (Studio Faculty)](https://www.studiofaculty.com/work/cereal-magazine)

**Licencias de fuentes:** `google/fonts` → `ofl/caveat/OFL.txt`, `ofl/fraunces/OFL.txt` y `ofl/instrumentserif/OFL.txt`
(SIL Open Font License 1.1).
