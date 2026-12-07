import AVFoundation
import Combine
import Foundation
import Speech

/// La puesta en marcha: permiso de micrófono y descarga del modelo de idioma de Apple.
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

    @Published private(set) var microphone = false
    @Published private(set) var model: ModelState = .unknown

    private var module: SpeechSupport.Module?
    private var language = "es-ES"
    private var installing = false

    var modelDone: Bool { model == .installed }

    var modelDetail: String {
        switch model {
        case .installed:
            return "El idioma está listo en este iPhone."
        case .downloadable:
            return "El modelo de Apple para este idioma aún no está descargado."
        case .downloading(let fraction):
            return "Descargando… \(Int(fraction * 100)) %"
        case .unsupported:
            return "Apple no reconoce este idioma en este iPhone. Elige español o inglés."
        case .failed(let reason):
            return reason
        case .unknown:
            return "Comprobando el modelo…"
        }
    }

    var canDownload: Bool { model == .downloadable }

    func refresh(language: String) async {
        self.language = language
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        await checkModel()
    }

    func requestMicrophone() {
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            Task { @MainActor in
                self?.microphone = granted
            }
        }
    }

    func checkModel() async {
        guard !installing else { return }
        module = await SpeechSupport.module(for: Locale(identifier: language))
        guard let module else {
            model = .unsupported
            return
        }
        switch await SpeechSupport.status(of: module) {
        case .installed:
            model = .installed
        case .downloadable:
            model = .downloadable
        case .unsupported:
            model = .unsupported
        }
    }

    func download() async {
        guard let module, !installing else { return }
        installing = true
        defer { installing = false }
        model = .downloading(0)
        let locale = Locale(identifier: language)
        do {
            _ = try? await AssetInventory.reserve(locale: locale)
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module.raw]) else {
                model = .installed
                return
            }
            let progress = request.progress
            let monitor = Task { [weak self] in
                while !Task.isCancelled {
                    self?.model = .downloading(progress.fractionCompleted)
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            defer { monitor.cancel() }
            try await request.downloadAndInstall()
            model = .installed
        } catch {
            model = .failed(error.localizedDescription)
        }
    }
}
