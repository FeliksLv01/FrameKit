import AppKit
import CoreText

/// A single line of static text. The line is shaped once per string or font change.
open class Label: View {
    public var stringValue: String {
        didSet {
            guard oldValue != stringValue else { return }
            setAccessibilityValue(stringValue)
            shaped = nil
            invalidateIntrinsicContentSize()
            if canvas.ink != nil { updateContent() } else { needsDisplay = true }
        }
    }
    public var font: NSFont { didSet { if font != oldValue { resetLine() } } }
    public var textColor: NSColor { didSet { if textColor != oldValue { needsDisplay = true } } }
    public var alignment: NSTextAlignment = .left { didSet { needsDisplay = true } }
    public var lineBreakMode: NSLineBreakMode = .byTruncatingTail { didSet { needsDisplay = true } }
    public var insets = NSEdgeInsets() {
        didSet {
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
    }

    private let canvas = LineCanvas()
    private var shaped: CTLine?
    private var line: CTLine {
        if let shaped { return shaped }
        let result = shape(stringValue)
        shaped = result
        return result
    }

    private lazy var attributes = Self.attributes(for: font)

    private static func attributes(for font: NSFont) -> [NSAttributedString.Key: Any] {
        [
            .font: font,
            .init(kCTForegroundColorFromContextAttributeName as String): true
        ]
    }

    private func shape(_ text: String) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    public init(text: String = "", font: NSFont = .systemFont(ofSize: NSFont.systemFontSize), color: NSColor = .labelColor) {
        self.stringValue = text
        self.font = font
        self.textColor = color
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityValue(text)
        canvas.needsDisplayOnBoundsChange = true
        layer?.addSublayer(canvas)
        needsDisplay = true
    }

    public convenience init(size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) {
        self.init(font: .systemFont(ofSize: size, weight: weight), color: color)
    }

    private func updateContent() {
        canvas.source = stringValue.isEmpty ? nil : line
        if canvas.source == nil { canvas.contents = nil } else { canvas.setNeedsDisplay() }
    }

    private func resetLine() {
        attributes = Self.attributes(for: font)
        canvas.ellipsis = nil
        shaped = nil
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    public var naturalWidth: CGFloat {
        ceil(CTLineGetTypographicBounds(line, nil, nil, nil)) + insets.left + insets.right
    }

    public var naturalHeight: CGFloat {
        ceil(font.ascender - font.descender + font.leading) + insets.top + insets.bottom
    }

    open override var intrinsicContentSize: CGSize { CGSize(width: naturalWidth, height: naturalHeight) }
    public func sizeToFit() { setFrameSize(intrinsicContentSize) }

    open override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    open override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsDisplay = true
    }

    open override func layout() {
        super.layout()
        let target = CGRect(x: bounds.minX + insets.left, y: bounds.minY + (isFlipped ? insets.top : insets.bottom),
                            width: max(0, bounds.width - insets.left - insets.right),
                            height: max(0, bounds.height - insets.top - insets.bottom))
        if canvas.frame != target {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            canvas.frame = target
            CATransaction.commit()
        }
    }

    open override func updateLayer() {
        super.updateLayer()
        let scale = window?.backingScaleFactor ?? 2
        if canvas.contentsScale != scale { canvas.contentsScale = scale }
        canvas.baselineOffset = (font.ascender + font.descender) * 0.5
        canvas.alignment = alignment
        canvas.mode = lineBreakMode
        if canvas.ellipsis == nil { canvas.ellipsis = shape("…") }
        effectiveAppearance.performAsCurrentDrawingAppearance { canvas.ink = textColor.cgColor }
        updateContent()
    }
}

private final class LineCanvas: CALayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }

    var source: CTLine?
    var ink: CGColor?
    var alignment = NSTextAlignment.left
    var mode = NSLineBreakMode.byTruncatingTail
    var baselineOffset: CGFloat = 0
    var ellipsis: CTLine?

    private func fitted(_ source: CTLine) -> CTLine? {
        let kind: CTLineTruncationType
        switch mode {
        case .byTruncatingHead: kind = .start
        case .byTruncatingMiddle: kind = .middle
        case .byTruncatingTail: kind = .end
        default: return source
        }
        guard CTLineGetTypographicBounds(source, nil, nil, nil) > bounds.width else { return source }
        return CTLineCreateTruncatedLine(source, bounds.width, kind, ellipsis)
    }

    override func draw(in context: CGContext) {
        guard let ink, let source, let visible = fitted(source) else { return }
        context.setFillColor(ink)
        context.textMatrix = .identity
        let x: CGFloat
        switch alignment {
        case .center: x = CTLineGetPenOffsetForFlush(visible, 0.5, bounds.width)
        case .right: x = CTLineGetPenOffsetForFlush(visible, 1, bounds.width)
        default: x = 0
        }
        let y = bounds.midY - baselineOffset
        context.textPosition = CGPoint(x: x, y: (y * contentsScale).rounded() / contentsScale)
        CTLineDraw(visible, context)
    }
}
