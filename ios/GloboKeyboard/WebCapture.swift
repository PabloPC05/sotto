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

    init(host: UIView) {
        self.host = host
        super.init()
        load()
    }

    /// Crea el web view y carga la página sin pedir el micro todavía: así, cuando el
    /// usuario cambia a Globo, arrancar es solo un `getUserMedia`.
    private func load() {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(WeakScriptHandler(self), name: Self.handlerName)

        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: configuration)
        webView.isUserInteractionEnabled = false
        webView.alpha = 0.02
        webView.navigationDelegate = self
        webView.uiDelegate = self
        host.addSubview(webView)
        self.webView = webView
        loaded = false
        webView.loadHTMLString(Self.page, baseURL: URL(string: "https://globo.local/"))
    }

    func start() {
        capturing = true
        guard let webView, loaded else {
            startWhenLoaded = true
            return
        }
        // `globoStart` es `async`: al devolver una promesa, `evaluateJavaScript` no sabe
        // convertirla y termina con error. Con `void` el resultado es `undefined` y no hay
        // error que confundir con un fallo de captura.
        webView.evaluateJavaScript("void globoStart()") { [weak self] _, error in
            if let error {
                self?.onEvent?(.failed(error.localizedDescription))
            }
        }
    }

    func stop() {
        capturing = false
        startWhenLoaded = false
        guard let webView, loaded else { return }
        webView.evaluateJavaScript("globoStop()")
    }

    func tearDown() {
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
        guard startWhenLoaded else { return }
        startWhenLoaded = false
        start()
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        // Solo el micrófono y nuestro origen local; ni cámara, ni pantalla, ni otros orígenes.
        decisionHandler(type == .microphone && origin.host == "globo.local" ? .grant : .deny)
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
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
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

    /// getUserMedia + AudioContext, 16 kHz si se puede; cada bloque va en base64, de 1024 o de
    /// 2048 muestras según el ritmo que dé WebKit (a 48 kHz son ~42 ms en vez de ~21 ms).
    /// El contador `generation` tira lo que abra un arranque que ya no vale (parar y volver a
    /// arrancar mientras `getUserMedia` sigue esperando), como en hex (MIT):
    /// ios/HEXKeyboard/KeyboardWebCapture.swift.
    private static let page = """
    <!doctype html><meta charset="utf-8"><script>
    let ctx = null, stream = null, source = null, node = null, running = false, generation = 0;
    const post = (m) => webkit.messageHandlers.globo.postMessage(m);
    function release() {
      if (stream) stream.getTracks().forEach((t) => t.stop());
      if (ctx) { try { ctx.close(); } catch (e) {} }
      ctx = stream = source = node = null;
    }
    function drop(s, c) {
      if (s) s.getTracks().forEach((t) => t.stop());
      if (c) { try { c.close(); } catch (e) {} }
    }
    async function globoStart() {
      if (running) return;
      running = true;
      // Un `globoStop` (o otro `globoStart`) mientras esto espera lo deja obsoleto: cierra lo
      // que acaba de abrir en vez de seguir con dos streams y dos AudioContext.
      const start = ++generation;
      const stale = () => start !== generation;
      let s = null, c = null;
      try {
        release();
        s = await navigator.mediaDevices.getUserMedia({
          audio: { channelCount: 1, echoCancellation: false, noiseSuppression: true, autoGainControl: true }
        });
        if (stale()) return drop(s, null);
        // WebKit no siempre deja elegir el ritmo; entonces vale el que dé, y se informa.
        try { c = new AudioContext({ sampleRate: 16000 }); } catch (e) { c = new AudioContext(); }
        if (c.state !== "running") { try { await c.resume(); } catch (e) {} }
        if (stale()) return drop(s, c);
        stream = s;
        ctx = c;
        source = ctx.createMediaStreamSource(stream);
        // Bloques más largos a ritmos altos: mismo audio, la mitad de mensajes e IPC.
        const bufferSize = ctx.sampleRate > 24000 ? 2048 : 1024;
        node = ctx.createScriptProcessor(bufferSize, 1, 1);
        node.onaudioprocess = (event) => {
          if (!running) return;
          const input = event.inputBuffer.getChannelData(0);
          const pcm = new Int16Array(input.length);
          for (let i = 0; i < input.length; i++) {
            const value = Math.max(-1, Math.min(1, input[i]));
            pcm[i] = value < 0 ? value * 0x8000 : value * 0x7fff;
          }
          const bytes = new Uint8Array(pcm.buffer);
          let binary = "";
          for (let i = 0; i < bytes.length; i += 0x8000) {
            binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
          }
          post({ type: "pcm", data: btoa(binary) });
        };
        source.connect(node);
        node.connect(ctx.destination);
        post({ type: "started", rate: ctx.sampleRate });
      } catch (error) {
        if (stale()) return drop(s, c);
        running = false;
        release();
        drop(s, c);
        post({ type: "error", message: (error && (error.name + ": " + error.message)) || String(error) });
      }
    }
    function globoStop() {
      generation++;
      const wasRunning = running;
      running = false;
      if (node) { try { node.onaudioprocess = null; } catch (e) {} }
      release();
      if (wasRunning) post({ type: "stopped" });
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
