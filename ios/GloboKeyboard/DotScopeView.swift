import UIKit

/// Las bolitas que siguen la voz: el `DotScope` de hex, con lo justo para una extensión.
/// La mueve el `CADisplayLink` del teclado con `level` (0..1).
///
/// Adaptado de hex (MIT): ios/HEXShared/DotScope.swift.
final class DotScopeView: UIView {
    var isDark = false {
        didSet { setNeedsDisplay() }
    }

    var level: Float = 0 {
        didSet {
            push(CGFloat(max(0, min(1, level))))
        }
    }

    /// Bolitas del ancho de la caja: el historial entra por la izquierda y sale por la derecha.
    private let count = 41
    private var history: [CGFloat]
    private var newest = 0

    override init(frame: CGRect) {
        history = Array(repeating: 0, count: count)
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) no se usa")
    }

    private func push(_ value: CGFloat) {
        newest = (newest + 1) % count
        history[newest] = value
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), rect.width > 0 else { return }
        let step = (rect.width - 4) / CGFloat(count - 1)
        let ink = isDark ? UIColor.white : UIColor.black
        for index in 0..<count {
            let value = history[(newest + 1 + index) % count]
            // Las puntas más pequeñas: la barra se ve como una onda en un pozo.
            let envelope = 0.55 + 0.45 * sin(.pi * CGFloat(index) / CGFloat(count - 1))
            let radius = 1.2 + 3 * value * envelope
            context.setFillColor(ink.withAlphaComponent(0.26 + 0.58 * value * envelope).cgColor)
            context.fillEllipse(in: CGRect(
                x: 2 + CGFloat(index) * step - radius,
                y: rect.midY - radius,
                width: radius * 2,
                height: radius * 2
            ))
        }
    }
}
