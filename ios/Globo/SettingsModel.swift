import Combine
import Foundation

/// Los ajustes de la app; cada cambio se guarda en el App Group que lee el teclado.
final class SettingsModel: ObservableObject {
    @Published var language: String { didSet { save() } }
    @Published var autoStart: Bool { didSet { save() } }
    @Published var returnAfterInsert: Bool { didSet { save() } }
    @Published var silenceStopMs: Int { didSet { save() } }
    @Published var spokenPunctuation: Bool { didSet { save() } }
    @Published var voiceProcessing: Bool { didSet { save() } }

    init() {
        let preferences = GloboPreferences.load()
        language = preferences.language
        autoStart = preferences.autoStart
        returnAfterInsert = preferences.returnAfterInsert
        silenceStopMs = preferences.silenceStopMs
        spokenPunctuation = preferences.spokenPunctuation
        voiceProcessing = preferences.voiceProcessing
    }

    private func save() {
        var preferences = GloboPreferences.load()
        preferences.language = language
        preferences.autoStart = autoStart
        preferences.returnAfterInsert = returnAfterInsert
        preferences.silenceStopMs = silenceStopMs
        preferences.spokenPunctuation = spokenPunctuation
        preferences.voiceProcessing = voiceProcessing
        preferences.save()
    }
}
