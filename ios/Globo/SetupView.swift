import SwiftUI
import UIKit

/// Una sola pantalla: puesta en marcha, ajustes y un campo para probar el teclado.
struct SetupView: View {
    @StateObject private var settings = SettingsModel()
    @StateObject private var setup = SetupModel()
    @State private var testText = ""
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            List {
                Section("Puesta en marcha") {
                    StepRow(
                        done: setup.microphonePermission == .granted,
                        title: "Micrófono",
                        detail: microphoneDetail,
                        actionTitle: microphoneActionTitle
                    ) {
                        // Con el permiso ya denegado, iOS ignora la petición sin avisar: solo queda Ajustes.
                        if setup.microphonePermission == .denied {
                            openSettings()
                        } else {
                            setup.requestMicrophone()
                        }
                    }

                    ForEach(SetupModel.languages, id: \.self) { language in
                        StepRow(
                            done: setup.state(of: language) == .installed,
                            title: "Idioma: \(SetupModel.name(of: language))",
                            detail: setup.detail(of: language),
                            actionTitle: setup.canDownload(language) ? "Descargar" : nil
                        ) {
                            Task { await setup.download(language) }
                        }
                    }

                    StepRow(
                        done: setup.keyboardEnabled,
                        title: "Teclado y Acceso completo",
                        detail: keyboardDetail,
                        actionTitle: "Abrir Ajustes"
                    ) {
                        openSettings()
                    }
                }

                Section("Ajustes") {
                    Picker("Idioma", selection: $settings.language) {
                        Text("Español").tag("es-ES")
                        Text("Inglés").tag("en-US")
                    }
                    .pickerStyle(.segmented)

                    Toggle("Empezar a grabar al aparecer", isOn: $settings.autoStart)
                    Toggle("Volver al teclado anterior al terminar", isOn: $settings.returnAfterInsert)

                    Picker("Cortar solo tras un silencio", selection: $settings.silenceStopMs) {
                        Text("No").tag(0)
                        Text("1,5 s").tag(1500)
                        Text("2,5 s").tag(2500)
                    }

                    Toggle("Puntuación hablada", isOn: $settings.spokenPunctuation)

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Filtrar ruido y música", isOn: $settings.voiceProcessing)
                        Text("En auriculares Bluetooth puede añadir latencia al cambiar al perfil de voz.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Prueba") {
                    TextField("Escribe aquí y cambia al teclado Sotto", text: $testText, axis: .vertical)
                        .lineLimit(3...6)
                        .textFieldStyle(.roundedBorder)
                }
            }
            .navigationTitle("Sotto")
            .task {
                await setup.refresh()
            }
            // Los permisos y el teclado se cambian en Ajustes: al volver, se vuelven a mirar.
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                Task { await setup.refresh() }
            }
        }
    }

    private var microphoneDetail: String {
        switch setup.microphonePermission {
        case .granted:
            return "Concedido."
        case .denied:
            return "Denegado. Actívalo en Ajustes › Sotto › Micrófono."
        case .undetermined:
            return "Sotto necesita el micrófono para dictar. Nada de lo que digas sale del iPhone."
        }
    }

    private var microphoneActionTitle: String? {
        switch setup.microphonePermission {
        case .granted:
            return nil
        case .denied:
            return "Abrir Ajustes"
        case .undetermined:
            return "Permitir"
        }
    }

    private var keyboardDetail: String {
        setup.keyboardEnabled
            ? "Ya está añadido. Recuerda activar «Permitir acceso completo» en Ajustes › General › Teclado › Teclados › Sotto."
            : "Ajustes › General › Teclado › Teclados › Añadir teclado › Sotto, y activa «Permitir acceso completo»."
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        openURL(url)
    }
}

/// Un paso de la puesta en marcha: marca verde si ya está y, si falta, un botón.
private struct StepRow: View {
    let done: Bool
    let title: String
    let detail: String
    var actionTitle: String?
    var action: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(done ? Color.green : Color.secondary)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
                if let actionTitle {
                    Button(actionTitle, action: action)
                        .buttonStyle(.bordered)
                        .padding(.top, 4)
                }
            }
        }
    }
}
