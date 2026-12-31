import AppKit

/// A capsule for text, or a circular indicator when its text is empty.
open class Badge: Label {
    public var diameter: CGFloat { didSet { invalidateIntrinsicContentSize() } }

    public init(text: String = "", diameter: CGFloat = 16, color: NSColor = .systemRed,
                font: NSFont = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)) {
        self.diameter = diameter
        super.init(text: text, font: font, color: .white)
        fill = color
        corners = .capsule
        alignment = .center
        passesThroughHits = true
    }

    open override var intrinsicContentSize: CGSize {
        let height = max(0, diameter)
        return CGSize(width: stringValue.isEmpty ? height : max(height, naturalWidth + 8), height: height)
    }
}
