import Foundation
import GloboCore

// Envoltorio fino sobre core/include/globo.h. Los enums y las acciones se repiten aquí con
// sus valores para no depender de cómo importe Swift los enums y macros de C.

enum GloboEvent: UInt32 {
    case appear = 0
    case captureStarted = 1
    case captureFailed = 2
    case tapDone = 3
    case tapCancel = 4
    case tapDictate = 5
    case autoStop = 6
    case transcriptReady = 7
    case transcriptEmpty = 8
    case transcriptFailed = 9
    case disappear = 10
}

enum GloboState: UInt32 {
    case idle = 0
    case starting = 1
    case recording = 2
    case finishing = 3
    case error = 4
}

struct GloboActions: OptionSet {
    let rawValue: UInt32

    static let startCapture = GloboActions(rawValue: 1 << 0)
    static let stopCapture = GloboActions(rawValue: 1 << 1)
    static let discard = GloboActions(rawValue: 1 << 2)
    static let insertText = GloboActions(rawValue: 1 << 3)
    static let switchKeyboard = GloboActions(rawValue: 1 << 4)
    static let haptic = GloboActions(rawValue: 1 << 5)
}

/// La máquina de estados del teclado. Se llama solo desde el hilo principal.
@MainActor
final class GloboMachine {
    private let pointer: OpaquePointer

    init?(autoStart: Bool, returnAfterInsert: Bool) {
        guard let pointer = globo_machine_new(autoStart, returnAfterInsert) else { return nil }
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
        spokenPunctuation: Bool,
        vocabulary: String
    ) -> String {
        language.withCString { languagePointer in
            before.withCString { beforePointer in
                after.withCString { afterPointer in
                    vocabulary.withCString { vocabularyPointer in
                        transcript.withCString { transcriptPointer in
                            let options = GloboFormatOptions(
                                language: languagePointer,
                                context_before: beforePointer,
                                context_after: afterPointer,
                                spoken_punctuation: spokenPunctuation,
                                vocabulary: vocabularyPointer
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
}
