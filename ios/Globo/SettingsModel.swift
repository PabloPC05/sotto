import Combine
import Foundation

/// Los ajustes de la app; cada cambio se guarda en el App Group que lee el teclado.
final class SettingsModel: ObservableObject {
    @Published var language: String { didSet { save() } }
    @Published var autoStart: Bool { didSet { save() } }
    @Published var returnAfterInsert: Bool { didSet { save() } }
    @Published var liveTyping: Bool { didSet { save() } }
    @Published var silenceStopMs: Int { didSet { save() } }
    @Published var spokenPunctuation: Bool { didSet { save() } }
    @Published var voiceProcessing: Bool { didSet { save() } }
    @Published var vocabulary: String { didSet { save() } }

    init() {
        let preferences = GloboPreferences.load()
        language = preferences.language
        autoStart = preferences.autoStart
        returnAfterInsert = preferences.returnAfterInsert
        liveTyping = preferences.liveTyping
        silenceStopMs = preferences.silenceStopMs
        spokenPunctuation = preferences.spokenPunctuation
        voiceProcessing = preferences.voiceProcessing
        vocabulary = preferences.vocabulary
    }

    /// Vuelve a los términos de fábrica; `didSet` ya se encarga de guardarlos.
    func resetVocabulary() {
        vocabulary = GloboPreferences.standard.vocabulary
    }

    private func save() {
        var preferences = GloboPreferences.load()
        preferences.language = language
        preferences.autoStart = autoStart
        preferences.returnAfterInsert = returnAfterInsert
        preferences.liveTyping = liveTyping
        preferences.silenceStopMs = silenceStopMs
        preferences.spokenPunctuation = spokenPunctuation
        preferences.voiceProcessing = voiceProcessing
        preferences.vocabulary = vocabulary
        preferences.save()
    }
}
