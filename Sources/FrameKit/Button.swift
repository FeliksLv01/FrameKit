import AppKit

/// A borderless native button. AppKit owns tracking, key equivalents and target/action.
open class Button: ActionButton {
    public struct Style {
        public var fill: NSColor
        public var tint: NSColor

        public init(fill: NSColor = .clear, tint: NSColor = .labelColor) {
            self.fill = fill
            self.tint = tint
        }
    }

    public var normal = Style() { didSet { refresh() } }
    public var hover = Style(fill: .quaternaryLabelColor) { didSet { refresh() } }
    public var pressed = Style(fill: .tertiaryLabelColor) { didSet { refresh() } }
    public var disabled = Style(tint: .disabledControlTextColor) { didSet { refresh() } }
    public var corners: Corners = .rounded(6) { didSet { needsLayout = true } }
    private var inside = false

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        addTrackingArea(.init(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited], owner: self))
        refresh()
    }

    @available(*, unavailable)
    required public init?(coder: NSCoder) { nil }

    open override var isEnabled: Bool {
        didSet {
            refresh()
            window?.invalidateCursorRects(for: self)
        }
    }

    open override func resetCursorRects() {
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }

    open override func mouseEntered(with event: NSEvent) { inside = true; refresh() }
    open override func mouseExited(with event: NSEvent) { inside = false; refresh() }

    open override func highlight(_ flag: Bool) {
        super.highlight(flag)
        refresh(highlighted: flag)
    }

    open override func layout() {
        super.layout()
        layer?.cornerRadius = corners.radius(in: bounds)
    }

    open override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    open override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        inside = false
        refresh()
    }

    private func refresh(highlighted: Bool? = nil) {
        let style = !isEnabled ? disabled : (highlighted ?? isHighlighted) ? pressed : inside ? hover : normal
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = style.fill.cgColor
            if contentTintColor != style.tint { contentTintColor = style.tint }
        }
    }
}
