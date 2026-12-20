import SwiftUI
import UIKit

/// Una sola pantalla: puesta en marcha, ajustes y un campo para probar el teclado.
struct SetupView: View {
    @StateObject private var settings = SettingsModel()
    @StateObject private var setup = SetupModel()
    @State private var testText = ""
    /// Con todo listo, el detalle de permisos arranca plegado: la pantalla enseña el estado.
    @State private var showsReadinessDetails = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Form {
                readinessSection
                dictationSection
                textAndAudioSection
                testSection
            }
            .navigationTitle("Sotto")
            .navigationBarTitleDisplayMode(.large)
            .scrollDismissesKeyboard(.interactively)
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

    // MARK: Puesta en marcha

    private var isReady: Bool {
        setup.microphonePermission == .granted && setup.keyboardEnabled && !installedLanguages.isEmpty
    }

    private var installedLanguages: [String] {
        SetupModel.languages.filter { setup.state(of: $0) == .installed }
    }

    private var missingLanguages: [String] {
        SetupModel.languages.filter { setup.state(of: $0) != .installed }
    }

    @ViewBuilder
    private var readinessSection: some View {
        Section {
            if isReady {
                DisclosureGroup(isExpanded: $showsReadinessDetails) {
                    microphoneDetailRow
                    ForEach(SetupModel.languages, id: \.self) { language in
                        languageDetailRow(language)
                    }
                    keyboardDetailRow
                } label: {
                    readyHeader
                }
            } else {
                pendingSteps
            }
        } header: {
            Text("Puesta en marcha")
        }
    }

    private var readyHeader: some View {
        HStack(spacing: 12) {
            StatusIcon(symbol: "waveform", tint: .green)
            VStack(alignment: .leading, spacing: 2) {
                Text("Listo para dictar")
                    .font(.body.weight(.semibold))
                Text("Micrófono, idioma y teclado en orden.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var pendingSteps: some View {
        if setup.microphonePermission != .granted {
            StepRow(
                symbol: "mic.fill",
                tint: setup.microphonePermission == .denied ? .red : .orange,
                title: "Micrófono",
                detail: microphoneDetail,
                actionTitle: microphoneActionTitle,
                // Con el permiso denegado solo queda salir a Ajustes: el botón va discreto.
                actionProminent: setup.microphonePermission != .denied
            ) {
                if setup.microphonePermission == .denied {
                    openSettings()
                } else {
                    setup.requestMicrophone()
                }
            }
        }

        ForEach(missingLanguages, id: \.self) { language in
            StepRow(
                symbol: "globe",
                tint: .blue,
                title: SetupModel.name(of: language),
                detail: setup.detail(of: language),
                progress: downloadingFraction(language),
                actionTitle: setup.canDownload(language) ? "Descargar" : nil
            ) {
                Task { await setup.download(language) }
            }
        }

        if !setup.keyboardEnabled {
            StepRow(
                symbol: "keyboard",
                tint: .purple,
                title: "Teclado",
                detail: keyboardDetail,
                actionTitle: "Abrir Ajustes",
                actionProminent: false
            ) {
                openSettings()
            }
        }
    }

    private var microphoneDetailRow: some View {
        StatusDetailRow(
            symbol: "mic.fill",
            tint: .green,
            title: "Micrófono",
            state: "Concedido"
        )
    }

    private func languageDetailRow(_ language: String) -> some View {
        StatusDetailRow(
            symbol: "globe",
            tint: .blue,
            title: SetupModel.name(of: language),
            state: languageStateText(language),
            actionTitle: setup.canDownload(language) ? "Descargar" : nil
        ) {
            Task { await setup.download(language) }
        }
    }

    private var keyboardDetailRow: some View {
        StatusDetailRow(
            symbol: "keyboard",
            tint: .purple,
            title: "Teclado",
            state: "Añadido",
            actionTitle: "Ajustes"
        ) {
            openSettings()
        }
    }

    // MARK: Dictado

    private var dictationSection: some View {
        Section {
            Picker(selection: $settings.language) {
                Text("Español").tag("es-ES")
                Text("Inglés").tag("en-US")
            } label: {
                Label("Idioma", systemImage: "globe")
            }

            Toggle(isOn: $settings.autoStart) {
                Label("Empezar a grabar al abrir", systemImage: "mic.fill")
            }

            Toggle(isOn: $settings.returnAfterInsert) {
                Label("Volver al teclado anterior", systemImage: "arrow.uturn.backward")
            }

            Toggle(isOn: $settings.liveTyping) {
                Label("Escribir mientras hablas", systemImage: "text.cursor")
            }

            Picker(selection: $settings.silenceStopMs) {
                Text("No").tag(0)
                Text("1,5 s").tag(1500)
                Text("2,5 s").tag(2500)
            } label: {
                Label("Cortar tras un silencio", systemImage: "timer")
            }
            .pickerStyle(.menu)
        } header: {
            Text("Dictado")
        } footer: {
            Text("La pastilla ES/EN del teclado cambia el idioma; cada uno necesita su modelo descargado. «Escribir mientras hablas» escribe lo que se va entendiendo en el campo; al terminar se cambia por el texto definitivo.")
        }
    }

    // MARK: Texto y audio

    private var textAndAudioSection: some View {
        Section {
            Toggle(isOn: $settings.spokenPunctuation) {
                Label("Puntuación hablada", systemImage: "quote.bubble")
            }

            Toggle(isOn: $settings.voiceProcessing) {
                Label("Filtrar ruido y música", systemImage: "ear")
            }

            NavigationLink {
                VocabularyEditor(settings: settings)
            } label: {
                LabeledContent {
                    Text(vocabularyCountLabel(vocabularyCount(settings.vocabulary)))
                        .foregroundStyle(.secondary)
                } label: {
                    Label("Vocabulario propio", systemImage: "text.book.closed")
                }
            }
        } header: {
            Text("Texto y audio")
        } footer: {
            Text("«Filtrar ruido y música»: apagado, el dictado arranca antes; encendido, descarta música y ruido de fondo. Con auriculares Bluetooth puede añadir latencia al pasar al perfil de voz.")
        }
    }

    // MARK: Prueba

    private var testSection: some View {
        Section {
            TextField("Pulsa aquí y cambia al teclado Sotto", text: $testText, axis: .vertical)
                .lineLimit(3...6)
                .textFieldStyle(.plain)

            if !testText.isEmpty {
                Button("Limpiar") {
                    testText = ""
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        } header: {
            Text("Prueba")
        } footer: {
            Text("Abre el teclado Sotto con el 🌐 en cualquier app y dicta: lo que digas se escribe en este campo.")
        }
    }

    // MARK: Datos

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

    private func downloadingFraction(_ language: String) -> Double? {
        guard case .downloading(let fraction) = setup.state(of: language) else { return nil }
        return fraction
    }

    private func languageStateText(_ language: String) -> String {
        switch setup.state(of: language) {
        case .installed:
            return "Listo"
        case .downloadable:
            return "Sin descargar"
        case .downloading(let fraction):
            return "\(Int(fraction * 100)) %"
        case .unsupported:
            return "No compatible"
        case .failed:
            return "Fallo"
        case .unknown:
            return "Comprobando"
        }
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        openURL(url)
    }
}

/// Los términos propios: una línea por término, o `como suena=cómo se escribe`.
/// Se guardan en el App Group mientras se escribe, como el resto de ajustes.
private struct VocabularyEditor: View {
    @ObservedObject var settings: SettingsModel

    private var termCount: Int { vocabularyCount(settings.vocabulary) }

    var body: some View {
        Form {
            Section {
                TextEditor(text: $settings.vocabulary)
                    .font(.body)
                    .frame(minHeight: 160)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Términos")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Un término por línea, o «como suena=cómo se escribe» («cuod=Quod»).")
                    Text(vocabularyFooterLabel(termCount))
                }
            }

            Section {
                Button(role: .destructive) {
                    settings.resetVocabulary()
                } label: {
                    Label("Restablecer los términos por defecto", systemImage: "arrow.counterclockwise")
                }
                .disabled(settings.vocabulary == GloboPreferences.standard.vocabulary)
            }
        }
        .navigationTitle("Vocabulario propio")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Un paso pendiente: la caja con el icono, qué falta y el botón que lo arregla.
private struct StepRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    var progress: Double? = nil
    var actionTitle: String? = nil
    var actionProminent = true
    var action: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            StatusIcon(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.body.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let progress {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                }
                actionButton
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    /// El estilo cambia el tipo del botón, así que cada uno va en su rama.
    @ViewBuilder
    private var actionButton: some View {
        if let actionTitle {
            Group {
                if actionProminent {
                    Button(actionTitle, action: action)
                        .buttonStyle(.borderedProminent)
                } else {
                    Button(actionTitle, action: action)
                        .buttonStyle(.bordered)
                }
            }
            .controlSize(.small)
            .padding(.top, 2)
        }
    }
}

/// Una línea del detalle plegado: el estado a la derecha y, si toca, un botón pequeño.
private struct StatusDetailRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let state: String
    var actionTitle: String? = nil
    var action: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            StatusIcon(symbol: symbol, tint: tint)
            Text(title)
            Spacer(minLength: 8)
            Text(state)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }
}

/// La caja redondeada del icono, como las de Ajustes de iOS.
private struct StatusIcon: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(tint.gradient, in: .rect(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Los términos que usa el teclado, pero sin el tope de 20 del reconocedor: aquí se
/// cuenta lo que hay escrito, no lo que cabe en el aviso del `AnalysisContext`.
private func vocabularyCount(_ vocabulary: String) -> Int {
    var terms: [String] = []
    for line in vocabulary.split(whereSeparator: \.isNewline) {
        let sides = line.split(separator: "=", maxSplits: 1)
        let written = String(sides.count == 2 ? sides[1] : sides[0])
            .trimmingCharacters(in: .whitespaces)
        guard !written.isEmpty, !terms.contains(written) else { continue }
        terms.append(written)
    }
    return terms.count
}

/// «Ninguno», «1 término», «6 términos»: el valor de la derecha de «Vocabulario propio».
private func vocabularyCountLabel(_ count: Int) -> String {
    switch count {
    case 0:
        return "Ninguno"
    case 1:
        return "1 término"
    default:
        return "\(count) términos"
    }
}

/// El contador del pie del editor.
private func vocabularyFooterLabel(_ count: Int) -> String {
    switch count {
    case 0:
        return "Todavía no hay términos propios."
    case 1:
        return "1 término configurado."
    default:
        return "\(count) términos configurados."
    }
}
