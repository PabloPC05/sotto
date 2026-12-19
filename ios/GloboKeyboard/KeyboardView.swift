import UIKit

/// La interfaz del teclado: línea de estado, medidor, tiempo y teclas. Solo UIKit.
final class KeyboardView: UIView {
    /// Lo que pide medir el teclado: en horizontal el iPhone deja poco alto, así que encoge.
    static func height(compact: Bool) -> CGFloat { compact ? 156 : 200 }

    var onCancel: (() -> Void)?
    var onDone: (() -> Void)?
    var onDelete: (() -> Void)?
    var onReturn: (() -> Void)?
    var onLanguage: (() -> Void)?
    var onUndo: (() -> Void)?
    var onOpenApp: (() -> Void)?

    /// Deshacer el último dictado: solo mientras su texto siga donde se insertó.
    var showsUndo = false {
        didSet { undoButton.isHidden = !showsUndo }
    }

    /// «Abrir Sotto»: solo cuando el fallo se arregla en la app y hay Acceso completo.
    var showsOpenApp = false {
        didSet { openAppButton.isHidden = !showsOpenApp }
    }

    /// La tecla de retorno copia la del campo donde se escribe (`returnKeyType`).
    var returnKeyType: UIReturnKeyType = .default {
        didSet {
            guard returnKeyType != oldValue else { return }
            applyReturnKey()
        }
    }

    /// El botón del globo lo engancha el controlador a `handleInputModeList`.
    let globeButton = UIButton(type: .system)

    var showsGlobe = false {
        didSet { globeButton.isHidden = !showsGlobe }
    }

    private let statusLabel = UILabel()
    private let undoButton = UIButton(type: .system)
    private let openAppButton = UIButton(type: .system)
    private let timeLabel = UILabel()
    private let meter = LevelMeterView(frame: .zero)
    private let cancelButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)
    private let deleteButton = UIButton(type: .system)
    private let returnButton = UIButton(type: .system)
    private let languageButton = UIButton(type: .system)
    private var deleteDelay: Timer?
    private var deleteRepeat: Timer?
    private var compact = false
    private var column: UIStackView?
    private var columnInsets: [NSLayoutConstraint] = []
    private var keysHeight: NSLayoutConstraint?
    private var middleMinHeight: NSLayoutConstraint?
    private var meterHeight: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) no se usa")
    }

    deinit {
        deleteDelay?.invalidate()
        deleteRepeat?.invalidate()
    }

    // MARK: - Estado

    func apply(state: GloboState, status: String, live: LiveLine, language: String) {
        if live.isEmpty {
            statusLabel.attributedText = nil
            statusLabel.text = status
            statusLabel.textColor = .secondaryLabel
        } else {
            statusLabel.text = nil
            statusLabel.attributedText = Self.attributed(live)
        }
        languageButton.setTitle(language, for: .normal)

        let resting = state == .idle || state == .error
        if resting {
            doneButton.setImage(nil, for: .normal)
            doneButton.setTitle("Dictar", for: .normal)
        } else {
            doneButton.setTitle(nil, for: .normal)
            doneButton.setImage(UIImage(systemName: "checkmark"), for: .normal)
        }
        let finishing = state == .finishing
        deleteButton.isEnabled = !finishing
        returnButton.isEnabled = !finishing
    }

    func setLevel(_ level: Float) {
        meter.level = level
    }

    func setTime(milliseconds: UInt64) {
        let seconds = Int(milliseconds / 1000)
        timeLabel.text = String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// En horizontal el teclado mide 156 pt: el mismo contenido, con menos aire alrededor.
    func setCompact(_ compact: Bool) {
        guard compact != self.compact else { return }
        self.compact = compact
        column?.spacing = compact ? 6 : 10
        keysHeight?.constant = compact ? 44 : 52
        middleMinHeight?.constant = compact ? 40 : 56
        meterHeight?.constant = compact ? 40 : 52
        for inset in columnInsets {
            inset.constant = compact ? 8 : 10
        }
    }

    /// Lo ya entendido en gris y el tramo provisional más claro, en la misma etiqueta.
    private static func attributed(_ live: LiveLine) -> NSAttributedString {
        let font = UIFont.preferredFont(forTextStyle: .subheadline)
        let parts = [(live.finals, UIColor.secondaryLabel), (live.volatile, UIColor.tertiaryLabel)]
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
        backgroundColor = .systemBackground

        statusLabel.font = .preferredFont(forTextStyle: .subheadline)
        statusLabel.textColor = .secondaryLabel
        statusLabel.lineBreakMode = .byTruncatingHead
        statusLabel.numberOfLines = 1
        statusLabel.textAlignment = .natural
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.accessibilityLabel = "Estado"
        statusLabel.setContentHuggingPriority(.required, for: .vertical)
        // Con el texto grande, el que cede es la línea de estado: las acciones de al lado
        // tienen que caber enteras.
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        timeLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        timeLabel.textColor = .secondaryLabel
        timeLabel.text = "0:00"
        timeLabel.textAlignment = .right
        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)

        meter.translatesAutoresizingMaskIntoConstraints = false
        meter.setContentHuggingPriority(.defaultLow, for: .horizontal)
        meter.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        style(cancelButton, image: "xmark", label: "Cancelar")
        style(languageButton, label: "Cambiar de idioma")
        languageButton.setTitle("ES", for: .normal)
        style(deleteButton, image: "delete.left", label: "Borrar")
        style(returnButton, label: "Salto de línea")
        style(globeButton, image: "globe", label: "Teclado")

        // El ✓ grande, azul; en reposo se convierte en «Dictar».
        doneButton.translatesAutoresizingMaskIntoConstraints = false
        doneButton.backgroundColor = .systemBlue
        doneButton.tintColor = .white
        doneButton.setTitleColor(.white, for: .normal)
        doneButton.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        doneButton.layer.cornerRadius = 12
        doneButton.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 22, weight: .bold), forImageIn: .normal)
        doneButton.accessibilityLabel = "Terminar y escribir"
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        doneButton.setContentHuggingPriority(.defaultLow, for: .horizontal)

        // Borrar: primer borrado al tocar y, si se mantiene, repetición.
        deleteButton.addTarget(self, action: #selector(deleteTouchedDown), for: .touchDown)
        for event in [UIControl.Event.touchUpInside, .touchUpOutside, .touchCancel, .touchDragOutside] {
            deleteButton.addTarget(self, action: #selector(deleteTouchedUp), for: event)
        }

        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        returnButton.addTarget(self, action: #selector(returnTapped), for: .touchUpInside)
        languageButton.addTarget(self, action: #selector(languageTapped), for: .touchUpInside)

        let middle = UIStackView(arrangedSubviews: [meter, timeLabel])
        middle.axis = .horizontal
        middle.alignment = .center
        middle.spacing = 12

        // La línea de estado lleva a su derecha las acciones que caben ahí: deshacer el
        // último dictado y abrir Sotto cuando el fallo se arregla en la app.
        styleAction(
            undoButton,
            title: "Deshacer",
            label: "Deshacer el dictado",
            action: #selector(undoTapped)
        )
        styleAction(
            openAppButton,
            title: "Abrir Sotto",
            label: "Abrir la app Sotto",
            action: #selector(openAppTapped)
        )

        let status = UIStackView(arrangedSubviews: [statusLabel, undoButton, openAppButton])
        status.axis = .horizontal
        status.alignment = .center
        status.spacing = 6

        let keys = UIStackView(arrangedSubviews: [
            cancelButton, languageButton, doneButton, deleteButton, returnButton, globeButton
        ])
        keys.axis = .horizontal
        keys.alignment = .fill
        keys.spacing = 8
        keys.setContentHuggingPriority(.required, for: .vertical)

        let column = UIStackView(arrangedSubviews: [status, middle, keys])
        column.axis = .vertical
        column.alignment = .fill
        column.spacing = 10
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)

        globeButton.isHidden = !showsGlobe
        applyReturnKey()

        // Los cuatro márgenes son positivos: los de salida se anclan al revés para que
        // `setCompact` pueda compartir un único valor sin invertir el signo de dos.
        let insets = [
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            trailingAnchor.constraint(equalTo: column.trailingAnchor, constant: 10),
            column.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            bottomAnchor.constraint(equalTo: column.bottomAnchor, constant: 10)
        ]
        let middleMinHeight = middle.heightAnchor.constraint(greaterThanOrEqualToConstant: 56)
        let keysHeight = keys.heightAnchor.constraint(equalToConstant: 52)
        let meterHeight = meter.heightAnchor.constraint(equalToConstant: 52)
        self.column = column
        self.columnInsets = insets
        self.middleMinHeight = middleMinHeight
        self.keysHeight = keysHeight
        self.meterHeight = meterHeight

        var constraints: [NSLayoutConstraint] = insets + [
            // La fila de estado crece con el texto; el sitio lo cede el medidor.
            status.heightAnchor.constraint(greaterThanOrEqualToConstant: 24),
            middleMinHeight,
            keysHeight,
            cancelButton.widthAnchor.constraint(equalToConstant: 44),
            languageButton.widthAnchor.constraint(equalToConstant: 44),
            deleteButton.widthAnchor.constraint(equalToConstant: 44),
            returnButton.widthAnchor.constraint(equalToConstant: 44),
            globeButton.widthAnchor.constraint(equalToConstant: 44),
            doneButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 88),
            undoButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 22),
            openAppButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 22)
        ]
        constraints.append(meterHeight)
        NSLayoutConstraint.activate(constraints)
    }

    /// La pastilla de una acción de la línea de estado (Deshacer, Abrir Sotto): pequeña, a
    /// la derecha del texto y escondida hasta que la máquina diga que viene al caso.
    private func styleAction(_ button: UIButton, title: String, label: String, action: Selector) {
        // El aire va dentro del botón y el ancho lo pone el texto: con la fuente escalable y
        // un ancho fijo, «Abrir Sotto» a tamaño grande se salía de los 84 pt.
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.baseForegroundColor = .label
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = .preferredFont(forTextStyle: .caption1)
            return outgoing
        }
        button.configuration = configuration
        button.translatesAutoresizingMaskIntoConstraints = false
        button.backgroundColor = .tertiarySystemFill
        button.layer.cornerRadius = 8
        button.accessibilityLabel = label
        button.isHidden = true
        // Horizontales al máximo: antes de recortar «Deshacer» o «Abrir Sotto» truncará la
        // línea de estado, que para eso tiene la resistencia a la compresión baja.
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    private func style(_ button: UIButton, image: String? = nil, label: String) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.backgroundColor = .tertiarySystemFill
        button.tintColor = .label
        button.layer.cornerRadius = 10
        if let image {
            button.setImage(UIImage(systemName: image), for: .normal)
            button.imageView?.contentMode = .scaleAspectFit
        }
        button.accessibilityLabel = label
    }

    /// La tecla de retorno enseña lo que hará el campo; el toque siempre escribe un salto de
    /// línea, que es lo que el campo entiende como su tecla de retorno.
    private func applyReturnKey() {
        let key = Self.returnKey(for: returnKeyType)
        returnButton.setImage(UIImage(systemName: key.symbol) ?? UIImage(systemName: "return"), for: .normal)
        returnButton.accessibilityLabel = key.label
    }

    private static func returnKey(for type: UIReturnKeyType) -> (symbol: String, label: String) {
        switch type {
        case .go: return ("arrow.right", "Ir")
        case .google: return ("magnifyingglass", "Buscar en Google")
        case .join: return ("arrow.merge", "Unir")
        case .next: return ("arrow.turn.down.right", "Siguiente")
        case .route: return ("map", "Ruta")
        case .search: return ("magnifyingglass", "Buscar")
        case .send: return ("paperplane", "Enviar")
        case .yahoo: return ("magnifyingglass", "Buscar en Yahoo")
        case .done: return ("checkmark", "Listo")
        case .emergencyCall: return ("phone.fill", "Llamada de emergencia")
        case .continue: return ("arrow.right.circle", "Continuar")
        default: return ("return", "Salto de línea")
        }
    }

    private func schedule(_ interval: TimeInterval, repeats: Bool, _ block: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: repeats) { _ in block() }
        RunLoop.main.add(timer, forMode: .common)
        return timer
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

    @objc private func languageTapped() {
        onLanguage?()
    }

    @objc private func undoTapped() {
        onUndo?()
    }

    @objc private func openAppTapped() {
        onOpenApp?()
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

    @objc private func deleteTouchedUp() {
        deleteDelay?.invalidate()
        deleteDelay = nil
        deleteRepeat?.invalidate()
        deleteRepeat = nil
    }
}

/// Barras que suben y bajan con el nivel de voz (0..1), sin animación propia: la mueve
/// el CADisplayLink del teclado.
final class LevelMeterView: UIView {
    private static let factors: [CGFloat] = [0.45, 0.7, 1, 0.8, 0.55, 0.8, 1, 0.7, 0.45]

    var level: Float = 0 {
        didSet {
            guard abs(level - oldValue) > 0.01 else { return }
            setNeedsDisplay()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) no se usa")
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        let count = Self.factors.count
        let gap: CGFloat = 3
        let width = (rect.width - gap * CGFloat(count - 1)) / CGFloat(count)
        guard width > 0 else { return }
        tintColor.setFill()
        let clamped = CGFloat(max(0, min(1, level)))
        for index in 0..<count {
            let height = max(3, rect.height * clamped * Self.factors[index])
            let bar = CGRect(
                x: CGFloat(index) * (width + gap),
                y: rect.midY - height / 2,
                width: width,
                height: height
            )
            UIBezierPath(roundedRect: bar, cornerRadius: width / 2).fill()
        }
    }
}
