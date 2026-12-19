import AVFoundation

/// La música de otra app que corta el dictado (docs/SPEC.md, «Música sonando»).
///
/// El micro lo abre WebKit con `getUserMedia`, y la sesión de esa captura es del proceso de
/// WebKit, no del teclado: al activarla corta lo que sonara en otra app y, al soltarla, no
/// avisa de que ya puede volver. Desde el teclado no se puede evitar el corte —no hay API
/// para ponerle `.mixWithOthers`—, pero sí dar el aviso con la sesión propia del teclado,
/// que durante el dictado nunca llega a estar activa. La idea es de hex (MIT), que hace lo
/// mismo con un `InterruptedAudio` en `ios/HEXKeyboard/`.
@MainActor
enum InterruptedAudio {
    /// Sonaba otra app cuando se abrió el micro.
    private static var wasPlaying = false
    /// El aviso pendiente, esperando a que WebKit suelte su sesión.
    private static var notice: Task<Void, Never>?

    /// Al abrir el micro: apunta si había música y tira el aviso de la captura anterior.
    static func captureStarted() {
        notice?.cancel()
        notice = nil
        wasPlaying = AVAudioSession.sharedInstance().isOtherAudioPlaying
    }

    /// Al cerrarlo. WebKit tarda un poco en soltar su sesión: antes de eso el aviso no vale,
    /// y con música sonando todavía no hay nada que pedir.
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
