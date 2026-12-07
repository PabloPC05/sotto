import UIKit

/// La interfaz del teclado: la barra de dictado de hex —lo que se va entendiendo, las bolitas y
/// el botón de pausar o de seguir dictando— sobre una fila de teclas del sistema. Globo no
/// escribe letras: la 🌐 es el botón de «dicta y pega».
///
/// La barra y los keycaps siguen hex (MIT): ios/HEXShared/FullKeyboard/HexKeyViews.swift
/// (`HexKeyRecordingPanel` y `PanelKeyButton`).
final class KeyboardView: UIView {
    /// Alto de la barra: lo que ocupa una barra de dictado, sin teclas de letras.
    static let height: CGFloat = 127

    /// El botón principal: ⏸ mientras graba y el micro cuando toca seguir dictando.
    var onPause: (() -> Void)?
    var onResume: (() -> Void)?
    var onDelete: (() -> Void)?
    var onReturn: (() -> Void)?
    var onLanguage: (() -> Void)?
    /// Escribir un espacio o lo que diga la tecla de retorno.
    var onType: ((String) -> Void)?
    /// Mover el cursor al mantener pulsada la barra espaciadora y arrastrar.
    var onMoveCursor: ((Int) -> Void)?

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
    private let mainButton = GloboKeyButton(frame: .zero)
    private let languageButton = GloboKeyButton(frame: .zero)
    private let deleteButton = GloboKeyButton(frame: .zero)
    private let spaceButton = GloboKeyButton(frame: .zero)
    private let returnButton = GloboKeyButton(frame: .zero)
    private let keyRow = KeysRowView(frame: .zero)
    private var mainWidth: NSLayoutConstraint!
    private var deleteDelay: Timer?
    private var deleteRepeat: Timer?
    private var trackpadActive = false
    private var trackpadLastX: CGFloat = 0
    private var trackpadResidual: CGFloat = 0
    private let trackpadFeedback = UIImpactFeedbackGenerator(style: .light)
    private let trackpadStepFeedback = UISelectionFeedbackGenerator()
    /// Puntos de arrastre horizontal necesarios para mover el cursor un carácter.
    private let trackpadStep: CGFloat = 10
    private var palette = GloboPalette(isDark: false)
    private var lastState: GloboState = .idle
    private var lastStatus = ""
    private var lastLive = ""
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

    func apply(state: GloboState, status: String, live: String, language: String) {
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
            wordsLabel.text = lastStatus
            wordsLabel.textColor = palette.stripText
        } else {
            // Lo que aún no es final se enseña aquí, en gris claro: no se ha escrito.
            wordsLabel.text = lastLive
            wordsLabel.textColor = palette.stripText.withAlphaComponent(0.55)
        }
        languageButton.title = lastLanguage
        languageButton.accessibilityValue = lastLanguage == "EN" ? "Inglés" : "Español"

        // El botón principal: ⏸ mientras graba, el micro en pausa y «Dictar» en reposo o tras
        // un fallo. La 🌐 sigue ahí, así que sin Acceso completo o sin micrófono no hay callejón
        // sin salida y nunca se cambia de teclado sin querer.
        switch lastState {
        case .starting, .recording, .finishing:
            mainButton.title = nil
            mainButton.symbol = "pause.fill"
            mainButton.symbolPointSize = 20
            mainButton.accessibilityLabel = "Pausar dictado"
            mainButton.accessibilityHint = "Cierra el micrófono en este teclado; lo dicho se queda escrito."
            mainWidth.constant = 44
            mainButton.isEnabled = lastState != .finishing
        case .paused:
            mainButton.title = nil
            mainButton.symbol = "mic.fill"
            mainButton.symbolPointSize = 19
            mainButton.accessibilityLabel = "Seguir dictando"
            mainButton.accessibilityHint = "Vuelve a abrir el micrófono en este mismo teclado."
            mainWidth.constant = 44
            mainButton.isEnabled = true
        case .idle, .error:
            mainButton.title = "Dictar"
            mainButton.titleFont = .systemFont(ofSize: 16, weight: .semibold)
            mainButton.symbol = nil
            mainButton.accessibilityLabel = "Dictar"
            mainButton.accessibilityHint = "Abre el micrófono y escribe lo que digas."
            mainWidth.constant = 88
            mainButton.isEnabled = true
        }

        let finishing = lastState == .finishing
        deleteButton.isEnabled = !finishing
        if finishing {
            stopDeleteRepeat()
        }
        returnButton.isEnabled = !finishing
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

        style(mainButton, symbol: "pause.fill", kind: .primary, label: "Pausar dictado")
        mainButton.isRound = true
        style(languageButton, kind: .function, label: "Cambiar de idioma")
        languageButton.title = "ES"
        languageButton.titleFont = .systemFont(ofSize: 15, weight: .semibold)
        style(deleteButton, symbol: "delete.left", kind: .function, label: "Borrar")
        style(spaceButton, kind: .letter, label: "Espacio")
        spaceButton.title = "espacio"
        spaceButton.titleFont = .systemFont(ofSize: 15)
        spaceButton.accessibilityHint = "Mantén pulsado y arrastra para mover el cursor."
        let trackpad = UILongPressGestureRecognizer(target: self, action: #selector(handleSpaceTrackpad(_:)))
        trackpad.minimumPressDuration = 0.35
        trackpad.allowableMovement = 12
        spaceButton.addGestureRecognizer(trackpad)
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
        bar.addArrangedSubview(well)
        bar.addArrangedSubview(mainButton)

        for view in [topRow, bar, keyRow] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }

        mainButton.addTarget(self, action: #selector(mainTapped), for: .touchUpInside)
        languageButton.addTarget(self, action: #selector(languageTapped), for: .touchUpInside)
        spaceButton.addTarget(self, action: #selector(spaceTapped), for: .touchUpInside)
        returnButton.addTarget(self, action: #selector(returnTapped), for: .touchUpInside)
        // Borrar: primer borrado al tocar y, si se mantiene, repetición.
        deleteButton.addTarget(self, action: #selector(deleteTouchedDown), for: .touchDown)
        for event in [UIControl.Event.touchUpInside, .touchUpOutside, .touchCancel, .touchDragOutside] {
            deleteButton.addTarget(self, action: #selector(deleteTouchedUp), for: event)
        }

        buildKeyRow()
        mainWidth = mainButton.widthAnchor.constraint(equalToConstant: 88)

        NSLayoutConstraint.activate([
            topRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            topRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            topRow.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            topRow.heightAnchor.constraint(equalToConstant: 16),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6.5),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6.5),
            bar.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 8),
            bar.heightAnchor.constraint(equalToConstant: 44),
            mainButton.heightAnchor.constraint(equalToConstant: 44),
            mainWidth,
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
        for key in [mainButton, languageButton, deleteButton, spaceButton, returnButton, globeButton] {
            key.palette = palette
        }
    }

    // MARK: - Acciones

    /// ⏸ mientras graba; el micro (o «Dictar») cuando toca seguir.
    @objc private func mainTapped() {
        switch lastState {
        case .starting, .recording:
            onPause?()
        default:
            onResume?()
        }
    }

    @objc private func returnTapped() {
        onReturn?()
    }

    @objc private func spaceTapped() {
        guard !trackpadActive else { return }
        onType?(" ")
    }

    /// Mantener pulsada la barra espaciadora activa el modo cursor, como en el teclado de Apple.
    @objc private func handleSpaceTrackpad(_ gesture: UILongPressGestureRecognizer) {
        let x = gesture.location(in: self).x
        switch gesture.state {
        case .began:
            trackpadActive = true
            trackpadLastX = x
            trackpadResidual = 0
            setTrackpadVisual(active: true)
            trackpadFeedback.prepare()
            trackpadFeedback.impactOccurred()
            trackpadStepFeedback.prepare()
        case .changed:
            guard trackpadActive else { return }
            trackpadResidual += x - trackpadLastX
            trackpadLastX = x
            let steps = Int((trackpadResidual / trackpadStep).rounded(.towardZero))
            if steps != 0 {
                trackpadResidual -= CGFloat(steps) * trackpadStep
                onMoveCursor?(steps)
                trackpadStepFeedback.selectionChanged()
            }
        case .ended, .cancelled, .failed:
            endTrackpad()
        default:
            break
        }
    }

    private func setTrackpadVisual(active: Bool) {
        let dimmed: CGFloat = active ? 0.35 : 1
        bar.alpha = dimmed
        for key in [languageButton, deleteButton, returnButton, globeButton] {
            key.alpha = key.isEnabled ? dimmed : 0.4
        }
        spaceButton.title = active ? "←  cursor  →" : "espacio"
    }

    func endTrackpad() {
        guard trackpadActive else { return }
        trackpadActive = false
        trackpadResidual = 0
        setTrackpadVisual(active: false)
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
