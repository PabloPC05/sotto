import SwiftUI
import UIKit

/// Una sola pantalla: puesta en marcha, ajustes y un campo para probar el teclado.
struct SetupView: View {
    @StateObject private var settings = SettingsModel()
    @StateObject private var setup = SetupModel()
    @State private var testText = ""
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    /// Lo que la guía 5.1.1 pide decir claro: qué se recoge (nada) y qué se hace con la voz.
    private static let privacyNotes = [
        "Todo pasa en el iPhone: tu voz se transcribe con el reconocimiento de Apple en el propio teléfono y el audio se tira al terminar.",
        "Globo no usa la red, no guarda audio, no recoge lo que escribes y no tiene publicidad ni seguimiento.",
        "El teclado no se usa en los campos de contraseña ni de teléfono: de eso se encarga iOS."
    ]

    var body: some View {
        NavigationStack {
            List {
                Section("Puesta en marcha") {
                    StepRow(
                        done: setup.microphone,
                        title: "Micrófono",
                        detail: setup.microphone
                            ? "Concedido. La voz se transcribe en el propio iPhone."
                            : "Hace falta para dictar. Nada de lo que digas sale del iPhone.",
                        actionTitle: setup.microphone ? nil : "Permitir"
                    ) {
                        setup.requestMicrophone()
                    }

                    ForEach(SetupModel.languages, id: \.self) { language in
                        StepRow(
                            done: setup.state(of: language) == .installed,
                            title: "Idioma: \(SetupModel.name(of: language))",
                            detail: setup.detail(of: language),
                            actionTitle: setup.actionTitle(for: language)
                        ) {
                            Task { await setup.download(language) }
                        }
                    }

                    StepRow(
                        done: false,
                        title: "Añadir el teclado",
                        detail: "Ajustes › General › Teclado › Teclados › Añadir teclado › Globo. Al cambiar con 🌐 empieza a dictar; ✓ escribe lo dicho y vuelve solo.",
                        actionTitle: "Abrir Ajustes"
                    ) {
                        openSettings()
                    }

                    StepRow(
                        done: false,
                        title: "Permitir acceso completo",
                        detail: "Es lo que deja al teclado llegar al micrófono. Sin él no puede dictar; lo dice en una línea y la 🌐 sigue ahí para volver a tu teclado.",
                        actionTitle: "Abrir Ajustes"
                    ) {
                        openSettings()
                    }
                }

                Section {
                    ForEach(Self.privacyNotes, id: \.self) { note in
                        Text(note).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Privacidad")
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
                }

                Section("Prueba") {
                    TextField("Escribe aquí y cambia al teclado Globo", text: $testText, axis: .vertical)
                        .lineLimit(3...6)
                        .textFieldStyle(.roundedBorder)
                }
            }
            .navigationTitle("Globo")
            .task {
                await setup.refresh()
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active else { return }
                settings.reload()
                Task { await setup.refresh() }
            }
        }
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
