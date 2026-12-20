import Foundation
import UIKit
import WebKit

/// Graba dentro del teclado con un WKWebView oculto: iOS no deja usar
/// AVAudioSession/AVAudioEngine en una extensión de teclado, pero sí `getUserMedia`.
/// Adaptado de hex (MIT): ios/HEXKeyboard/KeyboardWebCapture.swift.
@MainActor
final class WebCapture: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    enum Event {
        case started(sampleRate: Double)
        /// PCM16 mono, tal cual lo manda la página.
        case pcm(Data)
        /// La página ya está cargada: el web view y su proceso de WebKit están pagados.
        case loaded
        case stopped
        case failed(String)
        case processTerminated
    }

    var onEvent: ((Event) -> Void)?

    private static let handlerName = "globo"
    private let host: UIView
    private var webView: WKWebView?
    private var loaded = false
    private var startWhenLoaded = false
    private var capturing = false
    /// Voz procesada —cancelación de eco y supresión de ruido— como la de Apple. Se guarda
    /// también para el arranque que espera a que cargue la página. Apagada por defecto:
    /// encenderla monta `VoiceProcessingIO` al abrir el micro y cuesta 200–500 ms de arranque.
    private var voiceProcessing = false
    /// Cada arranque y cada parada la suben. La página repite el número en cada mensaje y
    /// aquí se tira lo que venga de una captura que ya no es la de ahora: al cambiar de
    /// idioma quedan paquetes del arranque anterior en el camino.
    private var generation = 0

    init(host: UIView) {
        self.host = host
        super.init()
        load()
    }

    deinit {
        // Se libera en el hilo principal, como todo en esta clase: soltar aquí el web view
        // evita dejar colgado un proceso de WebKit con el micro abierto.
        MainActor.assumeIsolated { tearDown() }
    }

    /// Crea el web view y carga la página sin pedir el micro todavía: así, cuando el
    /// usuario cambia a Sotto, arrancar es solo un `getUserMedia`.
    private func load() {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        // Estas dos son del arranque de los medios de la página —que el AudioContext suene
        // sin un toque—, no de la sesión de audio de la captura: la música que corta el
        // dictado depende de esa sesión, que no se configura desde aquí (docs/SPEC.md,
        // «Música sonando»).
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(WeakScriptHandler(self), name: Self.handlerName)

        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: configuration)
        // Transparente del todo: el teclado va sobre el fondo translúcido de iOS 26 y este
        // web view, aunque mida 2×2 pt, no debe pintar un cuadrado blanco encima.
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.isUserInteractionEnabled = false
        webView.alpha = 0.02
        webView.navigationDelegate = self
        webView.uiDelegate = self
        host.addSubview(webView)
        self.webView = webView
        loaded = false
        webView.loadHTMLString(Self.page, baseURL: URL(string: "https://globo.local/"))
    }

    /// La página ya está cargada: el web view y su proceso de WebKit ya están pagados.
    var isLoaded: Bool { loaded }

    func start(voiceProcessing: Bool = false) {
        self.voiceProcessing = voiceProcessing
        capturing = true
        generation += 1
        begin(generation)
    }

    func stop() {
        capturing = false
        startWhenLoaded = false
        generation += 1
        guard let webView, loaded else { return }
        // `void`: `globoStop` no devuelve nada, pero envolverla deja la llamada igual que
        // `globoStart` y WebKit no tiene que serializar ningún resultado.
        webView.evaluateJavaScript("void globoStop(\(generation))")
    }

    /// Pide el micro a la página ya cargada; si aún se está cargando, lo pide al terminar.
    private func begin(_ generation: Int) {
        guard let webView, loaded else {
            startWhenLoaded = true
            return
        }
        startWhenLoaded = false
        // `globoStart` es `async` y devuelve una `Promise`: sin `void`, WebKit intenta pasar
        // el resultado a Swift y en el iPhone falla con `WKErrorJavaScriptResultTypeIsUnsupported`.
        let script = "void globoStart(\(generation), \(voiceProcessing ? "true" : "false"))"
        webView.evaluateJavaScript(script) { [weak self] _, error in
            guard let self, let error, self.generation == generation else { return }
            self.onEvent?(.failed(error.localizedDescription))
        }
    }

    /// Tras morir el proceso de WebKit, se tira el web view y se carga otro.
    func restart() {
        tearDown()
        load()
    }

    func tearDown() {
        generation += 1
        guard let webView else { return }
        capturing = false
        startWhenLoaded = false
        webView.loadHTMLString("", baseURL: nil)
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName)
        webView.removeFromSuperview()
        self.webView = nil
        loaded = false
    }

    // MARK: - WKNavigationDelegate / WKUIDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        onEvent?(.loaded)
        guard startWhenLoaded else { return }
        begin(generation)
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        // Solo el micrófono; ni cámara ni pantalla.
        decisionHandler(type == .microphone ? .grant : .deny)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let wasCapturing = capturing
        tearDown()
        load()
        if wasCapturing {
            onEvent?(.processTerminated)
        }
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        // Lo que llega de una generación vieja se tira: si no, los paquetes del arranque
        // anterior se meterían en el reconocedor del idioma nuevo.
        guard (body["gen"] as? Int) == generation else { return }
        guard let type = body["type"] as? String else { return }
        switch type {
        case "started":
            onEvent?(.started(sampleRate: (body["rate"] as? Double) ?? 16_000))
        case "pcm":
            guard let encoded = body["data"] as? String, let data = Data(base64Encoded: encoded) else { return }
            onEvent?(.pcm(data))
        case "stopped":
            onEvent?(.stopped)
        case "error":
            onEvent?(.failed((body["message"] as? String) ?? "No he podido abrir el micrófono."))
        default:
            break
        }
    }

    // MARK: - Página

    /// getUserMedia + AudioContext; cada bloque de 1024 o 2048 muestras va en base64, según el
    /// ritmo que dé el AudioContext. Si no da 16 kHz y da 48, la página baja 3:1 para que al
    /// teclado le llegue ya el ritmo del reconocedor. La generación la lleva Swift y viaja en
    /// cada mensaje: así se tira lo que abra un arranque que ya no vale (parar y volver a
    /// arrancar mientras `getUserMedia` sigue esperando), como en hex (MIT):
    /// ios/HEXKeyboard/KeyboardWebCapture.swift.
    private static let page = """
    <!doctype html><meta charset="utf-8"><style>html,body{background:transparent}</style><script>
    let ctx = null, stream = null, source = null, node = null, gain = null, running = false, current = 0;
    // Los búferes de la conversión se reutilizan entre bloques: uno nuevo en cada
    // `onaudioprocess` —cada 43–64 ms— era la mitad del trabajo de la página. El tamaño bueno
    // lo pone el primer bloque, que es el que sabe si tocan 1024 o 2048 muestras.
    let pcm = new Int16Array(2048), bytes = new Uint8Array(pcm.buffer);
    // Las 0–2 muestras que sobran al bajar de 48 a 16 kHz pasan al bloque siguiente.
    let pending = new Float32Array(0), pendingCount = 0;
    const post = (m) => webkit.messageHandlers.globo.postMessage(m);
    function release() {
      if (stream) stream.getTracks().forEach((t) => t.stop());
      if (ctx) { try { ctx.close(); } catch (e) {} }
      ctx = stream = source = node = gain = null;
    }
    function drop(s, c) {
      if (s) s.getTracks().forEach((t) => t.stop());
      if (c) { try { c.close(); } catch (e) {} }
    }
    async function globoStart(gen, voiceProcessing = false) {
      // Un `globoStart` nuevo siempre manda: si esto se fuera con `return` porque ya había
      // uno esperando el micro, `running` se quedaría encendido y la página no volvería a
      // arrancar. El que esperaba ve su `gen` atrás y suelta lo que hubiera abierto.
      current = gen;
      running = true;
      pendingCount = 0;
      const stale = () => gen !== current;
      let s = null, c = null, waking = null;
      try {
        release();
        // WebKit no siempre deja elegir el ritmo; entonces vale el que dé, y se informa. Se
        // arma antes de pedir el micro: así su `resume` se cobra en paralelo con la espera
        // del permiso y no después, que era latencia de arranque de más.
        try { c = new AudioContext({ sampleRate: 16000 }); } catch (e) { c = new AudioContext(); }
        // Sin esperarlo todavía: hasta abajo nadie mira el resultado, y sin `catch` un
        // rechazo se quedaría suelto mientras el micro se abre.
        if (c.state !== "running") waking = c.resume().catch(() => {});
        if (stale()) return drop(null, c);
        // Voz procesada, como la de Apple: la supresión de ruido —y la cancelación de eco,
        // que es la que enciende la cadena— dejan la música que se cuela por el micro muy
        // por debajo de la voz, que es lo que miran el VAD y el transcriptor. No evita que
        // el micro corte la música: esa sesión es de WebKit, no del teclado. Sin ganancia
        // automática: solo cambiaría el nivel, y con él el medidor y el umbral adaptativo
        // dejarían de decir nada.
        s = await navigator.mediaDevices.getUserMedia({
          audio: {
            channelCount: 1,
            echoCancellation: voiceProcessing,
            noiseSuppression: voiceProcessing,
            autoGainControl: false
          }
        });
        if (stale()) return drop(s, c);
        // El micro ya está abierto: si el contexto seguía parado, aquí se arranca.
        if (waking) { try { await waking; } catch (e) {} }
        if (c.state !== "running") { try { await c.resume(); } catch (e) {} }
        stream = s;
        ctx = c;
        source = ctx.createMediaStreamSource(stream);
        // El bloque lo pone el ritmo real: 1024 muestras a 16 kHz son 64 ms —la mitad de
        // espera para el primer búfer que los 128 ms de 2048—, y a 48 kHz 2048 son 42,7 ms,
        // que luego bajan 3:1 a 16 kHz. A 48 kHz, 1024 tocaba base64 y postMessage cada 21 ms.
        node = ctx.createScriptProcessor(ctx.sampleRate <= 24000 ? 1024 : 2048, 1, 1);
        // A cero: `node` tiene que llegar al destino para que lo llamen, pero el micro no
        // debe sonar en el altavoz.
        gain = ctx.createGain();
        gain.gain.value = 0;
        node.onaudioprocess = (event) => {
          if (!running || stale()) return;
          const input = event.inputBuffer.getChannelData(0);
          // La salida nunca es mayor que la entrada: un búfer sirve para los dos caminos. Se
          // ajusta al bloque la primera vez —1024 o 2048— y ya no se vuelve a tocar.
          if (pcm.length !== input.length) { pcm = new Int16Array(input.length); bytes = new Uint8Array(pcm.buffer); }
          let length = input.length;
          if (ctx.sampleRate === 48000) {
            // 3:1 → 16 kHz. El promedio de cada 3 muestras, arrastrando las 0–2 que sobran
            // al bloque siguiente: sin eso, cada bloque perdería la fase.
            if (pending.length < length + 2) pending = new Float32Array(length + 2);
            pending.set(input, pendingCount);
            const total = pendingCount + length;
            length = 0;
            let i = 0;
            for (; i + 2 < total; i += 3) {
              // El promedio se acota antes de escalarlo: con eco o supresión de ruido en
              // marcha la página puede dar picos por encima de 1.0, y el Int16 daría la vuelta.
              const value = Math.max(-1, Math.min(1, (pending[i] + pending[i + 1] + pending[i + 2]) / 3));
              pcm[length++] = value < 0 ? value * 0x8000 : value * 0x7fff;
            }
            pending.copyWithin(0, i, total);
            pendingCount = total - i;
          } else {
            for (let i = 0; i < length; i++) {
              const value = Math.max(-1, Math.min(1, input[i]));
              pcm[i] = value < 0 ? value * 0x8000 : value * 0x7fff;
            }
          }
          if (!length) return;
          // Un `fromCharCode` por bloque —4 KB como mucho—, sin ir concatenando trozos.
          const binary = String.fromCharCode.apply(null, bytes.subarray(0, length * 2));
          post({ type: "pcm", gen: gen, data: btoa(binary) });
        };
        // `started` antes de conectar: así el primer `pcm` nunca llega antes que el ritmo.
        post({ type: "started", gen: gen, rate: ctx.sampleRate === 48000 ? 16000 : ctx.sampleRate });
        source.connect(node);
        node.connect(gain);
        gain.connect(ctx.destination);
      } catch (error) {
        if (stale()) return drop(s, c);
        running = false;
        release();
        drop(s, c);
        post({ type: "error", gen: gen, message: (error && (error.name + ": " + error.message)) || String(error) });
      }
    }
    function globoStop(gen) {
      current = gen;
      const wasRunning = running;
      running = false;
      if (node) { try { node.onaudioprocess = null; } catch (e) {} }
      release();
      if (wasRunning) post({ type: "stopped", gen: gen });
    }
    window.globoStart = globoStart;
    window.globoStop = globoStop;
    </script>
    """
}

/// `WKUserContentController` retiene a su handler: este proxy evita que retenga el teclado.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
