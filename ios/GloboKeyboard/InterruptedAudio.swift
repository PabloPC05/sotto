import AVFoundation

/// La sesión de audio del teclado y la música de otra app (docs/SPEC.md, «Música sonando»).
///
/// El micro lo abre WebKit con `getUserMedia`, y la sesión de esa captura es del proceso de
/// WebKit: al activarla corta lo que sonara en otra app y pasa los auriculares Bluetooth al
/// perfil de voz. Desde el teclado se puede dejar la sesión propia preparada antes de pedir el
/// micro —`.mixWithOthers` para que la música siga sonando, `.allowBluetoothA2DP` para que el
/// auricular no pierda el estéreo y un micrófono del iPhone como entrada, para no forzar
/// HFP— y, si aun así hubo corte, dar el aviso al soltarla con `.notifyOthersOnDeactivation`.
/// La idea es de hex (MIT), que hace lo mismo con un `InterruptedAudio` en
/// `ios/HEXKeyboard/`.
@MainActor
enum InterruptedAudio {
    /// Sonaba otra app cuando se abrió el micro.
    private static var wasPlaying = false
    /// El aviso pendiente, esperando a que WebKit suelte su sesión.
    private static var notice: Task<Void, Never>?
    /// Configurar la sesión bloquea: va en su propia cola, de una en una.
    private static let sessionQueue = DispatchQueue(
        label: "com.ppardocotos.globo.audio-session",
        qos: .userInitiated
    )

    /// Al abrir el micro: apunta si había música y deja la sesión del teclado como toca. Vuelve
    /// cuando ya está puesta, para que el micro se pida después.
    static func prepareForCapture(voiceProcessing: Bool) async {
        notice?.cancel()
        notice = nil
        wasPlaying = AVAudioSession.sharedInstance().isOtherAudioPlaying
        // Configurar la sesión bloquea: fuera del hilo principal, de una en una.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                configure(voiceProcessing: voiceProcessing)
                continuation.resume()
            }
        }
    }

    /// Deja la sesión en `.playAndRecord` mezclando con lo que suene y con la entrada que no
    /// corta la música. No la activa: quien graba es WebKit, y activarla aquí pediría el micro
    /// para este proceso, que en un teclado no puede.
    nonisolated private static func configure(voiceProcessing: Bool) {
        let session = AVAudioSession.sharedInstance()
        let options: AVAudioSession.CategoryOptions = [
            .mixWithOthers, .allowBluetoothA2DP, .defaultToSpeaker
        ]
        do {
            try session.setCategory(
                .playAndRecord,
                mode: voiceProcessing ? .voiceChat : .measurement,
                options: options
            )
        } catch {
            // `.voiceChat` no se lleva con `.mixWithOthers` en todas las versiones: antes que
            // cortar la música, se queda la voz sin procesar.
            try? session.setCategory(.playAndRecord, mode: .measurement, options: options)
        }
        // El vibrador y los sonidos del sistema, mientras hay micro abierto.
        try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        preferWiredInput(session)
    }

    /// Entrada preferida: el micro cableado si lo hay —auriculares con cable, micro USB— y, si
    /// no, el del iPhone. Nunca el del auricular Bluetooth: en el perfil de voz (HFP) la música
    /// se oye en mono y con latencia, que es justo lo que se quiere evitar.
    nonisolated private static func preferWiredInput(_ session: AVAudioSession) {
        let inputs = session.availableInputs ?? []
        let wired = inputs.first { $0.portType == .headsetMic || $0.portType == .usbAudio }
        guard let input = wired ?? inputs.first(where: { $0.portType == .builtInMic }) else {
            return
        }
        // Sin la sesión activa puede fallar; entonces manda la ruta automática.
        try? session.setPreferredInput(input)
    }

    /// Al cerrarlo. Si había música al empezar y ya no suena, WebKit la cortó igualmente:
    /// WebKit tarda un poco en soltar su sesión, así que antes del aviso no vale.
    static func captureEnded() {
        guard wasPlaying else { return }
        wasPlaying = false
        notice?.cancel()
        // Fuera del hilo principal: activar y desactivar una sesión bloquean.
        notice = Task.detached(priority: .utility) {
            // 150 ms: esperar más —medio segundo, por ejemplo— es arriesgarse a que iOS
            // suspenda la extensión antes de que el aviso llegue a salir, y entonces la
            // música no vuelve nunca.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let session = AVAudioSession.sharedInstance()
            guard !session.isOtherAudioPlaying else { return }
            do {
                // Nada suena ya, así que activar `.playback` no interrumpe a nadie; la
                // desactivación con `.notifyOthersOnDeactivation` es lo que hace volver a
                // los reproductores que atienden `.shouldResume`.
                try session.setCategory(.playback, mode: .default, options: [])
                try session.setActive(true)
                try session.setActive(false, options: .notifyOthersOnDeactivation)
            } catch {
                // Sin sesión propia que activar no hay aviso posible.
            }
        }
    }
}
