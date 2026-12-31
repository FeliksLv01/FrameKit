import AppKit

public final class ProgressView: View {
    public enum Style { case bar, ring }
    public var tint: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
    public var trackColor: NSColor = .quaternaryLabelColor { didSet { needsDisplay = true } }
    public var thickness: CGFloat = 3 {
        didSet { needsLayout = true; invalidateIntrinsicContentSize() }
    }
    public var fraction: Double {
        get { value }
        set {
            let next = newValue.isFinite ? min(1, max(0, newValue)) : 0
            guard value != next else { return }
            value = next
            setAccessibilityValue(next)
            needsDisplay = true
        }
    }

    private let style: Style
    private var value = 0.0
    private let track = CAShapeLayer()
    private let indicator = CAShapeLayer()

    public init(style: Style = .bar) {
        self.style = style
        super.init(frame: .zero)
        for stroke in [track, indicator] {
            stroke.fillColor = nil
            stroke.lineCap = .round
            layer?.addSublayer(stroke)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(1)
        setAccessibilityValue(value)
        needsDisplay = true
    }

    public override var intrinsicContentSize: CGSize {
        style == .ring ? CGSize(width: 24, height: 24) : CGSize(width: 100, height: max(0, thickness))
    }

    public override func layout() {
        super.layout()
        let line = min(max(0, thickness), bounds.width, bounds.height)
        let path = CGMutablePath()
        if style == .ring {
            path.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY),
                        radius: (min(bounds.width, bounds.height) - line) / 2,
                        startAngle: .pi / 2, endAngle: -.pi * 1.5, clockwise: true)
        } else {
            path.move(to: CGPoint(x: bounds.minX + line / 2, y: bounds.midY))
            path.addLine(to: CGPoint(x: bounds.maxX - line / 2, y: bounds.midY))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for stroke in [track, indicator] {
            stroke.lineWidth = line
            stroke.path = path
        }
        CATransaction.commit()
    }

    public override func updateLayer() {
        super.updateLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.strokeColor = trackColor.cgColor
            indicator.strokeColor = tint.cgColor
            indicator.strokeEnd = CGFloat(fraction)
            indicator.isHidden = fraction == 0
        }
        CATransaction.commit()
    }
}
