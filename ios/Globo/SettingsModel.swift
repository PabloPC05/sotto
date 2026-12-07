import Combine
import Foundation

/// Los ajustes de la app; cada cambio se guarda en el App Group que lee el teclado.
@MainActor
final class SettingsModel: ObservableObject {
    @Published var language: String { didSet { save() } }
    @Published var autoStart: Bool { didSet { save() } }
    @Published var returnAfterInsert: Bool { didSet { save() } }
    @Published var silenceStopMs: Int { didSet { save() } }
    @Published var spokenPunctuation: Bool { didSet { save() } }

    private var reloading = false

    init() {
        let preferences = GloboPreferences.load()
        language = preferences.language
        autoStart = preferences.autoStart
        returnAfterInsert = preferences.returnAfterInsert
        silenceStopMs = preferences.silenceStopMs
        spokenPunctuation = preferences.spokenPunctuation
    }

    func reload() {
        reloading = true
        defer { reloading = false }
        let preferences = GloboPreferences.load()
        if language != preferences.language { language = preferences.language }
        if autoStart != preferences.autoStart { autoStart = preferences.autoStart }
        if returnAfterInsert != preferences.returnAfterInsert { returnAfterInsert = preferences.returnAfterInsert }
        if silenceStopMs != preferences.silenceStopMs { silenceStopMs = preferences.silenceStopMs }
        if spokenPunctuation != preferences.spokenPunctuation { spokenPunctuation = preferences.spokenPunctuation }
    }

    private func save() {
        guard !reloading else { return }
        var preferences = GloboPreferences.load()
        preferences.language = language
        preferences.autoStart = autoStart
        preferences.returnAfterInsert = returnAfterInsert
        preferences.silenceStopMs = silenceStopMs
        preferences.spokenPunctuation = spokenPunctuation
        preferences.save()
    }
}
