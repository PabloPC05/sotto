import Foundation
import GloboCore

// Envoltorio fino sobre core/include/globo.h. Los enums y las acciones se repiten aquí con
// sus valores para no depender de cómo importe Swift los enums y macros de C.

enum GloboEvent: UInt32 {
    case appear = 0
    case captureStarted = 1
    case captureFailed = 2
    case tapPause = 3
    case tapResume = 4
    case autoStop = 5
    case transcriptReady = 6
    case transcriptEmpty = 7
    case transcriptFailed = 8
    case disappear = 9
}

enum GloboState: UInt32 {
    case idle = 0
    case starting = 1
    case recording = 2
    case finishing = 3
    case paused = 4
    case error = 5
}

struct GloboActions: OptionSet {
    let rawValue: UInt32

    static let startCapture = GloboActions(rawValue: 1 << 0)
    static let stopCapture = GloboActions(rawValue: 1 << 1)
    static let discard = GloboActions(rawValue: 1 << 2)
    static let insertText = GloboActions(rawValue: 1 << 3)
    static let haptic = GloboActions(rawValue: 1 << 4)
}

/// La máquina de estados del teclado. Se llama solo desde el hilo principal.
@MainActor
final class GloboMachine {
    private let pointer: OpaquePointer

    init?(autoStart: Bool) {
        guard let pointer = globo_machine_new(autoStart) else { return nil }
        self.pointer = pointer
    }

    deinit {
        globo_machine_free(pointer)
    }

    var state: GloboState {
        GloboState(rawValue: globo_machine_state(pointer)) ?? .idle
    }

    func handle(_ event: GloboEvent) -> GloboActions {
        GloboActions(rawValue: globo_machine_handle(pointer, event.rawValue))
    }
}

/// Medidor y corte por silencio del núcleo, alimentado con PCM16 mono.
@MainActor
final class GloboAudio {
    private let pointer: OpaquePointer
    let sampleRate: Double

    init?(sampleRate: Double, silenceStopMs: Int, maxDurationMs: Int, noSpeechTimeoutMs: Int) {
        let config = GloboAudioConfig(
            sample_rate: UInt32(max(1, sampleRate.rounded())),
            silence_stop_ms: UInt32(max(0, silenceStopMs)),
            max_duration_ms: UInt32(max(0, maxDurationMs)),
            no_speech_timeout_ms: UInt32(max(0, noSpeechTimeoutMs))
        )
        guard let pointer = globo_audio_new(config) else { return nil }
        self.pointer = pointer
        self.sampleRate = sampleRate
    }

    deinit {
        globo_audio_free(pointer)
    }

    /// Un valor distinto de 0 es un corte (GloboAudioVerdict).
    func push(_ samples: UnsafePointer<Int16>, count: Int) -> UInt32 {
        globo_audio_push(pointer, samples, count)
    }

    var level: Float { globo_audio_level(pointer) }
    var elapsedMs: UInt64 { globo_audio_elapsed_ms(pointer) }
    var heardSpeech: Bool { globo_audio_heard_speech(pointer) }
}

enum GloboFormat {
    /// El texto listo para insertar, según lo que hay antes y después del cursor.
    static func insertable(
        _ transcript: String,
        language: String,
        before: String,
        after: String,
        spokenPunctuation: Bool
    ) -> String {
        language.withCString { languagePointer in
            before.withCString { beforePointer in
                after.withCString { afterPointer in
                    transcript.withCString { transcriptPointer in
                        let options = GloboFormatOptions(
                            language: languagePointer,
                            context_before: beforePointer,
                            context_after: afterPointer,
                            spoken_punctuation: spokenPunctuation
                        )
                        guard let formatted = globo_format(transcriptPointer, options) else { return "" }
                        defer { globo_string_free(formatted) }
                        return String(cString: formatted)
                    }
                }
            }
        }
    }
}
