import UIKit

/// Los colores del teclado del sistema y las piezas que los usan: el keycap, la fila de teclas y
/// la vista de entrada.
///
/// Adaptado de hex (MIT): ios/HEXShared/FullKeyboard/FullKeyboardPalette.swift y
/// ios/HEXShared/FullKeyboard/HexKeyViews.swift. Los grises están medidos sobre el teclado de
/// iOS 26/27; el azul es el `#007AFF` de Apple.
struct GloboPalette {
    let isDark: Bool

    init(isDark: Bool) {
        self.isDark = isDark
    }

    private static func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    /// El cristal de iOS detrás del teclado, por si el sistema no lo pinta.
    var glass: UIColor { isDark ? Self.rgb(0x17181A) : Self.rgb(0xDFE1E6) }
    /// Una tecla de letra: blanca de día, cristal clara de noche.
    var keyFill: UIColor { isDark ? UIColor(white: 1, alpha: 0.16) : .white }
    /// Una tecla de función (⇧, ⌫, 123, 🌐): gris sobre el cristal.
    var functionFill: UIColor { isDark ? UIColor(white: 1, alpha: 0.26) : UIColor(white: 0, alpha: 0.065) }
    var keyPressedFill: UIColor { isDark ? UIColor(white: 1, alpha: 0.32) : Self.rgb(0xD8DCE4) }
    var functionPressedFill: UIColor { isDark ? UIColor(white: 1, alpha: 0.44) : Self.rgb(0xC5C5C9) }
    /// El azul de acción de Apple: el ✓ y la tecla de retorno.
    var actionFill: UIColor { Self.rgb(0x007AFF) }
    var actionPressedFill: UIColor { Self.rgb(0x0062CC) }
    /// La letra de una tecla.
    var keyText: UIColor { isDark ? .white : .black }
    /// El tiempo y lo que no es la letra.
    var textMuted: UIColor { isDark ? UIColor(white: 1, alpha: 0.56) : Self.rgb(0x525763) }
    /// La línea de lo que se va entendiendo, como las palabras de la barra de hex.
    var stripText: UIColor { isDark ? UIColor(white: 1, alpha: 0.58) : UIColor(white: 0, alpha: 0.67) }
    /// La sombra de 1 pt bajo el keycap: Apple la pone de día y no de noche.
    var keyShadow: UIColor { isDark ? .clear : UIColor(white: 0, alpha: 0.10) }
    /// El pozo de las bolitas del dictado: un poco más oscuro que el cristal.
    var wellFill: UIColor { isDark ? UIColor(white: 0, alpha: 0.22) : UIColor(white: 0, alpha: 0.055) }

    static let cornerRadius: CGFloat = 8.5
    /// El radio de un keycap pequeño y redondo (✕, ✓).
    static let roundRadius: CGFloat = 19
}

extension CGContext {
    /// Un keycap del teclado del sistema: esquinas continuas y, si toca, la sombra de 1 pt.
    func fillKeycap(_ rect: CGRect, fill: UIColor, shadow: UIColor, radius: CGFloat) {
        let path = UIBezierPath(roundedRect: rect, cornerRadius: radius).cgPath
        saveGState()
        if shadow != .clear {
            setShadow(offset: CGSize(width: 0, height: 1), blur: 0.5, color: shadow.cgColor)
        }
        addPath(path)
        setFillColor(fill.cgColor)
        fillPath()
        restoreGState()
    }
}

/// Una tecla del teclado del sistema: el keycap, su sombra, la letra o el símbolo y el cambio de
/// color al pulsarla. Se pinta sola, así no arrastra capas ni vistas de más.
///
/// Adaptado de hex (MIT): ios/HEXShared/FullKeyboard/HexKeyViews.swift (`PanelKeyButton`).
final class GloboKeyButton: UIControl {
    enum Kind {
        /// Letra o número: keycap claro.
        case letter
        /// Función (⇧, ⌫, 123, 🌐): keycap gris.
        case function
        /// La acción principal (✓, Dictar, ↵): keycap azul.
        case primary
    }

    var kind: Kind = .letter {
        didSet { setNeedsDisplay() }
    }

    var title: String? {
        didSet { setNeedsDisplay() }
    }

    var symbol: String? {
        didSet { setNeedsDisplay() }
    }

    var titleFont = UIFont.systemFont(ofSize: 22, weight: .regular) {
        didSet { setNeedsDisplay() }
    }

    var symbolPointSize: CGFloat = 18 {
        didSet { setNeedsDisplay() }
    }

    /// Redondo (✕, ✓): el radio es la mitad del alto, como los botones de la barra de hex.
    var isRound = false {
        didSet { setNeedsDisplay() }
    }

    /// La tecla de texto que escribe esta tecla, si escribe algo.
    var char: String?
    /// La vocal con tilde que sale al mantenerla pulsada.
    var accent: String?
    /// Es una letra: ⇧ la pone en mayúscula.
    var isLetter = false

    var palette = GloboPalette(isDark: false) {
        didSet { setNeedsDisplay() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityTraits = [.button, .keyboardKey]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) no se usa")
    }

    override var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1 : 0.4 }
    }

    override var isHighlighted: Bool {
        didSet { if isHighlighted != oldValue { setNeedsDisplay() } }
    }

    // El clic del teclado, al apoyar el dedo como el del sistema.
    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        isHighlighted = true
        UIDevice.current.playInputClick()
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        isHighlighted = false
    }

    override func cancelTracking(with event: UIEvent?) {
        isHighlighted = false
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.fillKeycap(
            bounds,
            fill: isHighlighted ? pressedFill : fill,
            shadow: palette.keyShadow,
            radius: isRound ? min(bounds.width, bounds.height) / 2 : GloboPalette.cornerRadius
        )
        let ink = kind == .primary ? UIColor.white : palette.keyText
        if let symbol,
           let image = UIImage(
               systemName: symbol,
               withConfiguration: UIImage.SymbolConfiguration(pointSize: symbolPointSize, weight: .regular)
           )?.withTintColor(ink, renderingMode: .alwaysOriginal) {
            let size = image.size
            image.draw(in: CGRect(
                x: bounds.midX - size.width / 2,
                y: bounds.midY - size.height / 2,
                width: size.width,
                height: size.height
            ))
        } else if let title {
            // Una palabra larga («Siguiente») se encoge hasta caber en la tecla.
            var font = titleFont
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
            var size = (title as NSString).size(withAttributes: attributes)
            if size.width > bounds.width - 8, size.width > 0 {
                let scale = max(0.6, (bounds.width - 8) / size.width)
                font = titleFont.withSize(titleFont.pointSize * scale)
                attributes = [.font: font, .foregroundColor: ink]
                size = (title as NSString).size(withAttributes: attributes)
            }
            (title as NSString).draw(
                at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                withAttributes: attributes
            )
        }
    }

    private var fill: UIColor {
        switch kind {
        case .letter: return palette.keyFill
        case .function: return palette.functionFill
        case .primary: return palette.actionFill
        }
    }

    private var pressedFill: UIColor {
        switch kind {
        case .letter: return palette.keyPressedFill
        case .function: return palette.functionPressedFill
        case .primary: return palette.actionPressedFill
        }
    }
}

/// Una fila de teclas: reparte el ancho por pesos, como el teclado del sistema (una letra pesa 1
/// y ⇧ o ⌫ pesan más). Se coloca a mano porque las teclas no cambian de tamaño.
final class KeysRowView: UIView {
    struct Item {
        let view: UIView
        /// Anchos relativos: 1 es una letra.
        let weight: CGFloat
    }

    /// Alto de un keycap del sistema en un iPhone.
    static let keyHeight: CGFloat = 42

    var gap: CGFloat = 6 {
        didSet { setNeedsLayout() }
    }

    var items: [Item] = [] {
        didSet { rebuild() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) no se usa")
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: Self.keyHeight)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let total = items.reduce(CGFloat(0)) { $0 + $1.weight }
        let usable = bounds.width - gap * CGFloat(max(0, items.count - 1))
        guard !items.isEmpty, total > 0, usable > 0 else { return }
        let unit = usable / total
        var x = bounds.minX
        for item in items {
            let width = (unit * item.weight).rounded()
            item.view.frame = CGRect(x: x, y: bounds.minY, width: width, height: bounds.height)
            x += width + gap
        }
    }

    private func rebuild() {
        for view in subviews {
            view.removeFromSuperview()
        }
        for item in items {
            addSubview(item.view)
        }
        setNeedsLayout()
    }
}

/// La vista de entrada del teclado: la del sistema (`UIInputView` de estilo teclado), para que el
/// fondo sea el de Apple y el clic de las teclas se oiga. El clic solo suena si la vista de
/// entrada es la que adopta `UIInputViewAudioFeedback`, no una hija.
///
/// Adaptado de hex (MIT): ios/HEXKeyboard/KeyboardInputView.swift y su `loadView()`.
final class GloboInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}
