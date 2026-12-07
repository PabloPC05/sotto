# Especificación de Globo

Globo es un teclado de dictado para iPhone, ligero, inspirado en el teclado de
[hex](https://github.com/anomalyco/hex) (MIT). La diferencia que justifica el proyecto:
**al cambiar a Globo con el botón del globo, empieza a grabar al instante**, sin pulsar
«Dictar», y **lo que dices se escribe en el campo según lo dices**, formateado con lo que
hay antes y después del cursor. No hay botón de confirmar: ⏸ pausa y el micrófono vuelve a
abrirse en el mismo teclado.

Por qué no basta con hex: su teclado completo (el que trae por defecto) no tiene
arranque automático, solo la barra de dictado; y su modo «al cambiar» adivina si has
cambiado de teclado y falla justo en el caso normal (el primer cambio a hex en un campo
que abrió otro teclado), además de esperar 0,8 s. Ver `ios/docs/keyboard.md`, sección
«Auto-start», en el repo de hex.

## Flujo

1. Estás escribiendo con el teclado de Apple. Pulsas 🌐 y sale Globo.
2. Globo pide el micro nada más aparecer. Mientras no llega audio enseña «Abriendo
   micro…»; con el primer búfer real pasa a «Escuchando», con un toque háptico, el
   medidor de nivel y el tiempo. Lo que Apple todavía no da por final se ve en una línea,
   en gris claro: eso aún no está escrito.
3. Cada vez que Apple cierra un tramo, ese tramo se formatea con lo que hay antes y
   después del cursor en ese momento y se escribe en el acto (`textDocumentProxy.insertText`).
   El texto aparece según lo dices y no hay nada que confirmar.
4. ⏸ pausa: cierra el micro, deja que el reconocedor termine de escribir lo último y se
   queda en Globo, en el mismo campo. El botón pasa a un micrófono y se sigue dictando sin
   cambiar de teclado. Si Globo corta solo tras un silencio, o no oye nada, hace lo mismo:
   pausa.
5. No hay ✕: lo dicho ya está escrito y ⌫ es la forma de corregirlo.
6. Si sales de Globo mientras graba (pulsando 🌐 otra vez o cerrando el teclado), se
   escribe primero el tramo provisional que quede, formateado, porque en
   `viewWillDisappear` el `textDocumentProxy` todavía vale, y el reconocedor sigue
   terminando a solas para escribir también la última frase (ver «Salir con 🌐»).
7. Si el dictado no puede funcionar (sin Acceso completo, sin permiso de micrófono, sin el
   modelo del idioma o con cualquier fallo), el teclado lo dice en una línea, el botón pasa
   a «Dictar» para reintentar y 🌐 sigue funcionando: nunca se queda en un callejón sin
   salida. Globo no escribe letras; no hay teclado QWERTY a propósito.

Como ya no cambia solo de teclado, Globo se queda como teclado actual y «empezar al
aparecer» equivale a «empezar al cambiar a él». Si un campo se abre con Globo ya elegido,
también empieza a grabar; es lo esperado.

## Arquitectura

| Pieza | Lenguaje | Qué hace |
| --- | --- | --- |
| `core/` | Rust, sin dependencias | Corte por silencio y medidor, formato del texto, máquina de estados del teclado. Se prueba en Linux con `cargo test`. |
| `core/include/globo.h` | C | El contrato entre Rust y Swift. Es la fuente de verdad. |
| `ios/GloboKeyboard/` | Swift + UIKit | La extensión de teclado: interfaz, captura de audio, reconocimiento de voz de Apple, llamadas al núcleo. |
| `ios/Globo/` | Swift + SwiftUI | La app contenedora: puesta en marcha, permisos, descarga del idioma, ajustes y un campo de prueba. |
| `ios/project.yml` | XcodeGen | Genera `Globo.xcodeproj` (no se versiona). |
| `scripts/build-xcframework.sh` | bash | Compila el núcleo para iPhone y simulador y crea `ios/Frameworks/GloboCore.xcframework`. |

Lo que tiene que estar en Swift es lo que solo existe en Swift: la clase del teclado
(`UIInputViewController`), WebKit y `SpeechAnalyzer`. Todo lo demás va al núcleo en Rust.

Requisitos: iOS 26.0 o posterior (por `SpeechAnalyzer`), Xcode 26, iPhone.

## Núcleo en Rust (`core/`)

Sin dependencias externas. Módulos sugeridos: `audio.rs`, `format.rs`, `machine.rs` y
`ffi.rs` (solo las funciones `extern "C"`, finas, que validan punteros y delegan).
Ninguna función exportada puede entrar en pánico hacia C: punteros nulos y UTF-8
inválido se toleran (se trata como vacío). `cargo clippy -- -D warnings` limpio.

### Audio (`GloboAudio`)

- Entrada: PCM16 mono a `sample_rate`.
- Por bloques de 20 ms: energía RMS en dBFS. Es voz si supera un umbral adaptativo:
  ruido de fondo estimado (mínimo seguido, que sube despacio) + 12 dB, con un mínimo
  absoluto de -50 dBFS. Hace falta voz en al menos 3 bloques seguidos (60 ms) para dar
  `heard_speech`.
- `level`: 0..1 a partir del dBFS (-60 → 0, -10 → 1), con subida rápida y bajada lenta
  (ataque ~1 bloque, caída ~300 ms), para un medidor que no tiemble.
- Veredictos según la cabecera; con el valor 0, cada corte está desactivado. Un corte
  devuelto se mantiene en las siguientes llamadas.
- `elapsed_ms` según las muestras metidas, no según el reloj.
- Pruebas con señales sintéticas: silencio, ruido blanco bajo, tono o ruido fuerte
  simulando voz, voz y luego silencio, ruido de fondo que sube, bloques de tamaños
  raros (1, 7, 1024, 4096 muestras).

### Formato del texto (`globo_format`)

Entrada: la transcripción final de Apple, ya con mayúsculas y puntuación casi siempre.
Salida: lo que se inserta. Reglas, en este orden:

1. Recortar espacios, juntar espacios repetidos (sin tocar saltos de línea).
2. Puntuación hablada, si `spoken_punctuation` (español e inglés; el idioma sale de
   `language`, y si no es `es` ni `en`, este paso no hace nada):
   - Español: «coma», «punto y coma», «dos puntos», «punto y seguido», «punto y aparte»
     (→ `.` + salto de línea), «punto final», «punto», «signo de interrogación» /
     «abrir interrogación» / «cerrar interrogación», «signo de exclamación» / «abrir
     exclamación» / «cerrar exclamación», «puntos suspensivos», «abrir comillas» /
     «cerrar comillas», «abrir paréntesis» / «cerrar paréntesis», «guion bajo» (`_`),
     «guion», «nueva línea», «nuevo párrafo». Un `?` o `!` dictado abre la frase con
     `¿`/`¡` si no la abre ya.
   - Inglés: «comma», «period», «full stop», «question mark», «exclamation mark» /
     «exclamation point», «colon», «semicolon», «ellipsis», «open quote» / «close
     quote», «open paren» / «close paren», «underscore» (`_`), «dash», «hyphen», «new line»,
     «new paragraph».
   - Sin distinguir mayúsculas, y absorbiendo la coma o el punto que el reconocedor
     haya pegado al nombre («hola, coma, adiós» → «hola, adiós»; nunca «,,»).
   - Salvaguardas para no romper prosa: no se convierte si va detrás de un artículo,
     posesivo o demostrativo («el punto», «un punto», «mi coma», «the period», «a
     comma») ni si sigue «de»/«of» («punto de vista», «period of time»). «punto» y
     «period» solos solo se convierten al final del texto o seguidos de una palabra
     que empiece en mayúscula Entre dos números («tres coma cinco», «3 punto 5») no se
     convierte nada.
   - Tras convertir: sin espacio antes de `, . ; : ? ! … ) »` ni después de `( ¿ ¡ «`, un
     espacio después de `, ; :` y de los finales de frase si sigue texto, y mayúscula
     tras `. ? ! …` y tras un salto de línea.
3. Mayúscula inicial si el cursor está al principio de una frase: `context_before`
   vacío, o que acaba (ignorando espacios) en `. ? ! …` o en salto de línea. No se pone
   minúscula en mitad de frase (estropearía nombres propios).
4. Espacio delante si `context_before` no está vacío y no acaba en espacio, salto de
   línea, `( ¿ ¡ « " '` ni `/`, y el texto no empieza por `, . ; : ? ! …`.
5. Espacio detrás si `context_after` empieza por letra o número.
6. Si después de todo queda vacío o solo signos sin letras ni números, devolver "".

Pruebas de tabla para cada regla y cada salvaguarda, en los dos idiomas, con cadenas
con tildes, ñ, emoji y saltos de línea.

### Máquina de estados (`GloboMachine`)

Estados y eventos de la cabecera, para el dictado directo: el texto se escribe tramo a
tramo, así que las acciones no insertan texto al terminar. Transiciones (lo que no aparece
no hace nada):

| Estado | Evento | Nuevo estado | Acciones |
| --- | --- | --- | --- |
| IDLE, PAUSED, ERROR | APPEAR | STARTING si `auto_start`, si no igual | START_CAPTURE si `auto_start` |
| IDLE, PAUSED, ERROR | TAP_RESUME | STARTING | START_CAPTURE |
| STARTING | CAPTURE_STARTED | RECORDING | HAPTIC |
| STARTING, RECORDING | CAPTURE_FAILED | ERROR | DISCARD |
| STARTING | TAP_PAUSE | PAUSED | DISCARD (aún no había audio) |
| RECORDING | TAP_PAUSE, AUTO_STOP | FINISHING | STOP_CAPTURE |
| FINISHING | TRANSCRIPT_READY, TRANSCRIPT_EMPTY | PAUSED | ninguna (el texto ya está escrito) |
| FINISHING | TRANSCRIPT_FAILED | ERROR | ninguna |
| STARTING, RECORDING, FINISHING | DISAPPEAR | IDLE | INSERT_TEXT, DISCARD |
| IDLE, PAUSED, ERROR | DISAPPEAR | igual | ninguna |

Las acciones se ejecutan en este orden: INSERT_TEXT (escribe lo que quede en la línea
provisional, con el `textDocumentProxy` todavía vivo), DISCARD o STOP_CAPTURE,
START_CAPTURE y HAPTIC. En el teclado, el DISCARD que llega de un DISAPPEAR no tira la
transcripción: cierra el micro y deja que el reconocedor termine a solas (ver «Salir
con 🌐»). La máquina no tiene acción de cambiar de teclado: Globo nunca se va solo, se
sale con 🌐 (`handleInputModeList`), con el globo del sistema en los iPhone sin botón de
inicio, o cerrando el teclado.

Pruebas: la tabla entera, más los eventos que no tocan en cada estado (devuelven NONE
y no cambian nada), un evento desconocido (número fuera de rango) y un dictado completo
que pausa y sigue.

## Teclado (`ios/GloboKeyboard/`)

`KeyboardViewController: UIInputViewController`, solo UIKit (nada de SwiftUI en la
extensión: memoria). Límite de memoria de un teclado: unos 60-90 MB; mantenerlo bajo.

### Interfaz

Alto fijo de 127 pt, colores del sistema (claro y oscuro), textos en español. Una sola vista:
la barra de dictado de hex. Globo no escribe letras; el botón 🌐 es el de «dicta y pega».

- Arriba, en 16 pt: una línea con el tramo provisional, en gris claro y cortada por la
  izquierda si no cabe, o el mensaje de estado («Abriendo micro…», «Escuchando»,
  «Transcribiendo…», «En pausa», «No te he oído», el error). Lo ya escrito no se repite ahí:
  está en el campo. A la derecha, el tiempo `0:07` en gris y cifras de ancho fijo.
- En medio, 44 pt: un pozo redondeado con las bolitas que siguen la voz (`DotScopeView`, a
  30 fps como mucho con `CADisplayLink`) y un botón redondo y azul: ⏸ de 44 pt mientras
  arranca o graba, un micrófono cuando está en pausa y la pastilla «Dictar» en reposo o tras
  un fallo. Mientras termina la transcripción, el botón se desactiva.
- Abajo, 42 pt: `ES`/`EN`, ⌫ (se repite si se mantiene), espacio, ↵ (con el nombre de
  `textDocumentProxy.returnKeyType`: «Buscar», «Listo», «Ir») y 🌐, que abre la lista de
  teclados con `handleInputModeList(from:with:)`. El globo sale cuando
  `needsInputModeSwitchKey` (iPhone con botón de inicio); en los demás lo pone iOS debajo del
  teclado.

No hay ✓ ni ✕, y no es un olvido: lo dicho se escribe solo y ⌫ corrige.

Look: los keycaps son los del teclado de Apple (42 pt de alto, 6 de hueco, 11 entre filas,
6,5 a los lados, esquinas de 8,5 y sombra de 1 pt de día). La barra y los botones redondos
siguen la barra de dictado de hex. El fondo no se pinta: es el `UIInputView` de estilo
teclado del sistema, y las teclas llevan encima su cristal.

HIG: el clic de las teclas lo pone `GloboKeyButton` (`UIDevice.playInputClick()`); para que
suene, la vista de entrada —`GloboInputView`, cambiada en `loadView()`— es la que adopta
`UIInputViewAudioFeedback`, como en hex. Todas las teclas llevan `accessibilityLabel`
(⏸ «Pausar dictado», el micro «Seguir dictando», «Dictar», ⌫, ↵, ES/EN, 🌐, espacio) y
`accessibilityTraits` con `.keyboardKey`; el botón principal y las teclas de la fila de 44 pt
de lado cumplen el mínimo de toque, y la barra mide 44 pt de alto. El
aspecto claro u oscuro sale de `textDocumentProxy.keyboardAppearance` sobre
`overrideUserInterfaceStyle` (con `.default`, del sistema), y el cambio de rasgos repinta la
paleta.

### Captura de audio

iOS no deja grabar con `AVAudioSession`/`AVAudioEngine` dentro de un teclado. Hex lo
resuelve con un `WKWebView` oculto que llama a `getUserMedia` (en el repo de hex:
`ios/HEXKeyboard/KeyboardWebCapture.swift`, MIT; se puede adaptar citándolo). Lo
esencial:

- `WKWebViewConfiguration` con `allowsInlineMediaPlayback = true` y
  `mediaTypesRequiringUserActionForPlayback = []`; vista de 2×2 pt, `alpha` 0.02,
  añadida a la jerarquía del teclado; `loadHTMLString(pagina, baseURL:
  URL(string: "https://globo.local/"))` para que sea contexto seguro.
- `WKUIDelegate.webView(_:requestMediaCapturePermissionFor:initiatedByFrame:type:decisionHandler:)`
  concede solo `.microphone`.
- La página: `getUserMedia({audio: {channelCount: 1, echoCancellation: false,
  noiseSuppression: false, autoGainControl: false}})`, `AudioContext({sampleRate: 16000})`,
  `ScriptProcessor` de 1024 muestras, Float32 → Int16, base64, y `postMessage` por un
  `WKScriptMessageHandler` (`{type: "started"}`, `{type: "pcm", data}`,
  `{type: "error", message}`, `{type: "stopped"}`). Al parar, `track.stop()` en todas
  las pistas para que se apague el punto naranja.
- Para que arranque rápido: crear el web view y cargar la página en `viewDidLoad`, sin
  pedir el micro; en `viewWillAppear` mandar el evento APPEAR y, si la máquina pide
  START_CAPTURE, llamar a `start()` (si la página aún no ha cargado, arrancar al
  terminar de cargar).
- Si el proceso de WebKit muere (`webViewWebContentProcessDidTerminate`), recrear el
  web view y tratarlo como CAPTURE_FAILED si estaba grabando.
- Hace falta Acceso completo (`RequestsOpenAccess = true`; comprobar `hasFullAccess`) y
  el permiso de micrófono concedido desde la app contenedora. Sin cualquiera de los dos,
  CAPTURE_FAILED con un mensaje que diga qué falta y que se arregla en la app Globo.

Cada búfer PCM: a `globo_audio_push` (si devuelve un corte, evento AUTO_STOP) y al
reconocedor.

### Reconocimiento de voz

`SpeechAnalyzer` + `SpeechTranscriber` de iOS 26, en el propio teclado, en el
dispositivo. Referencia de uso en hex: `ios/HEXKeyboard/AppleLiveTranscriber.swift` y
`ios/HEXShared/AppleSpeechModule.swift`.

- `SpeechTranscriber(locale:transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])`
  con el locale del ajuste (`SpeechTranscriber.supportedLocale(equivalentTo:)`). Si
  `SpeechTranscriber.isAvailable` es false o no soporta el idioma, `DictationTranscriber`.
- En START_CAPTURE se crea el analizador y su `AsyncStream<AnalyzerInput>`; cada búfer
  se convierte de Int16 16 kHz mono a `SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:)`
  con `AVAudioConverter` y se mete al stream.
- Los resultados provisionales (`onLive`) van solo a la línea de arriba y no se escriben.
  Cada resultado final (`onFinal`) va al teclado, que lo pasa por `globo_format` con el
  `documentContextBeforeInput`/`AfterInput` del momento y lo escribe con
  `textDocumentProxy.insertText`. Así el espacio y la mayúscula salen bien respecto a lo
  que ya está en el campo.
- En STOP_CAPTURE: `finish()` del stream y `finalizeAndFinishThroughEndOfInput()`. Los
  tramos que falten salen por `onFinal` y se escriben; al final `onOutcome` dice solo si se
  entendió algo, sin texto: `.heard` → TRANSCRIPT_READY, `.empty` → TRANSCRIPT_EMPTY y la
  app dice «No te he oído». Nada se inserta dos veces.
- En DISCARD: cancelar la tarea del analizador y tirar lo acumulado.
- Si el modelo del idioma no está instalado (`AssetInventory.status`), CAPTURE_FAILED
  con «Abre Globo para descargar el español» (la descarga se hace en la app).
- Nada de audio a disco ni a la red.

### Salir con 🌐

Salir no tira lo último que se ha dicho. En `viewWillDisappear` el teclado manda DISAPPEAR,
escribe la línea provisional (lo que el proxy acepta con seguridad, porque todavía vale) y
en vez de cancelar el reconocedor —el DISCARD de la máquina— lo deja terminar a solas:
`finish()` suelta el último tramo y sus `onFinal` siguen escribiendo en el campo.

El primer tramo final del vaciado cubre lo que ya estaba escrito a medias, así que antes de
escribirlo se borra el texto provisional (un `deleteBackward` por carácter de lo insertado) y
se inserta el tramo entero, formateado; los siguientes se escriben tal cual. El vaciado dura
como mucho 2,5 s: pasado ese plazo, o si el teclado vuelve a aparecer, se cancela el
reconocedor. Es lo mejor que se puede hacer: si iOS cierra el `textDocumentProxy` al
desaparecer el teclado, los borrados y las escrituras no hacen nada y se queda el texto
provisional, que es más que perder la frase entera.

## App contenedora (`ios/Globo/`)

SwiftUI, una sola pantalla con lista:

- **Puesta en marcha**, con una marca verde en lo que ya está hecho:
  1. Permitir el micrófono (`AVAudioApplication.requestRecordPermission`).
  2. Descargar el idioma (`AssetInventory.assetInstallationRequest(supporting:)` →
     `downloadAndInstall()`, con progreso), para el idioma elegido.
  3. Añadir el teclado: Ajustes › General › Teclado › Teclados › Añadir › Globo. Botón que
     abre `UIApplication.openSettingsURLString`, y una línea que cuenta el flujo: al cambiar
     con 🌐 empieza a dictar, lo dicho se escribe según se dice y ⏸ lo pausa sin salir.
  4. Permitir acceso completo, en el mismo sitio: se dice que es lo que necesita el teclado
     para llegar al micrófono, y que sin él no puede dictar.
- **Privacidad**: tres líneas fijas (`SetupView.privacyNotes`) que dicen que la voz se
  transcribe en el propio iPhone, que no se guarda ni se envía, que no hay red, publicidad
  ni seguimiento, y que el teclado no se usa en campos de contraseña ni de teléfono.
- **Ajustes** (en el App Group, ver abajo): idioma, pausar solo tras un silencio (No /
  1,5 s / 2,5 s), puntuación hablada, empezar a grabar al aparecer.
- **Prueba**: un `TextField` para probar el teclado sin salir de la app.

## Ajustes compartidos

`UserDefaults(suiteName: "group.com.ppardocotos.globo.beta")` (sale de la clave
`GloboAppGroup` del Info.plist; ver «Identificadores y firma»), leídos por el teclado en
cada `viewWillAppear` (con Acceso completo puede leer el App Group).

| Clave | Tipo | Por defecto |
| --- | --- | --- |
| `language` | String | `es-ES` (`en-US` es la otra opción) |
| `autoStart` | Bool | true |
| `silenceStopMs` | Int | 0 (no pausa solo) |
| `spokenPunctuation` | Bool | true |

Además, `microphoneAllowed` (Bool), que no es un ajuste: la app lo pone a true al conceder
el micrófono. Dentro de un teclado, `recordPermission` devuelve lo que el proceso leyó al
abrirse, así que un teclado abierto antes de dar el permiso seguiría diciendo que no; el
teclado acepta cualquiera de los dos (como hace hex).

`max_duration_ms` fijo en 120000 y `no_speech_timeout_ms` en 8000 (si en 8 s no se oye
nada, corta; eso es una pausa, y con TRANSCRIPT_EMPTY la app dice «No te he oído»).

## Identificadores y firma

- App: `com.ppardocotos.globo.beta`; teclado: `com.ppardocotos.globo.beta.keyboard`; App
  Group: `group.com.ppardocotos.globo.beta`. El `.beta` es porque viven en un equipo de
  desarrollador prestado; los nombres sin sufijo quedan libres para una cuenta propia.
- Solo se escriben en dos variables de `ios/Config/Base.xcconfig`: `GLOBO_BUNDLE_ID` (el
  del teclado es `$(GLOBO_BUNDLE_ID).keyboard`) y `GLOBO_APP_GROUP`, que usan los
  entitlements y, ya resuelto, la clave `GloboAppGroup` de los dos Info.plist (de ahí la
  lee `GloboPreferenceKey.appGroup`). Para cambiar de cuenta se tocan esas dos líneas.
- Firma: `CODE_SIGN_STYLE = Automatic` en los dos targets y `DEVELOPMENT_TEAM` vacío en el
  repo; cada uno lo pone en `ios/Local.xcconfig` (no se versiona), que `Base.xcconfig`
  incluye con `#include? "../Local.xcconfig"`. En CI, `xcodebuild` recibe el equipo por
  línea de órdenes y se autentica con una clave de App Store Connect (rol Admin) más
  `-allowProvisioningUpdates`: así crea el certificado de distribución, registra el bundle
  id del teclado y el App Group, y hace los perfiles.
- `ITSAppUsesNonExemptEncryption` = false en el Info.plist de la app, para que TestFlight
  no pregunte por la exportación de cifrado.

## CI (`.github/workflows/ci.yml`)

- `core` (ubuntu-latest): `cargo fmt --check`, `cargo clippy -- -D warnings`,
  `cargo test`, y `cargo build --release --target aarch64-apple-ios`.
- `ios` (macos-26; si esa imagen no existe, macos-15 con Xcode 26 elegido con
  `xcode-select`): rustup con los targets de iOS, `scripts/build-xcframework.sh`,
  `brew install xcodegen`, `xcodegen generate` en `ios/`, y `xcodebuild build` del
  esquema `Globo` para `generic/platform=iOS Simulator` con `CODE_SIGNING_ALLOWED=NO`.
  Solo cuando cambian `core/`, `ios/`, `scripts/` o el propio workflow (los minutos de
  macOS cuestan en un repo privado).

## TestFlight (`.github/workflows/testflight.yml`)

Hoy se sube desde Xcode en el Mac (Product › Archive › Distribute App › TestFlight), con la
cuenta del equipo iniciada en Xcode; la primera subida crea la ficha de la app en App Store
Connect. Este workflow es la alternativa sin Mac y solo se lanza a mano
(`workflow_dispatch`), porque necesita una clave de App Store Connect de administrador que
hoy no hay; sin ella fallaría en cada push. Archiva en Release con el `DEVELOPMENT_TEAM` del secreto y
`CURRENT_PROJECT_VERSION` = número de ejecución del workflow (cada subida es un build
nuevo), y sube el `.ipa` con `xcodebuild -exportArchive` y `destination: upload`; si esa
subida falla (`continue-on-error`), exporta el `.ipa` y lo sube con `xcrun altool`. Cuatro secretos: `ASC_KEY_ID`,
`ASC_ISSUER_ID`, `ASC_KEY_P8` (el `.p8` en PEM) y `APPLE_TEAM_ID`. La ficha de la app en
App Store Connect tiene que existir de antes (la crea la primera subida desde Xcode, o se
crea a mano en la web: la API de Apple no puede crear apps).

## Cumplimiento con la App Store

Lo que pide la guía de revisión (la del 16 de octubre de 2026) y dónde se cumple:

| Punto | Dónde |
| --- | --- |
| 4.4.1 · escribir letras | **Riesgo aceptado por Pablo**: Globo no escribe letras. El teclado es solo dictado, y el resto de la guía se cumple para no dar motivos de rechazo. |
| 4.4.1 · pasar al teclado siguiente | 🌐 con `handleInputModeList(from:with:)` cuando `needsInputModeSwitchKey`; en los demás iPhones lo pone iOS debajo del teclado. Globo no cambia de teclado solo: se queda hasta que se sale con 🌐. |
| 4.4.1 · funcionar sin Acceso completo ni red | Sin permiso, el dictado falla con un motivo corto, el botón pasa a «Dictar» para reintentar y 🌐 sigue ahí. Cero peticiones de red en el proyecto: lo único que carga el `WKWebView` es su propia página `https://globo.local/`. |
| 4.4.1 · actividad solo para el teclado | No se recoge nada: ni analítica, ni registro de lo escrito. |
| 4.4.1 · nada de publicidad en la extensión | La extensión no tiene anuncios ni enlaces de marketing. |
| 4.4.1 · no abrir otras apps | La extensión no abre nada; solo la app abre Ajustes (`openSettingsURLString`). |
| 4.4.1 · no reutilizar teclas | ⏸ pausa (no cambia de teclado), el micrófono vuelve a dictar, ⌫ borra, ↵ salta de línea, ES/EN cambia de idioma y 🌐 pasa al teclado siguiente con `handleInputModeList`, sin colgar de una tecla que haga otra cosa. |
| 2.5.14 · aviso al grabar | «Escuchando», medidor de nivel y el punto naranja del sistema mientras hay micrófono; en pausa el micro está cerrado y la línea de arriba lo dice. |
| 5.1.1 · permisos con motivo claro | `NSMicrophoneUsageDescription` y `NSSpeechRecognitionUsageDescription` en los dos Info.plist, en español y concretos. |
| 5.1.1 · política de privacidad | Falta: la URL en App Store Connect y un enlace dentro de la app. Es lo único del punto 5.1.1 que no se puede cerrar desde el código. |
| 5.1.2 · datos | La voz se procesa con `SpeechAnalyzer` en el dispositivo y no se guarda ni se envía. La app lo dice en «Privacidad». |
| Manifiesto de privacidad | `PrivacyInfo.xcprivacy` en los dos targets: `NSPrivacyTracking` false, sin dominios de seguimiento, sin datos declarados y `UserDefaults` con los motivos `CA92.1` (ajustes propios) y `1C8F.1` (App Group). Va como recurso del bundle desde `ios/project.yml`. |
| 2.3 · metadatos | La ficha de App Store Connect (texto, capturas, palabras clave) tiene que decir que es un teclado que dicta con el micrófono del propio iPhone. No se puede hacer desde el repo. |
| 4.2 · funcionalidad de la app | La app no es un lanzador: puesta en marcha con permisos y descargas, ajustes y campo de prueba. |
| Cifrado de exportación | `ITSAppUsesNonExemptEncryption` = false en el Info.plist de la app. |

Pendiente en App Store Connect (lo tiene que hacer Pablo): URL de la política de
privacidad, ficha de la app y capturas. Un texto que sirve: «Globo dicta con el micrófono
del propio iPhone: cambias a su teclado y habla. La voz se transcribe en el dispositivo y no
se guarda ni se envía. Sin permiso de micrófono o sin Acceso completo no puede dictar, y lo
dice». Y en las notas para la revisión conviene contar que Globo no escribe letras a
propósito: es un teclado de dictado, no un sustituto del de Apple.

## Fuera de alcance (para que siga siendo ligero)

Teclado QWERTY o cualquier tecla que escriba letras: Globo solo dicta (decisión de Pablo,
ver «Cumplimiento con la App Store»). Tampoco hay autocorrección, estilos de texto,
traducción, modelos propios (Parakeet, Whisper), sesión caliente en la app, Live Activity,
widgets, Atajos, analítica ni red. Nada de dependencias de Swift Package Manager.

## Lo que solo se prueba en un iPhone

El micrófono dentro del teclado, el punto naranja, el cambio con 🌐, que el texto se
escriba según se dicta (y que al salir con 🌐 no se pierda la última frase) y la memoria del
teclado. El simulador solo demuestra que compila y
que la interfaz se dibuja.
