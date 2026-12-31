import AppKit

public enum Corners: Equatable {
    case rounded(CGFloat)
    case capsule

    func radius(in rect: CGRect) -> CGFloat {
        switch self {
        case let .rounded(radius): max(0, radius)
        case .capsule: min(rect.width, rect.height) / 2
        }
    }
}

/// A layer-backed surface. Subclasses can override layout and updateLayer, calling super first.
open class View: NSView {
    public var fill: NSColor? { didSet { needsDisplay = true } }
    public var borderColor: NSColor? { didSet { needsDisplay = true } }
    public var borderWidth: CGFloat = 1 { didSet { needsDisplay = true } }
    public var corners: Corners = .rounded(0) { didSet { needsLayout = true } }
    public var passesThroughHits = false

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    public convenience init(fill: NSColor, corners: Corners = .rounded(0)) {
        self.init(frame: .zero)
        self.fill = fill
        self.corners = corners
    }

    @available(*, unavailable)
    required public init?(coder: NSCoder) { nil }

    open override var wantsUpdateLayer: Bool { true }

    open override func hitTest(_ point: NSPoint) -> NSView? {
        passesThroughHits ? nil : super.hitTest(point)
    }

    open override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    open override func layout() {
        super.layout()
        let radius = corners.radius(in: bounds)
        if layer?.cornerRadius != radius { layer?.cornerRadius = radius }
    }

    open override func updateLayer() {
        guard let layer, fill != nil || borderColor != nil || layer.backgroundColor != nil || layer.borderWidth > 0 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.backgroundColor = fill?.cgColor
            layer.borderWidth = borderColor == nil ? 0 : max(0, borderWidth)
            layer.borderColor = borderColor?.cgColor
        }
    }
}
