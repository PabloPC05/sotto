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

    /// Lo que contestó `supportedLocale` para un idioma, ya resuelto. Se recuerda esto y no
    /// el `Module` porque el módulo se construye nuevo en cada dictado.
    private enum ResolvedKind {
        case speech(Locale)
        case dictation(Locale)
        case unsupported
    }

    /// Resuelto por `locale.identifier`, el del idioma pedido y no el que acaba dando Apple.
    @MainActor private static var resolved: [String: ResolvedKind] = [:]
    /// Idiomas ya reservados en este proceso; ver `reserve(_:)`.
    @MainActor private static var reserved: Set<String> = []

    /// Deja hechos el idioma y la reserva antes del primer dictado: se llama al abrir el
    /// teclado, que es cuando hay tiempo para ello.
    @MainActor
    static func warmUp(locale: Locale) async {
        if let module = await module(for: locale) {
            _ = await status(of: module)
        }
    }

    /// `SpeechTranscriber` si está disponible y tiene el idioma; si no, `DictationTranscriber`.
    /// Para un idioma ya resuelto sale de la caché, sin volver a preguntar a Apple.
    @MainActor
    static func module(for locale: Locale) async -> Module? {
        if let kind = resolved[locale.identifier] {
            return make(kind)
        }
        if SpeechTranscriber.isAvailable,
           let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            let kind = ResolvedKind.speech(supported)
            await reserve(supported)
            resolved[locale.identifier] = kind
            return make(kind)
        }
        if let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            // El preset largo y progresivo es el que da resultados provisionales.
            let kind = ResolvedKind.dictation(supported)
            await reserve(supported)
            resolved[locale.identifier] = kind
            return make(kind)
        }
        resolved[locale.identifier] = ResolvedKind.unsupported
        return nil
    }

    /// Un `Module` nuevo a partir del idioma que se recordó.
    @MainActor
    private static func make(_ kind: ResolvedKind) -> Module? {
        switch kind {
        case .speech(let locale):
            return .speech(SpeechTranscriber(
                locale: locale,
                transcriptionOptions: [],
                reportingOptions: [.volatileResults],
                attributeOptions: []
            ))
        case .dictation(let locale):
            return .dictation(DictationTranscriber(locale: locale, preset: .progressiveLongDictation))
        case .unsupported:
            return nil
        }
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

    @MainActor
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
