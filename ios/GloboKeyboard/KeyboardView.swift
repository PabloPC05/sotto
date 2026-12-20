import UIKit

/// La interfaz del teclado: línea de estado, medidor, tiempo y teclas. Solo UIKit.
final class KeyboardView: UIView {
    /// Lo que pide medir el teclado: en horizontal el iPhone deja poco alto, así que encoge.
    static func height(compact: Bool) -> CGFloat { compact ? 112 : 136 }

    /// Las medidas del diseño; las que cambian al girar van por parejas (normal y compacto).
    /// Todo suma dentro del alto del teclado: margen, estado, medidor, teclas y los dos
    /// espacios entre filas.
    private enum Metrics {
        static let hInset: CGFloat = 10
        static let hInsetCompact: CGFloat = 8
        static let vInset: CGFloat = 6
        static let vInsetCompact: CGFloat = 4
        static let spacing: CGFloat = 6
        static let spacingCompact: CGFloat = 4
        static let keys: CGFloat = 42
        static let keysCompact: CGFloat = 36
        static let keyWidth: CGFloat = 42
        static let doneWidth: CGFloat = 84
        static let statusMin: CGFloat = 20
        static let meter: CGFloat = 30
        static let meterCompact: CGFloat = 24
        static let meterWidth: CGFloat = 104
        static let meterMinWidth: CGFloat = 64
        static let timeWidth: CGFloat = 44
        static let pillMin: CGFloat = 20
    }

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
    private var topInset: NSLayoutConstraint?
    private var bottomInset: NSLayoutConstraint?
    private var keysHeight: NSLayoutConstraint?
    private var meterRowMin: NSLayoutConstraint?
    /// La tecla principal en «Dictar» (true) o en ✓ (false): lo último que se pintó.
    private var doneResting: Bool?
    /// El símbolo que lleva ahora la tecla de retorno, para no rehacerla en cada pasada.
    private var returnSymbol: String?
    private var meterListening = false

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
        if languageButton.configuration?.title != language {
            languageButton.configuration?.title = language
        }

        let resting = state == .idle || state == .error
        applyDoneKey(resting: resting)
        // El medidor solo se tiñe cuando de verdad hay voz; en reposo son puntos suaves.
        let listening = state == .recording
        if meterListening != listening {
            meterListening = listening
            meter.tintColor = listening ? .systemBlue : .label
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

    /// En horizontal el teclado mide 112 pt: el mismo contenido, con menos aire alrededor.
    func setCompact(_ compact: Bool) {
        guard compact != self.compact else { return }
        self.compact = compact
        column?.spacing = compact ? Metrics.spacingCompact : Metrics.spacing
        keysHeight?.constant = compact ? Metrics.keysCompact : Metrics.keys
        meterRowMin?.constant = compact ? Metrics.meterCompact : Metrics.meter
        let horizontal = compact ? Metrics.hInsetCompact : Metrics.hInset
        for inset in columnInsets {
            inset.constant = horizontal
        }
        let vertical = compact ? Metrics.vInsetCompact : Metrics.vInset
        topInset?.constant = vertical
        bottomInset?.constant = vertical
    }

    /// Lo ya entendido con el color del texto y el tramo provisional en gris: el salto de
    /// color dice qué parte todavía puede cambiar.
    private static func attributed(_ live: LiveLine) -> NSAttributedString {
        let font = UIFont.preferredFont(forTextStyle: .footnote)
        let parts = [(live.finals, UIColor.label), (live.volatile, UIColor.secondaryLabel)]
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
        // El teclado de iOS 26 ya trae su contenedor translúcido: un fondo propio taparía
        // el vidrio del sistema, y vidrio sobre vidrio solo ensucia lo que hay que leer.
        backgroundColor = .clear
        isOpaque = false

        statusLabel.font = .preferredFont(forTextStyle: .footnote)
        statusLabel.textColor = .secondaryLabel
        // Se recorta por la cabeza: con poco sitio, lo que interesa son las últimas palabras.
        statusLabel.lineBreakMode = .byTruncatingHead
        statusLabel.numberOfLines = 1
        statusLabel.textAlignment = .natural
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.accessibilityLabel = "Estado"
        statusLabel.setContentHuggingPriority(.required, for: .vertical)
        // Con el texto grande, el que cede es la línea de estado: las acciones de al lado
        // tienen que caber enteras.
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        timeLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        timeLabel.textColor = .secondaryLabel
        timeLabel.text = "0:00"
        timeLabel.textAlignment = .right
        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        // El ancho mínimo es una restricción obligatoria, así que la resistencia a crecer
        // tiene que quedar por debajo o las dos se pelearían.
        timeLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        meter.translatesAutoresizingMaskIntoConstraints = false
        meter.tintColor = .label
        meter.setContentHuggingPriority(.defaultLow, for: .horizontal)
        meter.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        styleGlassKey(cancelButton, symbol: "xmark", label: "Cancelar")
        styleGlassKey(languageButton, title: "ES", label: "Cambiar de idioma")
        styleGlassKey(deleteButton, symbol: "delete.left", label: "Borrar")
        styleGlassKey(returnButton, label: "Salto de línea")
        styleGlassKey(globeButton, symbol: "globe", label: "Teclado")
        stylePrimaryKey()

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
        middle.spacing = 14
        middle.translatesAutoresizingMaskIntoConstraints = false

        // El medidor y el tiempo van centrados como una sola pieza: el aire sobra a los
        // lados, no entre ellos.
        let meterRow = UIView()
        meterRow.translatesAutoresizingMaskIntoConstraints = false
        meterRow.addSubview(middle)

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
        // La fila de texto mide lo que mide: el aire sobrante se queda entre ella y las
        // teclas. Es 999 y no obligatoria para no chocar con su altura mínima.
        status.setContentHuggingPriority(UILayoutPriority(999), for: .vertical)

        let keys = UIStackView(arrangedSubviews: [
            cancelButton, languageButton, doneButton, deleteButton, returnButton, globeButton
        ])
        keys.axis = .horizontal
        keys.alignment = .fill
        keys.spacing = Metrics.spacing

        let column = UIStackView(arrangedSubviews: [status, meterRow, keys])
        column.axis = .vertical
        column.alignment = .fill
        column.spacing = Metrics.spacing
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)

        globeButton.isHidden = !showsGlobe
        applyReturnKey()

        // Los márgenes llevan en cuenta la zona segura del teclado del sistema. Los dos de
        // salida se anclan al revés para que `setCompact` comparta un único valor positivo.
        let leading = column.leadingAnchor.constraint(
            equalTo: safeAreaLayoutGuide.leadingAnchor,
            constant: Metrics.hInset
        )
        let trailing = safeAreaLayoutGuide.trailingAnchor.constraint(
            equalTo: column.trailingAnchor,
            constant: Metrics.hInset
        )
        let top = column.topAnchor.constraint(
            equalTo: safeAreaLayoutGuide.topAnchor,
            constant: Metrics.vInset
        )
        let bottom = safeAreaLayoutGuide.bottomAnchor.constraint(
            equalTo: column.bottomAnchor,
            constant: Metrics.vInset
        )
        let keysHeight = keys.heightAnchor.constraint(equalToConstant: Metrics.keys)
        // El ecualizador llena su fila, así que el alto que sobra del teclado se lo queda él
        // en vez de quedarse como aire muerto alrededor. Cede a 999: si la zona segura o el
        // texto grande aprietan, encoge en vez de romper el marco.
        let meterHeight = meter.heightAnchor.constraint(equalTo: meterRow.heightAnchor)
        meterHeight.priority = UILayoutPriority(999)
        let meterRowMin = meterRow.heightAnchor.constraint(
            greaterThanOrEqualToConstant: Metrics.meter
        )
        meterRowMin.priority = UILayoutPriority(999)
        let meterWidth = meter.widthAnchor.constraint(equalToConstant: Metrics.meterWidth)
        meterWidth.priority = UILayoutPriority(999)
        let meterMinWidth = meter.widthAnchor.constraint(
            greaterThanOrEqualToConstant: Metrics.meterMinWidth
        )

        self.column = column
        self.columnInsets = [leading, trailing]
        self.topInset = top
        self.bottomInset = bottom
        self.keysHeight = keysHeight
        self.meterRowMin = meterRowMin

        var constraints: [NSLayoutConstraint] = [
            leading, trailing, top, bottom, keysHeight, meterHeight, meterRowMin,
            meterWidth, meterMinWidth,
            status.heightAnchor.constraint(greaterThanOrEqualToConstant: Metrics.statusMin),
            middle.centerXAnchor.constraint(equalTo: meterRow.centerXAnchor),
            middle.centerYAnchor.constraint(equalTo: meterRow.centerYAnchor),
            middle.leadingAnchor.constraint(greaterThanOrEqualTo: meterRow.leadingAnchor),
            middle.trailingAnchor.constraint(lessThanOrEqualTo: meterRow.trailingAnchor),
            middle.topAnchor.constraint(greaterThanOrEqualTo: meterRow.topAnchor),
            middle.bottomAnchor.constraint(lessThanOrEqualTo: meterRow.bottomAnchor),
            // El ancho del tiempo es fijo: si no, el medidor baila a cada segundo.
            timeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: Metrics.timeWidth),
            doneButton.widthAnchor.constraint(greaterThanOrEqualToConstant: Metrics.doneWidth),
            undoButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Metrics.pillMin),
            openAppButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Metrics.pillMin)
        ]
        // Las teclas de lado son del ancho de un dedo; si no cupiera todo, ceden ellas.
        for key in [cancelButton, languageButton, deleteButton, returnButton, globeButton] {
            let width = key.widthAnchor.constraint(equalToConstant: Metrics.keyWidth)
            width.priority = .defaultHigh
            constraints.append(width)
        }
        NSLayoutConstraint.activate(constraints)
    }

    /// Una tecla secundaria con el vidrio de iOS 26: cápsula, símbolo SF mediano y el color
    /// de las etiquetas, que es el que se lee sobre el fondo translúcido en claro y oscuro.
    private func styleGlassKey(_ button: UIButton, symbol: String? = nil, title: String? = nil, label: String) {
        var configuration = UIButton.Configuration.glass()
        configuration.cornerStyle = .capsule
        configuration.baseForegroundColor = .label
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        if let symbol {
            configuration.image = Self.symbol(symbol, pointSize: 17, weight: .medium)
        }
        if let title {
            configuration.title = title
            configuration.titleTextAttributesTransformer = Self.text(.subheadline, weight: .semibold)
        }
        button.configuration = configuration
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = label
    }

    /// La tecla que manda: en reposo invita a dictar; grabando, termina y escribe.
    private func stylePrimaryKey() {
        var configuration = UIButton.Configuration.prominentGlass()
        configuration.cornerStyle = .capsule
        configuration.baseBackgroundColor = .systemBlue
        configuration.baseForegroundColor = .white
        configuration.imagePlacement = .leading
        configuration.imagePadding = 6
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 16)
        configuration.titleTextAttributesTransformer = Self.text(.headline, weight: .semibold)
        doneButton.configuration = configuration
        doneButton.translatesAutoresizingMaskIntoConstraints = false
        doneButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        applyDoneKey(resting: true)
    }

    /// El ✓ grande mientras hay dictado y «Dictar» en reposo. Todo pasa por `configuration`:
    /// con un `UIButton.Configuration` puesto, `setTitle` y `setImage` se quedan sin efecto.
    private func applyDoneKey(resting: Bool) {
        guard resting != doneResting else { return }
        doneResting = resting
        if resting {
            doneButton.configuration?.title = "Dictar"
            doneButton.configuration?.image = Self.symbol("mic.fill", pointSize: 17, weight: .semibold)
            doneButton.accessibilityLabel = "Dictar"
        } else {
            doneButton.configuration?.title = nil
            doneButton.configuration?.image = Self.symbol("checkmark", pointSize: 17, weight: .bold)
            doneButton.accessibilityLabel = "Terminar y escribir"
        }
    }

    /// La pastilla de una acción de la línea de estado (Deshacer, Abrir Sotto): pequeña,
    /// de vidrio como las teclas, y escondida hasta que la máquina diga que viene al caso.
    private func styleAction(_ button: UIButton, title: String, label: String, action: Selector) {
        // El aire va dentro del botón y el ancho lo pone el texto: con la fuente escalable y
        // un ancho fijo, «Abrir Sotto» a tamaño grande se salía de los 84 pt. Va justo para
        // que la fila de estado quepa en sus 20 pt.
        var configuration = UIButton.Configuration.glass()
        configuration.cornerStyle = .capsule
        configuration.title = title
        configuration.baseForegroundColor = .label
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 10)
        configuration.titleTextAttributesTransformer = Self.text(.caption1, weight: .medium)
        button.configuration = configuration
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = label
        button.isHidden = true
        // Horizontales al máximo: antes de recortar «Deshacer» o «Abrir Sotto» truncará la
        // línea de estado, que para eso tiene la resistencia a la compresión baja.
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    /// Un símbolo SF con el tamaño y el peso del diseño (18 pt y mediano en las teclas).
    private static func symbol(_ name: String, pointSize: CGFloat, weight: UIImage.SymbolWeight) -> UIImage? {
        UIImage(
            systemName: name,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        )
    }

    /// El título de un botón con configuración, en el estilo y el peso que pide el diseño.
    private static func text(
        _ style: UIFont.TextStyle,
        weight: UIFont.Weight
    ) -> UIConfigurationTextAttributesTransformer {
        UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = font(style, weight: weight)
            return outgoing
        }
    }

    private static func font(_ style: UIFont.TextStyle, weight: UIFont.Weight) -> UIFont {
        let descriptor = UIFont.preferredFont(forTextStyle: style)
            .fontDescriptor
            .addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: descriptor, size: 0)
    }

    /// La tecla de retorno enseña lo que hará el campo; el toque siempre escribe un salto de
    /// línea, que es lo que el campo entiende como su tecla de retorno.
    private func applyReturnKey() {
        let key = Self.returnKey(for: returnKeyType)
        // Se compara el nombre del símbolo, no las imágenes: el campo pide el mismo retorno
        // en cada pasada de composición y no hay por qué rehacer la configuración.
        if returnSymbol != key.symbol {
            returnSymbol = key.symbol
            returnButton.configuration?.image = Self.symbol(key.symbol, pointSize: 17, weight: .medium)
                ?? Self.symbol("return", pointSize: 17, weight: .medium)
        }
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

/// Ecualizador simétrico de cápsulas finas que sigue el nivel de voz (0..1). Lo redibuja
/// el CADisplayLink del teclado: aquí solo se suaviza lo que sube y lo que baja, para que
/// el nivel del núcleo no se vea temblar.
final class LevelMeterView: UIView {
    /// Cápsulas del ecualizador; se recortan si el hueco no da para todas.
    private static let peak = 15
    private static let barWidth: CGFloat = 3
    private static let gap: CGFloat = 3.5
    /// En reposo quedan como puntos bajos y suaves, no como una fila apagada.
    private static let restAlpha: CGFloat = 0.3

    /// Nivel ya suavizado: sube rápido y baja despacio.
    private var smoothed: CGFloat = 0

    var level: Float = 0 {
        didSet {
            let target = CGFloat(max(0, min(1, level)))
            // Sin actualizaciones a cero el medidor se quedaría a media asta: en reposo se apaga.
            let next: CGFloat = target < 0.001
                ? 0
                : smoothed + (target - smoothed) * (target > smoothed ? 0.55 : 0.22)
            guard abs(next - smoothed) > 0.0005 else { return }
            smoothed = next
            setNeedsDisplay()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) no se usa")
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        let count = Self.barCount(fitting: rect.width)
        guard count > 0, rect.height > Self.barWidth else { return }
        let total = CGFloat(count) * Self.barWidth + CGFloat(count - 1) * Self.gap
        let first = rect.midX - total / 2
        let tint = tintColor ?? .label
        // Con voz, el azul del sistema; en reposo, los puntos apenas se ven.
        let active = smoothed > 0.02
        (active ? tint : tint.withAlphaComponent(Self.restAlpha)).setFill()
        let growth = rect.height - Self.barWidth
        for index in 0..<count {
            let amplitude = smoothed * Self.envelope(index, of: count)
            let height = Self.barWidth + growth * amplitude
            let capsule = CGRect(
                x: first + CGFloat(index) * (Self.barWidth + Self.gap),
                y: rect.midY - height / 2,
                width: Self.barWidth,
                height: height
            )
            UIBezierPath(roundedRect: capsule, cornerRadius: Self.barWidth / 2).fill()
        }
    }

    /// Las cápsulas que caben de verdad: 15 como mucho, y el grupo va centrado.
    private static func barCount(fitting width: CGFloat) -> Int {
        var count = peak
        while count > 3, CGFloat(count) * barWidth + CGFloat(count - 1) * gap > width {
            count -= 1
        }
        return count
    }

    /// El perfil del ecualizador: alto en el centro y bajo en los bordes, simétrico.
    private static func envelope(_ index: Int, of count: Int) -> CGFloat {
        guard count > 1 else { return 1 }
        let center = CGFloat(count - 1) / 2
        let distance = abs(CGFloat(index) - center) / center
        return 0.34 + 0.66 * cos(distance * .pi / 2)
    }
}
