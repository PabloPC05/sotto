import AVFAudio
import Combine
import Foundation
import Speech

/// La puesta en marcha: permiso de micrófono y descarga de los modelos de idioma de Apple.
/// Se enseñan los dos de la pastilla ES/EN del teclado: el teclado cambia de idioma sin pasar
/// por la app, así que los dos tienen que poder estar listos.
@MainActor
final class SetupModel: ObservableObject {
    enum ModelState: Equatable {
        case unknown
        case installed
        case downloadable
        case downloading(Double)
        case unsupported
        case failed(String)
    }

    /// El permiso de micrófono. Si ya se denegó, iOS ignora la petición y no vuelve a preguntar:
    /// la pantalla tiene que mandar a Ajustes en lugar de ofrecer «Permitir».
    enum MicrophonePermission: Equatable {
        case undetermined
        case denied
        case granted

        init(_ status: AVAudioApplication.recordPermission) {
            switch status {
            case .granted:
                self = .granted
            case .denied:
                self = .denied
            case .undetermined:
                self = .undetermined
            @unknown default:
                self = .undetermined
            }
        }
    }

    /// Los dos idiomas de la pastilla, en el orden en que se enseñan.
    static let languages = ["es-ES", "en-US"]

    @Published private(set) var microphonePermission: MicrophonePermission = .undetermined
    @Published private(set) var keyboardEnabled = false
    @Published private(set) var models: [String: ModelState] = [:]

    private var modules: [String: SpeechSupport.Module] = [:]
    private var installing: String?

    static func name(of language: String) -> String {
        language == "en-US" ? "Inglés (en-US)" : "Español (es-ES)"
    }

    func state(of language: String) -> ModelState {
        models[language] ?? .unknown
    }

    func detail(of language: String) -> String {
        switch state(of: language) {
        case .installed:
            return "Descargado en este iPhone."
        case .downloadable:
            return "Falta el modelo de Apple para este idioma."
        case .downloading(let fraction):
            return "Descargando… \(Int(fraction * 100)) %"
        case .unsupported:
            return "Apple no reconoce este idioma en este iPhone."
        case .failed(let reason):
            return reason
        case .unknown:
            return "Comprobando el modelo…"
        }
    }

    func canDownload(_ language: String) -> Bool {
        switch state(of: language) {
        case .downloadable, .failed:
            // Un fallo no deja el modelo a medias: reintentar vuelve a pedir la descarga.
            return true
        default:
            return false
        }
    }

    func refresh() async {
        setMicrophone(MicrophonePermission(AVAudioApplication.shared.recordPermission))
        keyboardEnabled = Self.isKeyboardAdded
        for language in Self.languages {
            await check(language)
        }
    }

    func requestMicrophone() {
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            Task { @MainActor in
                self?.setMicrophone(granted ? .granted : .denied)
            }
        }
    }

    private func setMicrophone(_ permission: MicrophonePermission) {
        microphonePermission = permission
        // La marca que lee el teclado: dentro de la extensión el permiso es el que el proceso
        // leyó al abrirse, así que un teclado abierto antes de concederlo seguiría diciendo que no.
        GloboSharedState.microphoneAllowed = permission == .granted
    }

    /// Si el teclado de Globo está entre los del sistema. La lista de teclados solo se puede
    /// leer desde la app: la extensión no la ve.
    private static var isKeyboardAdded: Bool {
        let identifier = "\(Bundle.main.bundleIdentifier ?? "com.ppardocotos.globo.beta").keyboard"
        let keyboards = UserDefaults.standard.array(forKey: "AppleKeyboards") as? [String] ?? []
        // El sistema añade el idioma al identificador según cómo se añadió (`…keyboard-es_ES`).
        return keyboards.contains { $0 == identifier || $0.hasPrefix("\(identifier)-") }
    }

    private func check(_ language: String) async {
        guard installing != language else { return }
        guard let module = await SpeechSupport.module(for: Locale(identifier: language)) else {
            models[language] = .unsupported
            return
        }
        modules[language] = module
        switch await SpeechSupport.status(of: module) {
        case .installed:
            models[language] = .installed
        case .downloadable:
            models[language] = .downloadable
        case .unsupported:
            models[language] = .unsupported
        }
    }

    func download(_ language: String) async {
        guard let module = modules[language], installing == nil else { return }
        installing = language
        defer { installing = nil }
        models[language] = .downloading(0)
        do {
            _ = try? await AssetInventory.reserve(locale: Locale(identifier: language))
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module.raw]) else {
                models[language] = .installed
                return
            }
            let progress = request.progress
            let monitor = Task { [weak self] in
                while !Task.isCancelled {
                    self?.models[language] = .downloading(progress.fractionCompleted)
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            do {
                try await request.downloadAndInstall()
                monitor.cancel()
                models[language] = .installed
            } catch {
                monitor.cancel()
                models[language] = .failed(error.localizedDescription)
            }
        } catch {
            models[language] = .failed(error.localizedDescription)
        }
    }
}
