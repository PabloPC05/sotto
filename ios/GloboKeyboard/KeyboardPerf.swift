import Foundation
import os

/// Cuánto tarda un dictado, para mirarlo desde el iPhone y compararlo con el
/// `CaptureTimeline` de hex: milisegundos desde que el teclado aparece hasta que el texto
/// está insertado. Solo `os.Logger` y `OSSignposter`: nada en disco, nada que retener —los
/// pasos son siete `TimeInterval`— y, con Instruments y Console cerrados, cuesta lo que
/// cualquier log que nadie mira. Se lee con:
///
///     log stream --predicate 'subsystem == "com.ppardocotos.globo.keyboard" && category == "perf"'
@MainActor
enum KeyboardPerf {
    static let logger = Logger(subsystem: "com.ppardocotos.globo.keyboard", category: "perf")
    static let signposter = OSSignposter(logger: logger)

    /// Un paso del dictado, medido contra su `appear`.
    enum Mark {
        case appear
        case startRequested
        case webViewLoaded
        case captureStarted
        case firstBuffer
        case firstVolatile
        case finishRequested

        /// El mismo nombre en la línea y en el signpost.
        var name: StaticString {
            switch self {
            case .appear: return "appear"
            case .startRequested: return "startRequested"
            case .webViewLoaded: return "webViewLoaded"
            case .captureStarted: return "captureStarted"
            case .firstBuffer: return "firstBuffer"
            case .firstVolatile: return "firstVolatile"
            case .finishRequested: return "finishRequested"
            }
        }
    }

    /// Cómo acabó: es lo que decide la línea que se escribe.
    enum Outcome {
        case inserted
        case empty
        case discarded

        var name: String {
            switch self {
            case .inserted: return "inserted"
            case .empty: return "empty"
            case .discarded: return "discarded"
            }
        }
    }

    /// Un dictado: de `appear` —o del toque de Dictar, si el teclado ya estaba abierto— a
    /// insertar el texto o tirarlo. El teclado guarda uno y lo rehace al aparecer.
    @MainActor
    struct Timeline {
        private var running = false
        /// El instante contra el que van los milisegundos de la línea: el `appear`.
        private var origin: TimeInterval = 0
        private var startRequested: TimeInterval?
        private var webViewLoaded: TimeInterval?
        private var captureStarted: TimeInterval?
        private var firstBuffer: TimeInterval?
        private var firstVolatile: TimeInterval?
        private var finishRequested: TimeInterval?
        /// La memoria libre al empezar y al terminar: es lo que se acaba primero en un teclado.
        private var memoryAtStart = 0
        private var signpostID: OSSignpostID?
        private var interval: OSSignpostIntervalState?

        /// Arranca la cuenta y engancha el intervalo del signpost.
        mutating func begin() {
            running = true
            origin = Self.now()
            startRequested = nil
            webViewLoaded = nil
            captureStarted = nil
            firstBuffer = nil
            firstVolatile = nil
            finishRequested = nil
            memoryAtStart = MemoryGuard.available
            closeInterval()
            // El mismo id para el intervalo y sus marcas: en Instruments salen dentro.
            let id = KeyboardPerf.signposter.makeSignpostID()
            signpostID = id
            interval = KeyboardPerf.signposter.beginInterval("dictation", id: id)
        }

        /// Apunta un paso. `appear` abre dictado siempre; `startRequested`, si aún no había
        /// uno; el resto, solo con un dictado en marcha. De cada marca vale la primera vez:
        /// es la que se compara.
        mutating func record(_ mark: Mark) {
            switch mark {
            case .appear:
                begin()
            case .startRequested:
                if !running { begin() }
            case .webViewLoaded, .captureStarted, .firstBuffer, .firstVolatile, .finishRequested:
                // Un paso de un dictado que ya terminó no se apunta.
                guard running else { return }
            }
            note(mark)
            if let signpostID {
                KeyboardPerf.signposter.emitEvent(mark.name, id: signpostID)
            }
        }

        /// Cierra la cuenta, suelta el intervalo y deja la línea del dictado.
        mutating func finish(_ outcome: Outcome) {
            guard running else { return }
            running = false
            let line = summary(outcome, end: Self.now(), memoryAtEnd: MemoryGuard.available)
            closeInterval()
            KeyboardPerf.logger.notice("\(line, privacy: .public)")
        }

        private mutating func note(_ mark: Mark) {
            let now = Self.now()
            switch mark {
            case .appear: origin = now
            case .startRequested: startRequested = startRequested ?? now
            case .webViewLoaded: webViewLoaded = webViewLoaded ?? now
            case .captureStarted: captureStarted = captureStarted ?? now
            case .firstBuffer: firstBuffer = firstBuffer ?? now
            case .firstVolatile: firstVolatile = firstVolatile ?? now
            case .finishRequested: finishRequested = finishRequested ?? now
            }
        }

        /// Una sola línea por dictado: los pasos con signo, como el `CaptureTimeline` de hex,
        /// y la memoria libre en MB al empezar y al terminar.
        private func summary(_ outcome: Outcome, end: TimeInterval, memoryAtEnd: Int) -> String {
            let marks: [(String, TimeInterval?)] = [
                ("appear", origin),
                ("startRequested", startRequested),
                ("webViewLoaded", webViewLoaded),
                ("captureStarted", captureStarted),
                ("firstBuffer", firstBuffer),
                ("firstVolatile", firstVolatile),
                ("finishRequested", finishRequested)
            ]
            var text = "dictation=\(outcome.name)"
            for (name, time) in marks {
                text += " \(name)=\(Self.offset(time, from: origin))"
            }
            // El final se llama según lo que pasó: el texto insertado o el dictado que se tiró.
            let closing = outcome == .inserted ? "inserted" : "end"
            text += " \(closing)=\(Self.offset(end, from: origin))"
            text += " memMB=\(Self.megabytes(memoryAtStart))/\(Self.megabytes(memoryAtEnd))"
            return text
        }

        private mutating func closeInterval() {
            guard let interval else { return }
            KeyboardPerf.signposter.endInterval("dictation", interval)
            self.interval = nil
            signpostID = nil
        }

        /// Milisegundos con signo desde el `appear`: `+812`, `-30` si pasó antes, `-` si no llegó.
        private static func offset(_ time: TimeInterval?, from origin: TimeInterval) -> String {
            guard let time else { return "-" }
            let milliseconds = Int(((time - origin) * 1000).rounded())
            return milliseconds >= 0 ? "+\(milliseconds)" : "\(milliseconds)"
        }

        private static func megabytes(_ bytes: Int) -> String {
            bytes > 0 ? "\(bytes / 1_048_576)" : "?"
        }

        private static func now() -> TimeInterval { Date.now.timeIntervalSince1970 }
    }
}
