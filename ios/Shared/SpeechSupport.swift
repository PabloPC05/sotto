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

    /// Idiomas ya reservados en este proceso; ver `reserve(_:)`.
    @MainActor private static var reserved: Set<String> = []

    /// `SpeechTranscriber` si está disponible y tiene el idioma; si no, `DictationTranscriber`.
    static func module(for locale: Locale) async -> Module? {
        if SpeechTranscriber.isAvailable,
           let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            await reserve(supported)
            return .speech(SpeechTranscriber(
                locale: supported,
                transcriptionOptions: [],
                reportingOptions: [.volatileResults],
                attributeOptions: []
            ))
        }
        if let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            // El preset largo y progresivo es el que da resultados provisionales.
            await reserve(supported)
            return .dictation(DictationTranscriber(locale: supported, preset: .progressiveLongDictation))
        }
        return nil
    }

    /// Reserva el idioma para este contenedor. La reserva es de cada bundle (la app y el
    /// teclado son dos) y no basta con que el otro la haya hecho: sin reservar aquí,
    /// `AssetInventory.status` sigue diciendo `downloadable` aunque el modelo esté
    /// descargado, y el teclado se niega a dictar para siempre.
    /// Lo reservado se apunta en `reserved` para no repetirlo en cada dictado.
    @MainActor
    static func reserve(_ locale: Locale) async {
        guard !reserved.contains(locale.identifier) else { return }
        do {
            _ = try await AssetInventory.reserve(locale: locale)
            reserved.insert(locale.identifier)
        } catch {
            // Sin apuntar nada: así el dictado siguiente lo vuelve a intentar.
        }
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
