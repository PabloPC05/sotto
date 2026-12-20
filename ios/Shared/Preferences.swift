import Foundation

/// Claves y valores por defecto de los ajustes compartidos (docs/SPEC.md).
/// El teclado los lee en cada `viewWillAppear`; sin Acceso completo no ve el App Group
/// y se queda con los valores por defecto.
enum GloboPreferenceKey {
    /// Del Info.plist (`GLOBO_APP_GROUP` en `Base.xcconfig`), el mismo en la app y el teclado.
    static let appGroup = Bundle.main.object(forInfoDictionaryKey: "GloboAppGroup") as? String
        ?? "group.com.ppardocotos.globo.beta"
    static let language = "language"
    static let autoStart = "autoStart"
    static let returnAfterInsert = "returnAfterInsert"
    static let liveTyping = "liveTyping"
    static let silenceStopMs = "silenceStopMs"
    static let spokenPunctuation = "spokenPunctuation"
    static let voiceProcessing = "voiceProcessing"
    static let vocabulary = "vocabulary"
    static let microphoneAllowed = "microphoneAllowed"
}

struct GloboPreferences {
    var language: String
    var autoStart: Bool
    var returnAfterInsert: Bool
    /// «Escribir mientras hablas»: lo que se va entendiendo se escribe en el campo, no solo en
    /// la línea del teclado. Al terminar se retira y entra el texto definitivo, así que el
    /// resultado es el mismo que con el ajuste apagado.
    var liveTyping: Bool
    var silenceStopMs: Int
    var spokenPunctuation: Bool
    /// Pide al sistema que filtre ruido y música del micrófono antes de que el audio llegue
    /// al reconocedor. Apagado por defecto: encenderlo monta `VoiceProcessingIO` al abrir el
    /// micro y cuesta 200–500 ms más de arranque, hasta ~1 s con auriculares Bluetooth, que
    /// cambian al perfil de voz. Apagado, el reconocedor oye lo que hay. Se enciende en la
    /// app cuando hay música fuerte.
    var voiceProcessing: Bool
    /// Términos propios, una línea por término; ver «Términos propios» en docs/SPEC.md.
    var vocabulary: String

    static let standard = GloboPreferences(
        language: "es-ES",
        autoStart: true,
        returnAfterInsert: true,
        liveTyping: true,
        silenceStopMs: 0,
        spokenPunctuation: true,
        voiceProcessing: false,
        vocabulary: "Quod\nCatala\nBadulaque\nCiTIUS\nOSIX\nSotto"
    )

    var locale: Locale { Locale(identifier: language) }
    /// El otro idioma de la pastilla ES/EN.
    var otherLanguage: String { language == "en-US" ? "es-ES" : "en-US" }
    var pill: String { language == "en-US" ? "EN" : "ES" }

    /// Los términos como se escriben, para sesgar el reconocedor (`AnalysisContext`).
    /// Se queda con el lado derecho de cada línea y con un tope: el contexto es un aviso,
    /// no una lista larga.
    var vocabularyTerms: [String] {
        var terms: [String] = []
        for line in vocabulary.split(whereSeparator: \.isNewline) {
            let sides = line.split(separator: "=", maxSplits: 1)
            let written = String(sides.count == 2 ? sides[1] : sides[0])
                .trimmingCharacters(in: .whitespaces)
            guard !written.isEmpty, !terms.contains(written) else { continue }
            terms.append(written)
            if terms.count == Self.maximumVocabularyTerms { break }
        }
        return terms
    }

    /// Más términos que esto no ayudan al reconocedor.
    private static let maximumVocabularyTerms = 20

    static func load() -> GloboPreferences {
        guard let defaults = UserDefaults(suiteName: GloboPreferenceKey.appGroup) else {
            return .standard
        }
        var preferences = GloboPreferences.standard
        if let language = defaults.string(forKey: GloboPreferenceKey.language) {
            preferences.language = language
        }
        if defaults.object(forKey: GloboPreferenceKey.autoStart) != nil {
            preferences.autoStart = defaults.bool(forKey: GloboPreferenceKey.autoStart)
        }
        if defaults.object(forKey: GloboPreferenceKey.returnAfterInsert) != nil {
            preferences.returnAfterInsert = defaults.bool(forKey: GloboPreferenceKey.returnAfterInsert)
        }
        if defaults.object(forKey: GloboPreferenceKey.liveTyping) != nil {
            preferences.liveTyping = defaults.bool(forKey: GloboPreferenceKey.liveTyping)
        }
        if defaults.object(forKey: GloboPreferenceKey.silenceStopMs) != nil {
            preferences.silenceStopMs = defaults.integer(forKey: GloboPreferenceKey.silenceStopMs)
        }
        if defaults.object(forKey: GloboPreferenceKey.spokenPunctuation) != nil {
            preferences.spokenPunctuation = defaults.bool(forKey: GloboPreferenceKey.spokenPunctuation)
        }
        if defaults.object(forKey: GloboPreferenceKey.voiceProcessing) != nil {
            preferences.voiceProcessing = defaults.bool(forKey: GloboPreferenceKey.voiceProcessing)
        }
        // Un vocabulario vacío es un vocabulario apagado: solo se respeta si está guardado.
        if let vocabulary = defaults.string(forKey: GloboPreferenceKey.vocabulary) {
            preferences.vocabulary = vocabulary
        }
        return preferences
    }

    func save() {
        guard let defaults = UserDefaults(suiteName: GloboPreferenceKey.appGroup) else { return }
        defaults.set(language, forKey: GloboPreferenceKey.language)
        defaults.set(autoStart, forKey: GloboPreferenceKey.autoStart)
        defaults.set(returnAfterInsert, forKey: GloboPreferenceKey.returnAfterInsert)
        defaults.set(liveTyping, forKey: GloboPreferenceKey.liveTyping)
        defaults.set(silenceStopMs, forKey: GloboPreferenceKey.silenceStopMs)
        defaults.set(spokenPunctuation, forKey: GloboPreferenceKey.spokenPunctuation)
        defaults.set(voiceProcessing, forKey: GloboPreferenceKey.voiceProcessing)
        defaults.set(vocabulary, forKey: GloboPreferenceKey.vocabulary)
    }
}

/// Lo que el App Group guarda y no es un ajuste, así que `save()` no lo pisa.
enum GloboSharedState {
    /// La app lo pone a true al conceder el micrófono. Dentro de la extensión,
    /// `AVCaptureDevice.authorizationStatus` y `recordPermission` devuelven lo que el proceso
    /// leyó al abrirse: un teclado abierto antes de conceder el permiso seguiría diciendo que
    /// no. Hex hace lo mismo con `app.microphoneAllowed`.
    static var microphoneAllowed: Bool {
        get { defaults?.bool(forKey: GloboPreferenceKey.microphoneAllowed) ?? false }
        set { defaults?.set(newValue, forKey: GloboPreferenceKey.microphoneAllowed) }
    }

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: GloboPreferenceKey.appGroup)
    }
}
