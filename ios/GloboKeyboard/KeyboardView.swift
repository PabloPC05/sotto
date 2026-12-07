import UIKit

/// La interfaz del teclado: la barra de dictado de hex —lo que se va entendiendo, las bolitas, ✕
/// y ✓— sobre una fila de teclas del sistema. Globo no escribe letras: la 🌐 es el botón de
/// «dicta y pega». Solo UIKit.
///
/// La barra y los keycaps siguen hex (MIT): ios/HEXShared/FullKeyboard/HexKeyViews.swift
/// (`HexKeyRecordingPanel` y `PanelKeyButton`).
final class KeyboardView: UIView {
    /// Alto de la barra: lo que ocupa una barra de dictado, sin teclas de letras.
    static let height: CGFloat = 127

    var onCancel: (() -> Void)?
    var onDone: (() -> Void)?
    var onDelete: (() -> Void)?
    var onReturn: (() -> Void)?
    var onLanguage: (() -> Void)?
    /// Escribir un espacio o lo que diga la tecla de retorno.
    var onType: ((String) -> Void)?

    /// Lo engancha el controlador a `handleInputModeList`: nunca se queda sin salida.
    let globeButton = GloboKeyButton(frame: .zero)

    /// El globo se ve siempre: es la salida incluso cuando el dictado falla.
    var showsGlobe = false {
        didSet { if showsGlobe != oldValue { buildKeyRow() } }
    }

    private let wordsLabel = UILabel()
    private let timeLabel = UILabel()
    private let well = UIView()
    private let scope = DotScopeView(frame: .zero)
    private let topRow = UIStackView()
    private let bar = UIStackView()
    private let cancelButton = GloboKeyButton(frame: .zero)
    private let doneButton = GloboKeyButton(frame: .zero)
    private let languageButton = GloboKeyButton(frame: .zero)
    private let deleteButton = GloboKeyButton(frame: .zero)
    private let spaceButton = GloboKeyButton(frame: .zero)
    private let returnButton = GloboKeyButton(frame: .zero)
    private let keyRow = KeysRowView(frame: .zero)
    private var doneWidth: NSLayoutConstraint!
    private var deleteDelay: Timer?
    private var deleteRepeat: Timer?
    private var palette = GloboPalette(isDark: false)
    private var lastState: GloboState = .idle
    private var lastStatus = ""
    private var lastLive = LiveLine.empty
    private var lastLanguage = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) no se usa")
    }

    deinit {
        deleteDelay?.invalidate()
        deleteRepeat?.invalidate()
    }

    // MARK: - Estado

    func apply(state: GloboState, status: String, live: LiveLine, language: String) {
        lastState = state
        lastStatus = status
        lastLive = live
        lastLanguage = language
        refresh()
    }

    func setLevel(_ level: Float) {
        scope.level = level
    }

    func setTime(milliseconds: UInt64) {
        let seconds = Int(milliseconds / 1000)
        timeLabel.text = String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// El campo manda en el aspecto (claro u oscuro) y en el nombre de la tecla de retorno.
    func applyDocumentContext(appearance: UIKeyboardAppearance, returnKey: UIReturnKeyType) {
        switch appearance {
        case .dark: overrideUserInterfaceStyle = .dark
        case .light: overrideUserInterfaceStyle = .light
        default: overrideUserInterfaceStyle = .unspecified
        }
        let title = Self.returnTitle(for: returnKey)
        returnButton.title = title
        returnButton.symbol = title == nil ? "return" : nil
        returnButton.titleFont = .systemFont(ofSize: 15, weight: .semibold)
        returnButton.accessibilityLabel = title ?? "Salto de línea"
    }

    /// El nombre de la tecla de retorno según el campo, o nil si va el símbolo ↵.
    static func returnTitle(for key: UIReturnKeyType) -> String? {
        switch key {
        case .go: return "Ir"
        case .google, .yahoo, .search: return "Buscar"
        case .join: return "Unir"
        case .next: return "Siguiente"
        case .route: return "Ruta"
        case .send: return "Enviar"
        case .done: return "Listo"
        case .emergencyCall: return "Llamar"
        case .continue: return "Continuar"
        default: return nil
        }
    }

    private func refresh() {
        if lastLive.isEmpty {
            wordsLabel.attributedText = nil
            wordsLabel.text = lastStatus
            wordsLabel.textColor = palette.stripText
        } else {
            wordsLabel.text = nil
            wordsLabel.attributedText = Self.attributed(lastLive, palette: palette)
        }
        languageButton.title = lastLanguage
        languageButton.accessibilityValue = lastLanguage == "EN" ? "Inglés" : "Español"

        // En reposo o tras un fallo, el ✓ se convierte en «Dictar»: se puede reintentar. La 🌐 y
        // ✕ siguen ahí, así que sin Acceso completo o sin micrófono no hay callejón sin salida.
        let resting = lastState == .idle || lastState == .error
        if resting {
            doneButton.symbol = nil
            doneButton.title = "Dictar"
            doneButton.titleFont = .systemFont(ofSize: 16, weight: .semibold)
            doneButton.accessibilityLabel = "Dictar"
            doneWidth.constant = 88
        } else {
            doneButton.title = nil
            doneButton.symbol = "checkmark"
            doneButton.symbolPointSize = 21
            doneButton.accessibilityLabel = "Terminar y escribir"
            doneWidth.constant = 44
        }
        let finishing = lastState == .finishing
        deleteButton.isEnabled = !finishing
        if finishing {
            stopDeleteRepeat()
        }
        returnButton.isEnabled = !finishing
    }

    /// Lo ya entendido en un gris y el tramo provisional en otro, como las palabras de hex.
    private static func attributed(_ live: LiveLine, palette: GloboPalette) -> NSAttributedString {
        let font = UIFont.systemFont(ofSize: 15.5)
        let parts = [(live.finals, palette.stripText), (live.volatile, palette.stripText.withAlphaComponent(0.55))]
        let line = NSMutableAttributedString()
        for (text, color) in parts where !text.isEmpty {
            line.append(NSAttributedString(
                string: text,
                attributes: [.font: font, .foregroundColor: color]
            ))
        }
        return line
    }

    // MARK: - Construcción

    private func build() {
        // El fondo es el del `UIInputView` del sistema; aquí no se pinta nada.
        backgroundColor = .clear

        wordsLabel.font = .systemFont(ofSize: 15.5)
        wordsLabel.lineBreakMode = .byTruncatingHead
        wordsLabel.numberOfLines = 1
        wordsLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        wordsLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        timeLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        timeLabel.text = "0:00"
        timeLabel.textAlignment = .right
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        well.layer.cornerRadius = 22
        well.layer.cornerCurve = .continuous
        well.clipsToBounds = true
        well.setContentHuggingPriority(.defaultLow, for: .horizontal)
        well.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        scope.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(scope)

        style(cancelButton, symbol: "xmark", kind: .function, label: "Cancelar")
        cancelButton.accessibilityHint = "Descarta lo grabado y vuelve al teclado anterior."
        cancelButton.isRound = true
        style(doneButton, symbol: "checkmark", kind: .primary, label: "Terminar y escribir")
        doneButton.isRound = true
        style(languageButton, kind: .function, label: "Cambiar de idioma")
        languageButton.title = "ES"
        languageButton.titleFont = .systemFont(ofSize: 15, weight: .semibold)
        style(deleteButton, symbol: "delete.left", kind: .function, label: "Borrar")
        style(spaceButton, kind: .letter, label: "Espacio")
        spaceButton.title = "espacio"
        spaceButton.titleFont = .systemFont(ofSize: 15)
        style(returnButton, symbol: "return", kind: .function, label: "Salto de línea")
        style(globeButton, symbol: "globe", kind: .function, label: "Teclado siguiente")
        globeButton.accessibilityHint = "Pasa al teclado siguiente."

        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 8
        topRow.addArrangedSubview(wordsLabel)
        topRow.addArrangedSubview(timeLabel)

        bar.axis = .horizontal
        bar.alignment = .fill
        bar.spacing = 6
        bar.addArrangedSubview(cancelButton)
        bar.addArrangedSubview(well)
        bar.addArrangedSubview(doneButton)

        for view in [topRow, bar, keyRow] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }

        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        languageButton.addTarget(self, action: #selector(languageTapped), for: .touchUpInside)
        spaceButton.addTarget(self, action: #selector(spaceTapped), for: .touchUpInside)
        returnButton.addTarget(self, action: #selector(returnTapped), for: .touchUpInside)
        // Borrar: primer borrado al tocar y, si se mantiene, repetición.
        deleteButton.addTarget(self, action: #selector(deleteTouchedDown), for: .touchDown)
        for event in [UIControl.Event.touchUpInside, .touchUpOutside, .touchCancel, .touchDragOutside] {
            deleteButton.addTarget(self, action: #selector(deleteTouchedUp), for: event)
        }

        buildKeyRow()
        doneWidth = doneButton.widthAnchor.constraint(equalToConstant: 88)

        NSLayoutConstraint.activate([
            topRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            topRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            topRow.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            topRow.heightAnchor.constraint(equalToConstant: 16),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6.5),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6.5),
            bar.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 8),
            bar.heightAnchor.constraint(equalToConstant: 44),
            cancelButton.widthAnchor.constraint(equalToConstant: 44),
            cancelButton.heightAnchor.constraint(equalToConstant: 44),
            doneButton.heightAnchor.constraint(equalToConstant: 44),
            doneWidth,
            scope.leadingAnchor.constraint(equalTo: well.leadingAnchor, constant: 10),
            scope.trailingAnchor.constraint(equalTo: well.trailingAnchor, constant: -10),
            scope.topAnchor.constraint(equalTo: well.topAnchor),
            scope.bottomAnchor.constraint(equalTo: well.bottomAnchor),
            keyRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6.5),
            keyRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6.5),
            keyRow.topAnchor.constraint(greaterThanOrEqualTo: bar.bottomAnchor, constant: 6),
            keyRow.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6.5),
            keyRow.heightAnchor.constraint(equalToConstant: KeysRowView.keyHeight)
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: KeyboardView, _) in
            view.applyPalette()
            view.refresh()
        }
        applyPalette()
    }

    private func style(_ key: GloboKeyButton, symbol: String? = nil, kind: GloboKeyButton.Kind, label: String) {
        key.kind = kind
        key.symbol = symbol
        key.accessibilityLabel = label
    }

    private func buildKeyRow() {
        var items: [KeysRowView.Item] = [
            .init(view: languageButton, weight: 1.4),
            .init(view: deleteButton, weight: 1.5),
            .init(view: spaceButton, weight: 4.2),
            .init(view: returnButton, weight: 1.9)
        ]
        if showsGlobe {
            items.append(.init(view: globeButton, weight: 1.4))
        }
        keyRow.items = items
    }

    private func applyPalette() {
        palette = GloboPalette(isDark: traitCollection.userInterfaceStyle == .dark)
        well.backgroundColor = palette.wellFill
        scope.isDark = palette.isDark
        wordsLabel.textColor = palette.stripText
        timeLabel.textColor = palette.textMuted
        for key in [cancelButton, doneButton, languageButton, deleteButton, spaceButton, returnButton, globeButton] {
            key.palette = palette
        }
    }

    // MARK: - Acciones

    @objc private func cancelTapped() {
        onCancel?()
    }

    @objc private func doneTapped() {
        onDone?()
    }

    @objc private func returnTapped() {
        onReturn?()
    }

    @objc private func spaceTapped() {
        onType?(" ")
    }

    @objc private func languageTapped() {
        onLanguage?()
    }

    @objc private func deleteTouchedDown() {
        onDelete?()
        deleteDelay?.invalidate()
        deleteDelay = schedule(0.45, repeats: false) { [weak self] in
            guard let self else { return }
            self.deleteDelay = nil
            self.deleteRepeat?.invalidate()
            self.deleteRepeat = self.schedule(0.08, repeats: true) { [weak self] in
                self?.onDelete?()
            }
        }
    }

    func stopDeleteRepeat() {
        deleteDelay?.invalidate()
        deleteDelay = nil
        deleteRepeat?.invalidate()
        deleteRepeat = nil
    }

    @objc private func deleteTouchedUp() {
        stopDeleteRepeat()
    }

    private func schedule(_ interval: TimeInterval, repeats: Bool, _ block: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: repeats) { _ in block() }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}
