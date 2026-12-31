import AppKit
import CoreText

/// Plain text. Layout and drawing use the same line breaking rules, on separate workers.
open class TextNode: DisplayNode {
    public var text: String {
        didSet { if oldValue != text { invalidateText() } }
    }
    public var font: NSFont {
        didSet { if oldValue != font { invalidateText() } }
    }
    public var textColor: NSColor = .labelColor {
        didSet { if oldValue != textColor { setNeedsDisplay() } }
    }
    public var alignment: NSTextAlignment = .left {
        didSet { if oldValue != alignment { setNeedsDisplay() } }
    }
    /// Zero allows an unlimited number of lines.
    public var numberOfLines = 1 {
        didSet { if oldValue != numberOfLines { invalidateText() } }
    }
    public var insets = Insets() {
        didSet { if oldValue != insets { invalidateText() } }
    }

    public init(_ text: String = "", font: NSFont = .systemFont(ofSize: 13)) {
        self.text = text
        self.font = font
        super.init()
    }

    private func invalidateText() {
        setNeedsLayout()
        setNeedsDisplay()
    }

    private var snapshot: TextSnapshot {
        TextSnapshot(text: text, font: font as CTFont, limit: numberOfLines, insets: insets)
    }

    open override func makeMeasure() -> NodeLayoutInput.Measure? {
        let value = snapshot
        if value.isShortLine {
            return { size in value.singleLine(width: size.width, fitting: false).size }
        }
        return { size in value.layout(width: size.width).size }
    }

    open override func makeDrawing() -> Drawing? {
        guard !text.isEmpty else { return nil }
        let value = snapshot
        let ink = textColor.cgColor
        let flush: CGFloat = alignment == .center ? 0.5 : alignment == .right ? 1 : 0
        return { context, bounds, cancelled in
            guard !cancelled() else { return }
            let width = bounds.width - value.insets.left - value.insets.right
            context.setFillColor(ink)
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            func draw(_ line: CTLine, at y: CGFloat) {
                let x = value.insets.left + CTLineGetPenOffsetForFlush(line, flush, width)
                context.textPosition = CGPoint(x: x, y: y + value.baseline)
                CTLineDraw(line, context)
            }
            if value.isShortLine {
                let result = value.singleLine(width: bounds.width, fitting: true)
                let y = value.insets.top + max(0, bounds.height - result.size.height) * 0.5
                if y < bounds.height, !cancelled() { draw(result.line, at: y) }
                return
            }
            let result = value.layout(width: bounds.width, cancelled: cancelled)
            var y = value.insets.top + max(0, bounds.height - result.size.height) * 0.5
            for line in result.lines {
                if cancelled() || y >= bounds.height { break }
                draw(line, at: y)
                y += value.lineHeight
            }
        }
    }
}

// CTFont is immutable. Typesetters and lines stay local to each worker.
struct TextSnapshot: @unchecked Sendable {
    let text: String
    let font: CTFont
    let limit: Int
    let insets: Insets

    var lineHeight: CGFloat { ceil(CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)) }
    var baseline: CGFloat { (lineHeight + CTFontGetAscent(font) - CTFontGetDescent(font)) * 0.5 }

    var isShortLine: Bool {
        limit == 1 && !text.isEmpty && text.utf8.count <= 256 && !text.utf8.contains { $0 < 0x20 }
    }

    private var attributes: [NSAttributedString.Key: Any] {
        [.font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]
    }

    // A name or timestamp needs neither a line-break search nor an array of lines.
    // Measure the natural width before truncation, even when only an ellipsis fits.
    func singleLine(width: CGFloat, fitting: Bool) -> (size: CGSize, line: CTLine) {
        let attributes = self.attributes
        let source = NSAttributedString(string: text, attributes: attributes)
        let line = CTLineCreateWithAttributedString(source)
        let natural = CTLineGetTypographicBounds(line, nil, nil, nil)
        let padding = insets.left + insets.right
        let size = CGSize(width: min(width, ceil(natural) + padding), height: lineHeight + insets.top + insets.bottom)
        let available = max(0, width - padding)
        guard fitting, natural > available else { return (size, line) }
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        return (size, CTLineCreateTruncatedLine(line, available, .end, token) ?? token)
    }

    func layout(width: CGFloat, cancelled: () -> Bool = { false }) -> (size: CGSize, lines: [CTLine]) {
        guard !text.isEmpty else { return (.zero, []) }
        if isShortLine, !cancelled() {
            let result = singleLine(width: width, fitting: true)
            return (result.size, [result.line])
        }
        let padding = insets.left + insets.right
        let available = max(0, width - padding)
        let attributes = self.attributes
        let source = NSAttributedString(string: text, attributes: attributes)
        let typesetter = CTTypesetterCreateWithAttributedString(source)
        var lines: [CTLine] = []
        var widest: CGFloat = 0
        var offset = 0
        while offset < source.length && !cancelled() {
            let last = limit > 0 && lines.count + 1 == limit
            let length = last ? source.length - offset :
                CTTypesetterSuggestLineBreak(typesetter, offset, available.isFinite ? available : .greatestFiniteMagnitude)
            guard length > 0 else { break }
            var line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: length))
            let natural = CTLineGetTypographicBounds(line, nil, nil, nil)
            if last && natural > available {
                let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
                line = CTLineCreateTruncatedLine(line, available, .end, token) ?? token
            }
            widest = max(widest, natural)
            lines.append(line)
            offset += length
        }
        return (CGSize(width: min(width, ceil(widest) + padding),
                       height: CGFloat(lines.count) * lineHeight + insets.top + insets.bottom), lines)
    }
}

public final class BadgeNode: TextNode {
    public var count: Int {
        didSet { if oldValue != count { refresh() } }
    }

    public init(count: Int = 0) {
        self.count = count
        super.init(font: .systemFont(ofSize: 11, weight: .semibold))
        textColor = .white
        backgroundColor = .systemRed
        cornerRadius = 9
        insets = Insets(horizontal: 5, vertical: 0)
        alignment = .center
        style.minWidth = 18
        style.height = 18
        style.alignSelf = .center
        refresh()
    }

    private func refresh() {
        isHidden = count <= 0
        text = count <= 0 ? "" : count > 99 ? "99+" : String(count)
    }
}
