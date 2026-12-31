import AppKit

/// Arranges views whose sizing is managed by Auto Layout.
public final class StackView: NSStackView {
    public convenience init(_ views: [NSView], axis: NSUserInterfaceLayoutOrientation, spacing: CGFloat) {
        self.init(views: views)
        orientation = axis
        self.spacing = spacing
    }
}
