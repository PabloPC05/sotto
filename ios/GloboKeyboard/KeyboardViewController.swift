import AVFoundation
import UIKit

/// El teclado: convierte su vida (aparecer, botones, audio, transcripción) en eventos de
/// la máquina del núcleo y ejecuta las acciones que esta devuelve, en el orden de globo.h.
/// Lo que el reconocedor da por final se escribe en el campo según llega: no hay botón de ✓.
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
    /// El tramo que Apple aún no da por final: solo se ve en la línea de arriba.
    private var liveLine = ""
    private var captureRate: Double = 16_000
    private var captureStarted = false
    /// Muestras ya cerradas en este teclado: el tiempo no vuelve a 0 al reanudar.
    private var elapsedMs: UInt64 = 0

    private let maxDurationMs = 120_000
    private let noSpeechTimeoutMs = 8_000
    /// El ritmo de partida, el que la página intenta darle al AudioContext.
    private let defaultCaptureRate: Double = 16_000

    /// El reconocedor que sigue terminando solo después de salir del teclado: lo último que se
    /// dijo aún se escribe desde aquí, mientras el `textDocumentProxy` siga valiendo.
    private var draining: Transcriber?
    /// Lo que se escribió a medias al salir, para borrarlo cuando llegue el tramo que lo cubre.
    private var drainInserted = ""
    /// El plazo del vaciado: pasado, se cancela el reconocedor y se queda lo ya escrito.
    private var drainTask: Task<Void, Never>?
    /// Se está saliendo: el DISCARD de la máquina es un vaciado, no un tirar la transcripción.
    private var leaving = false
    /// Lo que se le da al reconocedor para terminar de escribir lo último al salir.
    private let drainTimeoutMs: UInt64 = 2_500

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
        machine = GloboMachine(autoStart: preferences.autoStart)
        let capture = WebCapture(host: view)
        capture.onEvent = { [weak self] event in self?.handleCapture(event) }
        self.capture = capture
        // Cargar el modelo de voz tarda cerca de un segundo: se deja listo mientras se ve el
        // teclado, para que la primera pulsación de Dictar no espere.
        Task { [weak self] in
            guard let locale = self?.preferences.locale else { return }
            await SpeechSupport.warmUp(locale: locale)
        }
        refresh()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Si el teclado vuelve mientras se vaciaba la salida anterior, aquel vaciado ya no vale:
        // el proxy cambia otra vez y el texto provisional que escribió se queda donde está.
        endDrain()
        let loaded = GloboPreferences.load()
        let current = state
        // Ajustes nuevos solo en reposo: a mitad de un dictado manda la máquina que empezó.
        if machine == nil || current == .idle || current == .error {
            machine = GloboMachine(autoStart: loaded.autoStart)
        }
        preferences = loaded
        ui.showsGlobe = needsInputModeSwitchKey
        refresh()
        send(.appear)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        ui.stopDeleteRepeat()
        ui.endTrackpad()
        // Aquí el proxy todavía escribe: la máquina pide INSERT_TEXT antes de soltar la captura.
        // El DISCARD de este evento no tira la transcripción: la deja terminar a solas.
        leaving = true
        send(.disappear)
        leaving = false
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

        ui.onPause = { [weak self] in self?.send(.tapPause) }
        ui.onResume = { [weak self] in self?.send(.tapResume) }
        ui.onDelete = { [weak self] in self?.textDocumentProxy.deleteBackward() }
        ui.onReturn = { [weak self] in self?.textDocumentProxy.insertText("\n") }
        ui.onLanguage = { [weak self] in self?.toggleLanguage() }
        ui.onType = { [weak self] text in self?.textDocumentProxy.insertText(text) }
        ui.onMoveCursor = { [weak self] offset in
            self?.textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
        }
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
        case .paused: return message.isEmpty ? "En pausa" : message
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
        // Orden documentado en core/include/globo.h: primero el texto que quede sin escribir
        // (el proxy aún vale al desaparecer), luego cerrar o tirar la captura y al final abrir.
        if actions.contains(.insertText) {
            insertLive()
        }
        if actions.contains(.discard) {
            if leaving {
                drainCapture()
            } else {
                discardCapture()
            }
        } else if actions.contains(.stopCapture) {
            stopCapture()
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
        liveLine = ""
        captureStarted = false
        captureRate = defaultCaptureRate
        transcriber?.cancel()
        transcriber = nil
        audio = nil

        guard hasFullAccess else {
            failed("Sin Acceso completo. Actívalo en la app Sotto.")
            return
        }
        guard microphoneAllowed else {
            failed("Abre Sotto y permite el micrófono.")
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

    /// Pausa: se cierra el micro y el reconocedor termina de escribir lo último. Nada de
    /// cambiar de teclado.
    private func stopCapture() {
        capture?.stop()
        stopDisplayLink()
        elapsedMs += audio?.elapsedMs ?? 0
        ui.setTime(milliseconds: elapsedMs)
        transcriber?.finish()
    }

    private func discardCapture() {
        capture?.stop()
        stopDisplayLink()
        transcriber?.cancel()
        transcriber = nil
        audio = nil
        liveLine = ""
        captureStarted = false
        elapsedMs = 0
        ui.setLevel(0)
        ui.setTime(milliseconds: 0)
    }

    /// Salir del teclado no tira lo último: se cierra el micro, pero el reconocedor sigue a solas
    /// hasta soltar sus tramos finales, que se escriben en el campo mientras el proxy valga.
    /// Pasados 2,5 s se cancela: un teclado que se ha ido no puede quedarse con el micrófono.
    private func drainCapture() {
        capture?.stop()
        stopDisplayLink()
        audio = nil
        liveLine = ""
        captureStarted = false
        elapsedMs = 0
        ui.setLevel(0)
        ui.setTime(milliseconds: 0)
        guard let transcriber else { return }
        self.transcriber = nil
        // El vaciado lleva sus propios callbacks, atados a `draining` y no a `transcriber`.
        transcriber.onLive = nil
        transcriber.onFinal = { [weak self, weak transcriber] segment in
            guard let self, let transcriber, self.draining === transcriber else { return }
            self.writeDrained(segment)
        }
        transcriber.onFailure = { [weak self, weak transcriber] _ in
            guard let self, let transcriber, self.draining === transcriber else { return }
            self.endDrain()
        }
        transcriber.onOutcome = { [weak self, weak transcriber] _ in
            guard let self, let transcriber, self.draining === transcriber else { return }
            self.endDrain()
        }
        draining = transcriber
        let timeout = drainTimeoutMs
        drainTask?.cancel()
        drainTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: timeout * 1_000_000)
            guard !Task.isCancelled, let self else { return }
            self.endDrain()
        }
        transcriber.finish()
    }

    /// Fin del vaciado, por el último tramo o por el plazo: se tira el reconocedor que quedaba y
    /// el texto provisional escrito deja de ser reemplazable.
    private func endDrain() {
        drainTask?.cancel()
        drainTask = nil
        draining?.cancel()
        draining = nil
        drainInserted = ""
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
            failed(reason.contains("NotAllowedError") ? "Abre Sotto y permite el micrófono." : reason)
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

    /// Las últimas palabras escritas en el campo: el nombre propio o la marca que el modelo no
    /// conoce y oiría mal. Como mucho 30, de tres letras o más, sin repetir.
    private func contextualWords() -> [String] {
        let text = textDocumentProxy.documentContextBeforeInput ?? ""
        var seen = Set<String>()
        var words: [String] = []
        for piece in text.split(whereSeparator: { !$0.isLetter }).reversed() {
            let word = String(piece)
            guard word.count >= 3, seen.insert(word.lowercased()).inserted else { continue }
            words.append(word)
            if words.count == 30 { break }
        }
        return words
    }

    private func startTranscriber(rate: Double) {
        transcriber?.cancel()
        transcriber = nil
        guard let transcriber = Transcriber(
            locale: preferences.locale,
            sampleRate: rate,
            contextualStrings: contextualWords()
        ) else {
            failed("El reconocedor no arranca.")
            return
        }
        transcriber.onLive = { [weak self, weak transcriber] line in
            guard let self, let transcriber, self.transcriber === transcriber else { return }
            self.liveLine = line
            self.refresh()
        }
        // Cada tramo final se escribe ya, con el campo tal y como está en ese momento.
        transcriber.onFinal = { [weak self, weak transcriber] segment in
            guard let self, let transcriber, self.transcriber === transcriber else { return }
            self.insert(segment)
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

    /// Lo que se inserta: el tramo formateado con lo que hay antes y después del cursor, para
    /// que el espacio y la mayúscula salgan bien respecto a lo que ya está escrito.
    private func formatted(_ segment: String) -> String {
        let before = String((textDocumentProxy.documentContextBeforeInput ?? "").suffix(200))
        let after = String((textDocumentProxy.documentContextAfterInput ?? "").prefix(200))
        return GloboFormat.insertable(
            segment,
            language: preferences.language,
            before: before,
            after: after,
            spokenPunctuation: preferences.spokenPunctuation
        )
    }

    /// Escribe el tramo ya formateado y devuelve lo que escribió, para poder borrarlo después.
    @discardableResult
    private func insert(_ segment: String) -> String {
        let text = formatted(segment)
        guard !text.isEmpty else { return "" }
        textDocumentProxy.insertText(text)
        return text
    }

    /// Escribe lo que queda en la línea provisional, que aún no es final. Es lo que se hace al
    /// salir del teclado: lo dicho hasta ahí no se pierde. Se apunta lo escrito para poder
    /// cambiarlo por el tramo final que lo complete.
    private func insertLive() {
        let pending = liveLine.trimmingCharacters(in: .whitespacesAndNewlines)
        liveLine = ""
        guard !pending.isEmpty else { return }
        drainInserted = insert(pending)
    }

    /// Un tramo final del reconocedor que siguió terminando al salir. Ese tramo ya incluye lo
    /// que se escribió a medias, así que se borra aquello y se escribe entero, sin duplicar.
    /// Si el proxy ya no vale, los borrados no hacen nada y el provisional se queda.
    private func writeDrained(_ segment: String) {
        let count = drainInserted.count
        drainInserted = ""
        for _ in 0..<count {
            textDocumentProxy.deleteBackward()
        }
        insert(segment)
    }

    private func finished(_ outcome: Transcriber.Outcome) {
        liveLine = ""
        guard state == .finishing else {
            refresh()
            return
        }
        switch outcome {
        case .heard:
            message = ""
            send(.transcriptReady)
        case .empty:
            message = "No te he oído"
            send(.transcriptEmpty)
        }
    }

    private func failed(_ reason: String) {
        message = reason
        liveLine = ""
        switch state {
        case .starting, .recording:
            send(.captureFailed)
        case .finishing:
            send(.transcriptFailed)
        case .idle, .paused, .error:
            refresh()
        }
    }

    // MARK: - Idioma

    private func toggleLanguage() {
        preferences.language = preferences.otherLanguage
        preferences.save()
        message = ""
        liveLine = ""
        guard state == .starting || state == .recording else {
            refresh()
            return
        }
        // Reiniciar la captura con el idioma nuevo, sin salir del teclado. Se vuelve al ritmo
        // de partida: si el AudioContext da otro, `.started` lo dirá.
        stopDisplayLink()
        ui.setLevel(0)
        ui.setTime(milliseconds: 0)
        elapsedMs = 0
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
        ui.setTime(milliseconds: elapsedMs + audio.elapsedMs)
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
