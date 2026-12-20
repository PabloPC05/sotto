# Especificación de Sotto

Sotto es un teclado de dictado para iPhone, ligero, inspirado en el teclado de
[hex](https://github.com/anomalyco/hex) (MIT). La diferencia que justifica el proyecto:
**al cambiar a Sotto con el botón del globo, empieza a grabar al instante**, sin pulsar
«Dictar». Se termina con ✓, el texto se escribe donde está el cursor y el iPhone vuelve
solo al teclado de antes.

Por qué no basta con hex: su teclado completo (el que trae por defecto) no tiene
arranque automático, solo la barra de dictado; y su modo «al cambiar» adivina si has
cambiado de teclado y falla justo en el caso normal (el primer cambio a hex en un campo
que abrió otro teclado), además de esperar 0,8 s. Ver `ios/docs/keyboard.md`, sección
«Auto-start», en el repo de hex.

## Flujo

1. Estás escribiendo con el teclado de Apple. Pulsas 🌐 y sale Sotto.
2. Sotto pide el micro nada más aparecer. Mientras no llega audio enseña «Abriendo
   micro…»; con el primer búfer real pasa a «Escuchando», con un toque háptico, el
   medidor de nivel y el tiempo. Lo que va entendiendo se ve en una línea, en gris.
3. Pulsas ✓ (o, si está activado, Sotto corta solo tras un silencio). Cierra el micro,
   termina la transcripción, la formatea según lo que hay antes y después del cursor
   y la inserta.
4. Vuelve al teclado anterior (`advanceToNextInputMode()`), salvo que se desactive.
5. ✕ en cualquier momento tira lo grabado y también vuelve al teclado anterior.
6. Si sales de Sotto mientras graba (pulsando 🌐 otra vez o cerrando el teclado), se
   descarta todo; no se puede insertar texto en un teclado que ya no está.

Como vuelve solo al teclado anterior, Sotto casi nunca se queda como teclado actual, y
«empezar al aparecer» equivale a «empezar al cambiar a él». Si un campo se abre con
Sotto ya elegido, también empieza a grabar; es lo esperado.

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
   - Dentro de una URL, un dominio, un correo o una versión no se separa ni se pone
     mayúscula: `ppardocotos.com`, `github.com/PabloPC05`, `info@gara.bio`,
     `https://pablo.dev`, `v4.1` se quedan como están. Vale como enlace el pegote que
     lleve `@` o `/`, o cuya última etiqueta sea una extensión conocida (`TLDS` en
     `format.rs`; se dejan fuera las que también son palabras corrientes —«no», «se»,
     «so», «it»…— para no dejar una frase sin su punto; «es» y «de» se quedan).
3. Mayúscula inicial si el cursor está al principio de una frase: `context_before`
   vacío, o que acaba (ignorando espacios) en `. ? ! …` o en salto de línea. No se pone
   minúscula en mitad de frase (estropearía nombres propios).
4. Espacio delante si `context_before` no está vacío y no acaba en espacio, salto de
   línea, `( ¿ ¡ « " '` ni `/`, y el texto no empieza por `, . ; : ? ! …`.
5. Espacio detrás si `context_after` empieza por letra o número.
6. Si después de todo queda vacío o solo signos sin letras ni números, devolver "".
7. Términos propios (`vocabulary`), lo último: una línea por término, `como_se_oye=cómo se
   escribe` (`cuod=Quod`) o solo la palabra escrita bien (`CiTIUS`), que únicamente arregla
   las mayúsculas. El término puede tener varias palabras (`t3 code=T3 Code`, `dev
   machine=dev-machine`): se buscan enteras, una detrás de otra, y lo que las separa en la
   lista —un hueco o un signo— tiene que cuadrar con lo que las separa en el texto, con
   cualquier racha de espacios para el hueco. Gana el término con más palabras y, a
   igualdad, la primera línea. Se mira sin distinguir mayúsculas: `quod` pasa a «Quod» y
   «quodlibet» no se toca. Vacío, NULL, líneas en blanco o sin nada a la derecha no hacen
   nada, y si dos líneas nombran el mismo término manda la primera. Los términos por
   defecto están en la tabla de ajustes compartidos.

Pruebas de tabla para cada regla y cada salvaguarda, en los dos idiomas, con cadenas
con tildes, ñ, emoji y saltos de línea.

### Máquina de estados (`GloboMachine`)

Estados y eventos de la cabecera. Transiciones (lo que no aparece no hace nada):

| Estado | Evento | Nuevo estado | Acciones |
| --- | --- | --- | --- |
| IDLE, ERROR | APPEAR | STARTING si `auto_start`, si no igual | START_CAPTURE si `auto_start` |
| IDLE, ERROR | TAP_DICTATE | STARTING | START_CAPTURE |
| STARTING | CAPTURE_STARTED | RECORDING | HAPTIC |
| STARTING, RECORDING | CAPTURE_FAILED | ERROR | DISCARD |
| STARTING | TAP_DONE | IDLE | DISCARD (aún no había audio) |
| RECORDING | TAP_DONE, AUTO_STOP | FINISHING | STOP_CAPTURE |
| STARTING, RECORDING, FINISHING | TAP_CANCEL | IDLE | DISCARD, + SWITCH_KEYBOARD si `return_after_insert` |
| IDLE, ERROR | TAP_CANCEL | IDLE | SWITCH_KEYBOARD si `return_after_insert` |
| FINISHING | TRANSCRIPT_READY | IDLE | INSERT_TEXT, + SWITCH_KEYBOARD si `return_after_insert` |
| FINISHING | TRANSCRIPT_EMPTY | IDLE | ninguna (la app dice «No te he oído») |
| FINISHING | TRANSCRIPT_FAILED | ERROR | ninguna |
| STARTING, RECORDING, FINISHING | DISAPPEAR | IDLE | DISCARD |
| IDLE, ERROR | DISAPPEAR | igual | ninguna |

Pruebas: la tabla entera, más los eventos que no tocan en cada estado (devuelven NONE
y no cambian nada) y un evento desconocido (número fuera de rango).

## Teclado (`ios/GloboKeyboard/`)

`KeyboardViewController: UIInputViewController`, solo UIKit (nada de SwiftUI en la
extensión: memoria). Límite de memoria de un teclado: unos 60-90 MB; mantenerlo bajo.

### Interfaz

Alto fijo de 200 pt en vertical y 156 pt en horizontal (`verticalSizeClass == .compact`),
donde encoge el aire alrededor y las teclas para que el contenido siga cabiendo. Colores
del sistema (claro y oscuro), textos en español.

- Arriba: una línea con lo que va entendiendo (texto provisional en gris, se corta por
  la izquierda si no cabe) o el mensaje de estado («Abriendo micro…», «Escuchando»,
  «Transcribiendo…», «No te he oído», el error). A su derecha, cuando toca, una pastilla
  «Deshacer» (ver abajo) o «Abrir Sotto» (ver «Abrir Sotto»).
- Centro: medidor de nivel (unas barras o un círculo que late con `globo_audio_level`,
  a 30 fps como mucho con `CADisplayLink`) y el tiempo `0:07`.
- Abajo: ✕ (cancelar), ✓ grande (terminar e insertar), ⌫ (borrar, se repite si se
  mantiene) y ↵ (salto de línea / `returnKeyType`). En reposo o error, el ✓ se convierte
  en «Dictar». Una pastilla `ES`/`EN` cambia el idioma (se guarda en los ajustes; si
  cambia mientras graba, se reinicia la captura).
- Si `needsInputModeSwitchKey` es true (iPhone con botón de inicio), un botón 🌐 con
  `handleInputModeList(from:with:)`.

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
- La página: `getUserMedia({audio: {channelCount: 1, echoCancellation: <ajuste>,
  noiseSuppression: <ajuste>, autoGainControl: false}})`, con el ajuste
  `voiceProcessing` en los dos primeros (el porqué y la nota de Bluetooth, en «Música
  sonando»), `AudioContext({sampleRate: 16000})`,
  `ScriptProcessor` de 2048 muestras (con 1024, a 48 kHz tocaba base64 y `postMessage`
  cada 21 ms), Float32 → Int16, base64, y `postMessage` por un
  `WKScriptMessageHandler` (`{type: "started", rate}`, `{type: "pcm", data}`,
  `{type: "error", message}`, `{type: "stopped"}`). Al parar, `track.stop()` en todas
  las pistas para que se apague el punto naranja.
- Si el `AudioContext` no da 16 kHz y da 48 —WebKit no siempre deja elegir—, la página
  baja 3:1: promedio de cada tres muestras, y las 0–2 que sobran pasan al bloque
  siguiente (sin eso, cada bloque perdería la fase). El promedio se acota a [-1, 1] antes
  de escalarlo a Int16: con cancelación de eco o supresión de ruido encendidas pueden
  llegar picos por encima de 1.0 y el entero daría la vuelta. El ritmo real sube con
  `started` y el teclado ajusta medidor y reconocedor a él.
- Para que arranque rápido sin pagarlo cuando no se dicta, el web view se crea perezoso,
  con `ensureCapture()`, y solo con Acceso completo y margen de memoria: al precalentar
  en `viewWillAppear` o al llegar START_CAPTURE, nunca en `viewDidLoad`. Se carga la
  página al crearlo, sin pedir el micro todavía; en `viewWillAppear` se manda APPEAR y, si
  la máquina pide START_CAPTURE, `start(voiceProcessing:)` (si la página aún no ha
  cargado, arranca al terminar de cargar). El evento `loaded` del `WebCapture` avisa de
  que la página ya está.
- Si el proceso de WebKit muere (`webViewWebContentProcessDidTerminate`), recrear el
  web view y tratarlo como CAPTURE_FAILED si estaba grabando.
- Hace falta Acceso completo (`RequestsOpenAccess = true`; comprobar `hasFullAccess`) y
  el permiso de micrófono concedido desde la app contenedora. Sin cualquiera de los dos,
  CAPTURE_FAILED con un mensaje que diga qué falta y que se arregla en la app Sotto.

Cada búfer PCM: a `globo_audio_push` (si devuelve un corte, evento AUTO_STOP) y al
reconocedor.

### Música sonando

En un teclado el micro lo abre WebKit con `getUserMedia`, y la sesión de esa captura vive en el
proceso de WebKit, que la activa en `.playAndRecord` + `.videoChat` y sin `.mixWithOthers`
(`AudioSessionIOS::setCategory`, en WebKit): al arrancar, corta lo que suene en otra app y pasa
los auriculares Bluetooth al perfil de voz. Lo que sí se puede hacer desde el teclado es dejar
la sesión propia preparada antes de pedir el micro, para que WebKit arranque sobre una sesión
que mezcla:

- `InterruptedAudio` (`ios/GloboKeyboard/InterruptedAudio.swift`) llama a
  `AVAudioSession.setCategory(_:mode:options:)` con `.playAndRecord`, modo `.measurement` —o
  `.voiceChat` si el ajuste `voiceProcessing` está encendido— y las opciones `.mixWithOthers`,
  `.allowBluetoothA2DP` y `.defaultToSpeaker`, y luego a
  `setAllowHapticsAndSystemSoundsDuringRecording(true)`. Bloquea, así que va en una cola serial
  propia (`com.ppardocotos.globo.audio-session`, QoS `.userInitiated`). No activa la sesión:
  activarla aquí pediría el micro para un proceso que no puede grabar.
- `setPreferredInput` elige el micrófono cableado si lo hay (`.headsetMic` / `.usbAudio`) y, si
  no, el integrado (`.builtInMic`); nunca el del auricular Bluetooth. Con `.allowBluetoothA2DP`
  —y sin `.allowBluetoothHFP`— la música sigue en estéreo en vez de pasar el auricular al
  perfil de voz.
- Con la sesión puesta, `capture?.start(voiceProcessing:)` se llama ya de vuelta en el hilo
  principal, y solo si el dictado sigue en STARTING y su generación es la de ahora.

Por si WebKit corta la música igualmente, queda el aviso al terminar: solo si
`isOtherAudioPlaying` era true al abrir el micro (`wasPlaying`) y al cerrarlo ya no suena nada,
se activa la sesión del propio teclado en `.playback` y se desactiva con
`.notifyOthersOnDeactivation`, que es lo que hace volver a los reproductores que atienden
`.shouldResume`. 150 ms después de cerrar, no más: esperar medio segundo es arriesgarse a que
iOS suspenda la extensión antes de dar el aviso. Es un aviso, no una garantía: cada app decide
si lo escucha, y si el teclado se cierra, la extensión puede quedarse sin tiempo para darlo.

Pedir la voz procesada del sistema (`echoCancellation`, `noiseSuppression`, el ajuste
`voiceProcessing`) sigue siendo la otra mitad: la música que se cuele por el micro llega muy por
debajo de la voz, así que el VAD del núcleo —umbral adaptativo sobre el ruido de fondo, con
mínimo de -50 dBFS— y `SpeechAnalyzer` ven voz, no canción. Apagado, el reconocedor oye lo que
hay. Con auriculares Bluetooth, encendido puede llevar el micro al perfil de voz del auricular
(HFP) y añadir latencia: por eso se puede apagar. `autoGainControl` se queda siempre apagado:
solo cambiaría el nivel, y con él el medidor (`globo_audio_level`) y el umbral adaptativo
dejarían de decir nada. Los tres son pistas, no exigencias: lo que WebKit no soporte, lo ignora.

### Reconocimiento de voz

`SpeechAnalyzer` + `SpeechTranscriber` de iOS 26, en el propio teclado, en el
dispositivo. Referencia de uso en hex: `ios/HEXKeyboard/AppleLiveTranscriber.swift` y
`ios/HEXShared/AppleSpeechModule.swift`.

- `SpeechTranscriber(locale:transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])`
  con el locale del ajuste (`SpeechTranscriber.supportedLocale(equivalentTo:)`). Si
  `SpeechTranscriber.isAvailable` es false o no soporta el idioma, `DictationTranscriber`.
- El idioma se reserva con `AssetInventory.reserve` en el propio teclado, antes de mirar
  `status`, y se apunta para no repetirlo: la reserva es de cada bundle, así que no basta
  con la que hizo la app y, sin la del teclado, `status` sigue diciendo `downloadable`
  aunque el modelo esté descargado.
- En START_CAPTURE se crea el analizador y su `AsyncStream<AnalyzerInput>`; cada búfer
  se convierte de Int16 16 kHz mono a `SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:)`
  con `AVAudioConverter` y se mete al stream. Si ese formato no llega (con
  `DictationTranscriber`, por ejemplo) se prueba con Float32 al ritmo de entrada y decide
  `prepareToAnalyze(in:)`. Los términos propios (los de la regla 7) van de contexto con
  `AnalysisContext.contextualStrings[.general]` y `setContext`. Los resultados
  provisionales van a la línea de arriba; los finales se van acumulando.
- En STOP_CAPTURE: se vacía el conversor pidiéndole `.endOfStream` (con remuestreo guarda
  los últimos milisegundos dentro y la última sílaba se quedaría sin transcribir),
  `finish()` del stream, `finalizeAndFinishThroughEndOfInput()`, y con el texto final
  acumulado: vacío → TRANSCRIPT_EMPTY; si no → `globo_format` con
  `documentContextBeforeInput`/`AfterInput` → TRANSCRIPT_READY → la acción INSERT_TEXT
  hace `textDocumentProxy.insertText`.
- En DISCARD: cancelar la tarea del analizador y tirar lo acumulado.
- Si el modelo del idioma no está instalado (`AssetInventory.status`), CAPTURE_FAILED
  con «Abre Sotto para descargar el español» (la descarga se hace en la app).
- Nada de audio a disco ni a la red.

### Escribir mientras hablas

Con el ajuste `liveTyping` (encendido por defecto), lo que se va entendiendo no se queda solo en
la línea de arriba: se escribe en el campo, y al terminar se retira y entra el texto definitivo,
así que el resultado es el mismo que con el ajuste apagado. Lo lleva `LiveFieldTyping`
(`ios/GloboKeyboard/LiveFieldTyping.swift`, adaptado de `ios/HEXShared/LiveFieldTyping.swift` de
hex, MIT):

- Al arrancar guarda `baseBefore`/`baseAfter`: lo que hay antes y después del cursor (200
  caracteres de cada lado), que es el contexto con el que se formatea todo el dictado. No se
  escribe en campos seguros (`isSecureTextEntry`), de contraseña, código de un solo uso o
  tarjeta, con texto seleccionado, ni en un campo con texto del que la app no diga qué hay antes
  del cursor.
- Cada `onLive` calcula el texto con `globo_format` sobre lo entendido hasta ahora (`finals +
  volatile`) y lo aplica con el diff mínimo: compara el prefijo por `Character`, borra solo la
  cola que cambió (`deleteBackward()` una vez por carácter) y mete el resto con `insertText()`.
- Antes de tocar el campo comprueba que `documentContextBeforeInput` sigue terminando en lo que
  escribió. Si no —el usuario escribe, mueve el cursor, selecciona o el campo se vacía—, se
  detiene para ese dictado y no toca nada más: el dictado entra donde está el cursor.
- Al insertar (INSERT_TEXT), `takeBack()` retira lo escrito si sigue intacto y el texto final se
  formatea con `baseBefore`/`baseAfter`: entra donde y como entraría sin el ajuste, y «Deshacer»
  sigue siendo exactamente ese texto. En DISCARD, TRANSCRIPT_EMPTY, un fallo o al cerrarse el
  teclado se retira lo escrito, para no dejar texto a medias.

### Memoria

Un teclado vive en unos 60-90 MB y iOS lo mata por Jetsam sin avisar: aparece otro teclado
a mitad del dictado. Antes de arrancar la captura, `MemoryGuard` mira
`os_proc_available_memory()` (`ios/GloboKeyboard/MemoryGuard.swift`; la función llega a
Swift por el bridging header `GloboKeyboard/Bridging.h` porque no entra con `import os`):

- 32 MB con la página aún sin cargar, que es lo que cuesta el proceso de WebKit y el
  analizador a la vez.
- 24 MB si el web view ya está cargado: su proceso ya está pagado y solo falta el analizador.

Sin margen no se pide el micro ni se levanta el analizador: ERROR con «Poca memoria libre
para dictar. Abre Sotto y prueba otra vez.» y la acción de abrir Sotto. Si el sistema no da
el dato (0), se deja pasar: mejor intentarlo que negar el dictado.

### Instrumentación

`KeyboardPerf` (`ios/GloboKeyboard/KeyboardPerf.swift`) apunta lo que tarda cada dictado,
para compararlo con el `CaptureTimeline` de hex en un iPhone de verdad: `os.Logger`
(subsistema `com.ppardocotos.globo.keyboard`, categoría `perf`) y `OSSignposter`, nada en
disco ni que retener —los pasos son siete `TimeInterval`—. Con Instruments o Console
cerrados cuesta lo que una línea de log que nadie mira.

Cuenta desde `appear` —o desde el toque de Dictar, si no hubo aparición— y apunta
`webViewLoaded`, `captureStarted` (el micro abierto), `firstBuffer`, `firstVolatile` (la
primera línea en pantalla) y `finishRequested`, en milisegundos con signo. Al insertar,
tirar o quedarse sin texto escribe una sola línea, con la memoria libre en MB al empezar y
al terminar:

    dictation=inserted appear=+0 startRequested=+3 webViewLoaded=+812 captureStarted=+905 firstBuffer=+1043 firstVolatile=+1520 finishRequested=+4210 inserted=+4480 memMB=58/41

Un paso que no llegó va como `-`, y un tiempo anterior al `appear` —el web view que ya
estaba cargado— va en negativo. Se lee desde el Mac con:

    log stream --predicate 'subsystem == "com.ppardocotos.globo.keyboard" && category == "perf"'

### Abrir Sotto

La app registra el esquema `globo` (`CFBundleURLTypes` en `ios/Globo/Info.plist`). Cuando el
fallo del teclado se arregla en la app —micrófono, idioma sin descargar, memoria— y hay
Acceso completo, la línea de estado enseña «Abrir Sotto» y abre `globo://`. Una extensión
no tiene abridor de URLs: `extensionContext.open` no hace nada; se llama a
`openURL:options:completionHandler:` por el runtime, desde la `UIApplication` del final de
la cadena de `UIResponder`, como hex (`ios/HEXKeyboard/ContainingAppOpener.swift`, MIT).

### Deshacer

El último dictado insertado se guarda con su texto. Mientras el teclado siga abierto y el
campo lo tenga justo detrás del cursor (`documentContextBeforeInput`), la línea de estado
enseña «Deshacer» y lo borra exactamente: `deleteBackward()` una vez por carácter. Si el
campo no lo enseña, si ya no está ahí o si se cambió de teclado, no hay deshacer: nunca se
borra algo que no haya puesto Sotto.

## App contenedora (`ios/Globo/`)

SwiftUI, una sola pantalla con lista:

- **Puesta en marcha**, con una marca verde en lo que ya está hecho:
  1. Permitir el micrófono (`AVAudioApplication.requestRecordPermission`).
  2. Descargar el idioma (`AssetInventory.assetInstallationRequest(supporting:)` →
     `downloadAndInstall()`, con progreso), para el idioma elegido.
  3. Añadir el teclado: Ajustes › General › Teclado › Teclados › Añadir › Sotto, y
     activar «Permitir acceso completo». Botón que abre `UIApplication.openSettingsURLString`.
- **Ajustes** (en el App Group, ver abajo): idioma, volver al teclado anterior, escribir mientras
  hablas, cortar solo tras un silencio (No / 1,5 s / 2,5 s), puntuación hablada, empezar a grabar
  al aparecer, filtrar ruido y música (`voiceProcessing`, con la nota de los auriculares
  Bluetooth) y «Vocabulario propio», un editor de los términos con un botón para volver a los de
  fábrica.
- **Prueba**: un `TextField` para probar el teclado sin salir de la app.

## Ajustes compartidos

`UserDefaults(suiteName: "group.com.ppardocotos.globo.beta")` (sale de la clave
`GloboAppGroup` del Info.plist; ver «Identificadores y firma»), leídos por el teclado en
cada `viewWillAppear` (con Acceso completo puede leer el App Group).

| Clave | Tipo | Por defecto |
| --- | --- | --- |
| `language` | String | `es-ES` (`en-US` es la otra opción) |
| `autoStart` | Bool | true |
| `returnAfterInsert` | Bool | true |
| `liveTyping` | Bool | true (escribe lo entendido en el campo mientras se dicta; al terminar se cambia por el texto definitivo) |
| `silenceStopMs` | Int | 0 (no corta solo) |
| `spokenPunctuation` | Bool | true |
| `voiceProcessing` | Bool | true (cancelación de eco y supresión de ruido en `getUserMedia`; con auriculares Bluetooth puede añadir latencia) |
| `vocabulary` | String | `Quod`, `Catala`, `Badulaque`, `CiTIUS`, `OSIX` y `Sotto`, uno por línea (ver «Términos propios») |

Además, `microphoneAllowed` (Bool), que no es un ajuste: la app lo pone a true al conceder
el micrófono. Dentro de un teclado, `recordPermission` devuelve lo que el proceso leyó al
abrirse, así que un teclado abierto antes de dar el permiso seguiría diciendo que no; el
teclado acepta cualquiera de los dos (como hace hex).

`max_duration_ms` fijo en 120000 y `no_speech_timeout_ms` en 8000 (si en 8 s no se oye
nada, corta; con TRANSCRIPT_EMPTY la app dice «No te he oído»).

## Identificadores y firma

La marca visible es **Sotto**; los identificadores internos siguen llamándose Globo a
propósito. Qué se ve, qué no y qué se cambia fuera del repo (App Store Connect, TestFlight,
el equipo prestado): `docs/BRANDING.md`.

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

## Fuera de alcance (para que siga siendo ligero)

Teclado QWERTY, autocorrección, estilos de texto, traducción, modelos propios
(Parakeet, Whisper), sesión caliente en la app, Live Activity, widgets, Atajos,
analítica, red. Nada de dependencias de Swift Package Manager.

## Lo que solo se prueba en un iPhone

El micrófono dentro del teclado, el punto naranja, el cambio con 🌐, el regreso al
teclado anterior, la memoria del teclado y si la música que corta el dictado vuelve sola.
El simulador solo demuestra que compila y que la interfaz se dibuja.
