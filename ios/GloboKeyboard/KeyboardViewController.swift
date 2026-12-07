import AVFoundation
import UIKit

/// El teclado: convierte su vida (aparecer, botones, audio, transcripción) en eventos de
/// la máquina del núcleo y ejecuta las acciones que esta devuelve, en el orden de globo.h.
@MainActor
final class KeyboardViewController: UIInputViewController {
    private let ui = KeyboardView(frame: .zero)
    private var machine: GloboMachine?
    private var audio: GloboAudio?
    private var transcriber: Transcriber?
    private var capture: WebCapture?
    private var preferences = GloboPreferences.standard
    private var displayLink: CADisplayLink?

    private var message = ""
    private var liveLine = LiveLine.empty
    private var pendingTranscript: String?
    private var captureRate: Double = 16_000
    private var captureStarted = false

    private let maxDurationMs = 120_000
    private let noSpeechTimeoutMs = 8_000
    /// El ritmo de partida, el que la página intenta darle al AudioContext.
    private let defaultCaptureRate: Double = 16_000

    private var state: GloboState { machine?.state ?? .idle }

    // MARK: - Ciclo de vida

    /// La vista de entrada del sistema (`UIInputView` de estilo teclado) en vez de una `UIView`
    /// pelada: así el fondo es el del teclado de Apple y el clic de las teclas se oye.
    /// Adaptado de hex (MIT): ios/HEXKeyboard/KeyboardViewController.swift (`loadView`).
    override func loadView() {
        super.loadView()
        let system = inputView
        let input = GloboInputView(
            frame: system?.frame ?? .zero,
            inputViewStyle: system?.inputViewStyle ?? .keyboard
        )
        input.allowsSelfSizing = system?.allowsSelfSizing ?? false
        input.autoresizingMask = system?.autoresizingMask ?? []
        input.translatesAutoresizingMaskIntoConstraints = system?.translatesAutoresizingMaskIntoConstraints ?? true
        inputView = input
        if viewIfLoaded !== input {
            view = input
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addKeyboardView()
        machine = GloboMachine(autoStart: preferences.autoStart, returnAfterInsert: preferences.returnAfterInsert)
        let capture = WebCapture(host: view)
        capture.onEvent = { [weak self] event in self?.handleCapture(event) }
        self.capture = capture
        refresh()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let loaded = GloboPreferences.load()
        let current = state
        // Ajustes nuevos solo en reposo: a mitad de un dictado manda la máquina que empezó.
        if machine == nil || current == .idle || current == .error {
            machine = GloboMachine(autoStart: loaded.autoStart, returnAfterInsert: loaded.returnAfterInsert)
        }
        preferences = loaded
        ui.showsGlobe = needsInputModeSwitchKey
        refresh()
        send(.appear)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        ui.stopDeleteRepeat()
        send(.disappear)
        stopDisplayLink()
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        applyDocumentContext()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        ui.showsGlobe = needsInputModeSwitchKey
    }

    // MARK: - Interfaz

    private func addKeyboardView() {
        ui.translatesAutoresizingMaskIntoConstraints = false
        ui.globeButton.addTarget(
            self,
            action: #selector(UIInputViewController.handleInputModeList(from:with:)),
            for: .allTouchEvents
        )
        view.addSubview(ui)
        NSLayoutConstraint.activate([
            ui.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            ui.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ui.topAnchor.constraint(equalTo: view.topAnchor),
            ui.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        let height = view.heightAnchor.constraint(equalToConstant: KeyboardView.height)
        height.priority = UILayoutPriority(999)
        height.isActive = true

        ui.onCancel = { [weak self] in self?.send(.tapCancel) }
        ui.onDone = { [weak self] in
            guard let self else { return }
            switch self.state {
            case .idle, .error: self.send(.tapDictate)
            default: self.send(.tapDone)
            }
        }
        ui.onDelete = { [weak self] in self?.textDocumentProxy.deleteBackward() }
        ui.onReturn = { [weak self] in self?.textDocumentProxy.insertText("\n") }
        ui.onLanguage = { [weak self] in self?.toggleLanguage() }
        ui.onType = { [weak self] text in self?.textDocumentProxy.insertText(text) }
    }

    private func refresh() {
        let state = self.state
        ui.apply(state: state, status: statusText(for: state), live: liveLine, language: preferences.pill)
        ui.showsGlobe = needsInputModeSwitchKey
        applyDocumentContext()
        if state != .recording {
            stopDisplayLink()
        }
    }

    private func applyDocumentContext() {
        ui.applyDocumentContext(
            appearance: textDocumentProxy.keyboardAppearance ?? .default,
            returnKey: textDocumentProxy.returnKeyType ?? .default
        )
    }

    private func statusText(for state: GloboState) -> String {
        switch state {
        case .starting: return "Abriendo micro…"
        case .recording: return "Escuchando"
        case .finishing: return "Transcribiendo…"
        case .error: return message.isEmpty ? "No he podido grabar." : message
        case .idle: return message.isEmpty ? "Pulsa Dictar y habla" : message
        }
    }

    // MARK: - Máquina

    private func send(_ event: GloboEvent) {
        guard let machine else { return }
        execute(machine.handle(event))
        refresh()
    }

    private func execute(_ actions: GloboActions) {
        // Orden documentado en core/include/globo.h.
        if actions.contains(.discard) {
            discardCapture()
        } else if actions.contains(.stopCapture) {
            stopCapture()
        }
        if actions.contains(.insertText) {
            insertTranscript()
        }
        if actions.contains(.switchKeyboard) {
            advanceToNextInputMode()
        }
        if actions.contains(.startCapture) {
            startCapture()
        }
        if actions.contains(.haptic) {
            playHaptic()
        }
    }

    // MARK: - Captura

    private func startCapture() {
        message = ""
        liveLine = .empty
        pendingTranscript = nil
        captureStarted = false
        captureRate = defaultCaptureRate
        transcriber?.cancel()
        transcriber = nil
        audio = nil

        guard hasFullAccess else {
            failed("Sin Acceso completo. Actívalo en la app Globo.")
            return
        }
        guard microphoneAllowed else {
            failed("Abre Globo y permite el micrófono.")
            return
        }
        guard let audio = makeAudio(rate: defaultCaptureRate) else {
            failed("No he podido abrir el micro.")
            return
        }
        self.audio = audio
        // Cargar el modelo del reconocedor tarda cerca de un segundo: se pide ya, en paralelo
        // con el getUserMedia, y lo que llegue mientras se queda en `Transcriber.pending`.
        startTranscriber(rate: defaultCaptureRate)
        guard state == .starting else { return }
        capture?.start()
    }

    private func stopCapture() {
        capture?.stop()
        stopDisplayLink()
        transcriber?.finish()
    }

    private func discardCapture() {
        capture?.stop()
        stopDisplayLink()
        transcriber?.cancel()
        transcriber = nil
        audio = nil
        liveLine = .empty
        captureStarted = false
        ui.setLevel(0)
        ui.setTime(milliseconds: 0)
    }

    private func handleCapture(_ event: WebCapture.Event) {
        switch event {
        case .started(let rate):
            guard state == .starting || state == .recording, rate != captureRate else { return }
            // El AudioContext no ha dado los 16 kHz: el medidor y el reconocedor van con el
            // ritmo real, aunque se pierda lo poco que ya se hubiera transcrito.
            guard let audio = makeAudio(rate: rate) else {
                failed("No he podido abrir el micro.")
                return
            }
            captureRate = rate
            self.audio = audio
            startTranscriber(rate: rate)
        case .pcm(let data):
            handleAudio(data)
        case .stopped:
            break
        case .failed(let reason):
            // WebKit dice NotAllowedError cuando la app no tiene el micrófono.
            failed(reason.contains("NotAllowedError") ? "Abre Globo y permite el micrófono." : reason)
        case .processTerminated:
            if state == .starting || state == .recording {
                failed("El audio se ha cortado.")
            }
        }
    }

    private func handleAudio(_ data: Data) {
        guard state == .starting || state == .recording else { return }
        if audio == nil, let audio = makeAudio(rate: captureRate) {
            self.audio = audio
        }
        if transcriber == nil {
            startTranscriber(rate: captureRate)
        }
        if !captureStarted {
            captureStarted = true
            send(.captureStarted)
            startDisplayLink()
        }
        let count = data.count / MemoryLayout<Int16>.size
        guard count > 0 else { return }
        let verdict: UInt32 = data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return 0 }
            if Int(bitPattern: base).isMultiple(of: MemoryLayout<Int16>.alignment) {
                return audio?.push(base.bindMemory(to: Int16.self, capacity: count), count: count) ?? 0
            }
            var samples = [Int16](repeating: 0, count: count)
            samples.withUnsafeMutableBytes { dst in
                dst.copyMemory(from: UnsafeRawBufferPointer(start: base, count: count * MemoryLayout<Int16>.size))
            }
            return samples.withUnsafeBufferPointer { ptr in
                guard let samplesBase = ptr.baseAddress else { return 0 }
                return audio?.push(samplesBase, count: count) ?? 0
            }
        }
        transcriber?.append(data)
        if verdict != 0 {
            send(.autoStop)
        }
    }

    private func makeAudio(rate: Double) -> GloboAudio? {
        GloboAudio(
            sampleRate: rate,
            silenceStopMs: preferences.silenceStopMs,
            maxDurationMs: maxDurationMs,
            noSpeechTimeoutMs: noSpeechTimeoutMs
        )
    }

    /// En una extensión el permiso es el que el proceso leyó al abrirse: un teclado que ya
    /// estaba abierto cuando se concedió el micrófono seguiría diciendo que no. Por eso cuenta
    /// también la marca que deja la app en el App Group.
    private var microphoneAllowed: Bool {
        AVAudioApplication.shared.recordPermission == .granted || GloboSharedState.microphoneAllowed
    }

    private func startTranscriber(rate: Double) {
        transcriber?.cancel()
        transcriber = nil
        guard let transcriber = Transcriber(locale: preferences.locale, sampleRate: rate) else {
            failed("El reconocedor no arranca.")
            return
        }
        transcriber.onLive = { [weak self, weak transcriber] line in
            guard let self, let transcriber, self.transcriber === transcriber else { return }
            self.liveLine = line
            self.refresh()
        }
        transcriber.onFailure = { [weak self, weak transcriber] reason in
            guard let self, let transcriber, self.transcriber === transcriber else { return }
            self.failed(reason)
        }
        transcriber.onOutcome = { [weak self, weak transcriber] outcome in
            guard let self, let transcriber, self.transcriber === transcriber else { return }
            self.finished(outcome)
        }
        self.transcriber = transcriber
    }

    private func finished(_ outcome: Transcriber.Outcome) {
        liveLine = .empty
        switch outcome {
        case .text(let transcript):
            let before = String((textDocumentProxy.documentContextBeforeInput ?? "").suffix(200))
            let after = String((textDocumentProxy.documentContextAfterInput ?? "").prefix(200))
            let text = GloboFormat.insertable(
                transcript,
                language: preferences.language,
                before: before,
                after: after,
                spokenPunctuation: preferences.spokenPunctuation
            )
            if text.isEmpty {
                message = "No te he oído"
                send(.transcriptEmpty)
            } else {
                pendingTranscript = text
                send(.transcriptReady)
            }
        case .empty:
            message = "No te he oído"
            send(.transcriptEmpty)
        }
    }

    private func failed(_ reason: String) {
        message = reason
        liveLine = .empty
        switch state {
        case .starting, .recording:
            send(.captureFailed)
        case .finishing:
            send(.transcriptFailed)
        case .idle, .error:
            refresh()
        }
    }

    private func insertTranscript() {
        guard let text = pendingTranscript else { return }
        pendingTranscript = nil
        guard !text.isEmpty else { return }
        textDocumentProxy.insertText(text)
    }

    // MARK: - Idioma

    private func toggleLanguage() {
        preferences.language = preferences.otherLanguage
        preferences.save()
        message = ""
        liveLine = .empty
        guard state == .starting || state == .recording else {
            refresh()
            return
        }
        // Reiniciar la captura con el idioma nuevo, sin salir del teclado. Se vuelve al ritmo
        // de partida: si el AudioContext da otro, `.started` lo dirá.
        stopDisplayLink()
        ui.setLevel(0)
        ui.setTime(milliseconds: 0)
        captureStarted = false
        captureRate = defaultCaptureRate
        audio = makeAudio(rate: defaultCaptureRate)
        startTranscriber(rate: defaultCaptureRate)
        guard state == .starting || state == .recording else { return }
        refresh()
        capture?.stop()
        capture?.start()
    }

    // MARK: - Medidor y háptica

    private func startDisplayLink() {
        stopDisplayLink()
        let link = CADisplayLink(target: DisplayLinkProxy(self), selector: #selector(DisplayLinkProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    fileprivate func tick() {
        guard let audio else { return }
        ui.setLevel(audio.level)
        ui.setTime(milliseconds: audio.elapsedMs)
    }

    private func playHaptic() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred()
    }
}

/// `CADisplayLink` retiene fuerte a su target; este proxy evita que retenga el controlador.
@MainActor
private final class DisplayLinkProxy: NSObject {
    weak var target: KeyboardViewController?

    init(_ target: KeyboardViewController) {
        self.target = target
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let target else {
            link.invalidate()
            return
        }
        target.tick()
    }
}
