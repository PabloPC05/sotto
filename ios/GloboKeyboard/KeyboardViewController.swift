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
    /// Lo que tarda el dictado, para leerlo en una línea por dictado al terminar.
    private var perf = KeyboardPerf.Timeline()
    private var preferences = GloboPreferences.standard
    private var displayLink: CADisplayLink?
    private var heightConstraint: NSLayoutConstraint?

    private var message = ""
    private var liveLine = LiveLine.empty
    private var pendingTranscript: String?
    private var captureRate: Double = 16_000
    private var captureStarted = false
    /// El último dictado insertado, mientras siga donde se puso: se puede deshacer.
    private var lastInsertion: String?
    /// Lo que se escribe en el campo mientras se dicta, si el ajuste está encendido.
    private var liveTyping: LiveFieldTyping?
    /// Cada arranque de captura la sube: el que espera a la sesión de audio no arranca el
    /// dictado de antes.
    private var captureGeneration = 0
    /// El fallo de ahora se arregla en la app Sotto: se ofrece abrirla.
    private var offersOpenApp = false

    private let maxDurationMs = 120_000
    private let noSpeechTimeoutMs = 8_000
    /// El ritmo de partida, el que la página intenta darle al AudioContext.
    private let defaultCaptureRate: Double = 16_000

    private var state: GloboState { machine?.state ?? .idle }

    // MARK: - Ciclo de vida

    override func viewDidLoad() {
        super.viewDidLoad()
        addKeyboardView()
        // Liquid Glass: el teclado se ve a través del fondo translúcido de iOS 26.
        view.backgroundColor = .clear
        inputView?.backgroundColor = .clear
        machine = GloboMachine(autoStart: preferences.autoStart, returnAfterInsert: preferences.returnAfterInsert)
        // Precalentar aquí y no en `viewWillAppear`: el proceso de WebKit y la página se
        // cargan durante la animación de subida del teclado, y al cambiar a Sotto arrancar
        // es solo un `getUserMedia`.
        ensureCapture()
        // Girar cambia la clase de tamaño y con ella el alto que pide el teclado.
        registerForTraitChanges([UITraitVerticalSizeClass.self]) { (self: Self, _) in
            self.updateHeight()
        }
        refresh()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Antes de crear el web view: los milisegundos del dictado cuentan desde aquí.
        perf.record(.appear)
        let loaded = GloboPreferences.load()
        let current = state
        // Ajustes nuevos solo en reposo: a mitad de un dictado manda la máquina que empezó.
        if machine == nil || current == .idle || current == .error {
            machine = GloboMachine(autoStart: loaded.autoStart, returnAfterInsert: loaded.returnAfterInsert)
        }
        preferences = loaded
        ui.showsGlobe = needsInputModeSwitchKey
        refresh()
        // Precalentar: con la página cargada, arrancar es solo un `getUserMedia`. Lo normal
        // es que esté hecho desde `viewDidLoad`; aquí es el respaldo.
        ensureCapture()
        send(.appear)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        send(.disappear)
        // Al salir el dictado se tira: lo escrito mientras hablaba, también.
        takeBackLiveTyping()
        stopDisplayLink()
        // Al salir del teclado el campo puede ser otro: deshacer ya no tiene sentido.
        lastInsertion = nil
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        ui.showsGlobe = needsInputModeSwitchKey
        updateHeight()
        // El campo puede cambiar de teclado de retorno sin que cambie el estado del dictado.
        // Sin `returnKeyType` propio, el proxy devuelve nil y vale el de siempre.
        ui.returnKeyType = textDocumentProxy.returnKeyType ?? .default
    }

    deinit {
        // El teclado se libera en el hilo principal: aquí se sueltan el medidor, la captura
        // y el reconocedor, que si no seguirían vivos con el micro abierto.
        MainActor.assumeIsolated {
            displayLink?.invalidate()
            transcriber?.cancel()
            capture?.tearDown()
        }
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
        let height = KeyboardView.height(compact: false)
        let constraint = view.heightAnchor.constraint(equalToConstant: height)
        constraint.priority = UILayoutPriority(999)
        constraint.isActive = true
        heightConstraint = constraint
        // El panel lo coloca iOS con `preferredContentSize`, no con la restricción: con las dos
        // iguales desde el principio, el marco y el panel miden lo mismo y no hay salto.
        UIView.performWithoutAnimation {
            preferredContentSize.height = height
        }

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
        ui.onUndo = { [weak self] in self?.undoLastInsertion() }
        ui.onOpenApp = { [weak self] in self?.openContainingApp() }
    }

    /// En horizontal el iPhone deja poco alto: el teclado pide 156 pt y aprieta la interfaz,
    /// en vertical sigue en 200 pt.
    private func updateHeight() {
        let compact = traitCollection.verticalSizeClass == .compact
        ui.setCompact(compact)
        let height = KeyboardView.height(compact: compact)
        guard heightConstraint?.constant != height else { return }
        // La restricción manda en el marco y `preferredContentSize` en el panel: con las dos
        // actualizadas y sin animación, iOS coloca el teclado exactamente al alto nuevo.
        UIView.performWithoutAnimation {
            heightConstraint?.constant = height
            preferredContentSize.height = height
        }
    }

    private func refresh() {
        let state = self.state
        ui.returnKeyType = textDocumentProxy.returnKeyType ?? .default
        ui.apply(state: state, status: statusText(for: state), live: liveLine, language: preferences.pill)
        ui.showsGlobe = needsInputModeSwitchKey
        ui.showsUndo = canUndo
        // Abrir la app solo vale con Acceso completo, que es lo que deja salir a una URL.
        ui.showsOpenApp = offersOpenApp && state == .error && hasFullAccess
        if state != .recording {
            stopDisplayLink()
        }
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

    /// El web view oculto se crea cuando hace falta y se puede: sin Acceso completo no hay
    /// `getUserMedia` que valga, y sin margen de memoria iOS mata la extensión por Jetsam.
    @discardableResult
    private func ensureCapture() -> WebCapture? {
        if let capture { return capture }
        guard hasFullAccess, MemoryGuard.canStart(webViewLoaded: false) else { return nil }
        let capture = WebCapture(host: view)
        capture.onEvent = { [weak self] event in self?.handleCapture(event) }
        self.capture = capture
        return capture
    }

    private func startCapture() {
        perf.record(.startRequested)
        message = ""
        offersOpenApp = false
        liveLine = .empty
        pendingTranscript = nil
        lastInsertion = nil
        captureStarted = false
        captureRate = defaultCaptureRate
        transcriber?.cancel()
        transcriber = nil
        audio = nil
        captureGeneration += 1
        // «Escribir mientras hablas»: se apunta dónde está el cursor antes de que nada escriba.
        takeBackLiveTyping()
        if preferences.liveTyping {
            liveTyping = LiveFieldTyping(textDocumentProxy, preferences: preferences)
        }

        guard hasFullAccess else {
            failed("Activa «Permitir acceso completo» en Ajustes › General › Teclado › Teclados para dictar con Sotto.")
            return
        }
        guard microphoneAllowed else {
            failed("Abre Sotto y permite el micrófono para dictar.", opensApp: true)
            return
        }
        // Antes de mirar la memoria y de pedir el micro: si el web view no estaba creado,
        // aquí se crea, y el margen que se pide es el que cuesta pagarlo entero.
        ensureCapture()
        // Antes de levantar el analizador (y de que la página pida el micro): sin margen,
        // iOS mata la extensión por Jetsam y el teclado desaparece a mitad del dictado.
        guard MemoryGuard.canStart(webViewLoaded: capture?.isLoaded ?? false) else {
            failed("Poca memoria libre para dictar. Abre Sotto y prueba otra vez.", opensApp: true)
            return
        }
        guard let audio = makeAudio(rate: defaultCaptureRate) else {
            failed("No he podido preparar el audio.")
            return
        }
        self.audio = audio
        // Cargar el modelo del reconocedor tarda cerca de un segundo: se pide ya, en paralelo
        // con el getUserMedia, y lo que llegue mientras se queda en `Transcriber.pending`.
        startTranscriber(rate: defaultCaptureRate)
        guard state == .starting else { return }
        // Voz procesada o no, según el ajuste: con auriculares Bluetooth, encendida puede
        // llevar el micro al perfil de voz y añadir latencia.
        let voiceProcessing = preferences.voiceProcessing
        let generation = captureGeneration
        // Antes de pedir el micro: la sesión del teclado, con `.mixWithOthers`, para que la
        // música de otra app siga sonando y el auricular Bluetooth no pase al perfil de voz
        // (docs/SPEC.md, «Música sonando»). El micro se pide ya de vuelta en el hilo principal,
        // con la sesión puesta, y solo si este dictado sigue siendo el de ahora.
        Task { [weak self] in
            await InterruptedAudio.prepareForCapture(voiceProcessing: voiceProcessing)
            guard let self, self.captureGeneration == generation, self.state == .starting else {
                return
            }
            self.capture?.start(voiceProcessing: voiceProcessing)
        }
    }

    private func stopCapture() {
        perf.record(.finishRequested)
        capture?.stop()
        stopDisplayLink()
        transcriber?.finish()
        // El micro ya está cerrado: que vuelva la música que cortó el dictado.
        InterruptedAudio.captureEnded()
    }

    private func discardCapture() {
        capture?.stop()
        stopDisplayLink()
        InterruptedAudio.captureEnded()
        takeBackLiveTyping()
        transcriber?.cancel()
        transcriber = nil
        audio = nil
        liveLine = .empty
        captureStarted = false
        ui.setLevel(0)
        ui.setTime(milliseconds: 0)
        perf.finish(.discarded)
    }

    /// Retira lo escrito en el campo mientras hablaba: el dictado se quedó sin texto bueno.
    private func takeBackLiveTyping() {
        liveTyping?.takeBack()
        liveTyping = nil
    }

    private func handleCapture(_ event: WebCapture.Event) {
        switch event {
        case .loaded:
            // La página cargó: a partir de aquí arrancar es solo un `getUserMedia`.
            perf.record(.webViewLoaded)
        case .started(let rate):
            // El micro ya está abierto, que es lo que de verdad cuesta arrancar.
            perf.record(.captureStarted)
            // A «Escuchando» se pasa aquí y no con el primer bloque de PCM: esperar esos
            // 43–128 ms después de tener el micro no cambiaba nada y alargaba «Abriendo
            // micro…».
            if !captureStarted, state == .starting {
                captureStarted = true
                send(.captureStarted)
                startDisplayLink()
            }
            guard state == .starting || state == .recording, rate != captureRate else { return }
            // El AudioContext no ha dado los 16 kHz: el medidor y el reconocedor van con el
            // ritmo real, aunque se pierda lo poco que ya se hubiera transcrito.
            guard let audio = makeAudio(rate: rate) else {
                failed("No he podido preparar el audio.")
                return
            }
            captureRate = rate
            self.audio = audio
            // El analizador tarda en prepararse: con uno en marcha solo se rehace el conversor.
            if let transcriber {
                transcriber.updateSampleRate(rate)
            } else {
                startTranscriber(rate: rate)
            }
        case .pcm(let data):
            handleAudio(data)
        case .stopped:
            break
        case .failed(let reason):
            // WebKit dice NotAllowedError cuando la app no tiene el micrófono. La marca del App
            // Group (que cuenta como permiso aunque este proceso no lo vea) está vieja: se
            // borra para que la app vuelva a pedirlo y el teclado no insista con ella.
            let notAllowed = reason.contains("NotAllowedError")
            if notAllowed {
                GloboSharedState.microphoneAllowed = false
            }
            failed(
                notAllowed ? "Abre Sotto y permite el micrófono para dictar." : reason,
                opensApp: notAllowed
            )
        case .processTerminated:
            if state == .starting || state == .recording {
                failed("El audio se ha cortado. Prueba otra vez.")
            }
        }
    }

    private func handleAudio(_ data: Data) {
        guard state == .starting || state == .recording else { return }
        perf.record(.firstBuffer)
        if audio == nil, let audio = makeAudio(rate: captureRate) {
            self.audio = audio
        }
        if transcriber == nil {
            startTranscriber(rate: captureRate)
        }
        // Red de seguridad: lo normal es haber pasado a «Escuchando» con `.started`, sin
        // esperar a que llegue el primer bloque.
        if !captureStarted {
            captureStarted = true
            send(.captureStarted)
            startDisplayLink()
        }
        let count = data.count / MemoryLayout<Int16>.size
        guard count > 0 else { return }
        let verdict: UInt32 = data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return 0 }
            return audio?.push(base.assumingMemoryBound(to: Int16.self), count: count) ?? 0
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
        guard let transcriber = Transcriber(
            locale: preferences.locale,
            sampleRate: rate,
            terms: preferences.vocabularyTerms
        ) else {
            failed("No he podido preparar el reconocedor.")
            return
        }
        transcriber.onLive = { [weak self, weak transcriber] line in
            guard let self, let transcriber, self.transcriber === transcriber else { return }
            // La primera línea, provisional o final: lo que tarda en verse algo en pantalla.
            if !line.isEmpty {
                self.perf.record(.firstVolatile)
            }
            self.liveLine = line
            // «Escribir mientras hablas»: lo mismo que va a la línea, al campo.
            self.liveTyping?.show(line.finals + line.volatile)
            self.refresh()
        }
        transcriber.onFailure = { [weak self, weak transcriber] failure in
            guard let self, let transcriber, self.transcriber === transcriber else { return }
            self.failed(failure.message, opensApp: failure.fixableInApp)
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
        case .text(let text):
            pendingTranscript = text
            send(.transcriptReady)
        case .empty:
            message = "No te he oído"
            offersOpenApp = false
            // Sin texto bueno no hay nada que confirme lo escrito: se retira del campo.
            takeBackLiveTyping()
            send(.transcriptEmpty)
            // Sin texto que insertar: el dictado acaba aquí.
            perf.finish(.empty)
        }
    }

    private func failed(_ reason: String, opensApp: Bool = false) {
        message = reason
        offersOpenApp = opensApp
        liveLine = .empty
        // El dictado se quedó a medias: lo escrito en el campo también se retira.
        takeBackLiveTyping()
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
        guard let transcript = pendingTranscript else { return }
        pendingTranscript = nil
        // Lo escrito mientras hablaba se retira antes: el campo vuelve a como estaba y el
        // dictado entra donde y como entraría con el ajuste apagado.
        let live = liveTyping
        liveTyping = nil
        let takenBack = live?.takeBack() ?? true
        let before: String
        let after: String
        if takenBack, let live {
            before = live.baseBefore ?? ""
            after = live.baseAfter ?? ""
        } else {
            before = String((textDocumentProxy.documentContextBeforeInput ?? "").suffix(200))
            after = String((textDocumentProxy.documentContextAfterInput ?? "").prefix(200))
        }
        let text = GloboFormat.insertable(
            transcript,
            language: preferences.language,
            before: before,
            after: after,
            spokenPunctuation: preferences.spokenPunctuation,
            vocabulary: preferences.vocabulary
        )
        guard !text.isEmpty else {
            // El formato lo dejó en nada: tampoco hay nada que insertar.
            perf.finish(.empty)
            return
        }
        textDocumentProxy.insertText(text)
        lastInsertion = text
        perf.finish(.inserted)
    }

    /// ¿Sigue el último dictado justo detrás del cursor? Si el campo no deja mirar, no.
    private var canUndo: Bool {
        guard let insertion = lastInsertion, state == .idle else { return false }
        return (textDocumentProxy.documentContextBeforeInput ?? "").hasSuffix(insertion)
    }

    /// Deshace el último dictado: borra exactamente lo que insertó, y solo si sigue ahí.
    private func undoLastInsertion() {
        guard let insertion = lastInsertion else { return }
        let proxy = textDocumentProxy
        guard (proxy.documentContextBeforeInput ?? "").hasSuffix(insertion) else {
            lastInsertion = nil
            refresh()
            return
        }
        // Carácter a carácter: `insertText` metió el texto entero y `deleteBackward` quita una
        // letra o un emoji completo, sin tocar lo que hubiera antes del dictado.
        for _ in insertion {
            proxy.deleteBackward()
        }
        lastInsertion = nil
        message = "Dictado deshecho"
        offersOpenApp = false
        refresh()
    }

    /// «Abrir Sotto»: el micrófono, el idioma y la memoria se arreglan en la app.
    private func openContainingApp() {
        guard hasFullAccess else { return }
        ContainingApp.open(from: self)
    }

    // MARK: - Idioma

    private func toggleLanguage() {
        preferences.language = preferences.otherLanguage
        preferences.save()
        message = ""
        offersOpenApp = false
        liveLine = .empty
        guard state == .starting || state == .recording else {
            refresh()
            return
        }
        restartCaptureForLanguage()
    }

    /// Cambia el idioma a mitad de un dictado sin salir del teclado: se para la captura y se
    /// arranca otra, que es otra generación, así que lo que quedara en el camino del arranque
    /// anterior no entra en el reconocedor nuevo. La máquina no se toca: el dictado sigue.
    private func restartCaptureForLanguage() {
        // Se vuelve al ritmo de partida: si el AudioContext da otro, `.started` lo dirá.
        captureStarted = false
        captureRate = defaultCaptureRate
        audio = makeAudio(rate: defaultCaptureRate)
        transcriber?.cancel()
        transcriber = nil
        startTranscriber(rate: defaultCaptureRate)
        ui.setLevel(0)
        ui.setTime(milliseconds: 0)
        capture?.stop()
        capture?.start(voiceProcessing: preferences.voiceProcessing)
        refresh()
    }

    // MARK: - Medidor y háptica

    private func startDisplayLink() {
        stopDisplayLink()
        let target = WeakDisplayLinkTarget(self)
        let link = CADisplayLink(target: target, selector: #selector(WeakDisplayLinkTarget.tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    /// Lo llama el proxy del `CADisplayLink`, en el hilo principal.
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

/// `CADisplayLink` retiene a su target: este proxy débil evita que retenga el teclado, que es
/// quien guarda el `CADisplayLink`.
@MainActor
private final class WeakDisplayLinkTarget: NSObject {
    weak var target: KeyboardViewController?

    init(_ target: KeyboardViewController) {
        self.target = target
    }

    @objc func tick() {
        target?.tick()
    }
}
