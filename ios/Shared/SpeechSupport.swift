import AVFAudio
import Foundation
import Speech

/// Elige el módulo de Apple Speech para un idioma, igual en la app y en el teclado: así
/// los dos usan el modelo que la app descargó.
enum SpeechSupport {
    enum Module {
        case speech(SpeechTranscriber)
        case dictation(DictationTranscriber)

        var raw: any SpeechModule {
            switch self {
            case .speech(let transcriber): return transcriber
            case .dictation(let transcriber): return transcriber
            }
        }
    }

    enum ModelStatus {
        case installed
        case downloadable
        case unsupported
    }

    /// `SpeechTranscriber` si está disponible y tiene el idioma; si no, `DictationTranscriber`.
    static func module(for locale: Locale) async -> Module? {
        if SpeechTranscriber.isAvailable,
           let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            return .speech(SpeechTranscriber(
                locale: supported,
                transcriptionOptions: [],
                reportingOptions: [.volatileResults],
                attributeOptions: []
            ))
        }
        if let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            // El preset largo y progresivo es el que da resultados provisionales.
            return .dictation(DictationTranscriber(locale: supported, preset: .progressiveLongDictation))
        }
        return nil
    }

    static func status(of module: Module) async -> ModelStatus {
        switch await AssetInventory.status(forModules: [module.raw]) {
        case .installed:
            return .installed
        case .unsupported:
            return .unsupported
        default:
            return .downloadable
        }
    }
}
