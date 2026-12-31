import AppKit

public final class ColorWell: NSColorWell {
    public convenience init(_ color: NSColor, target: AnyObject? = nil, action: Selector? = nil) {
        self.init(frame: .zero)
        self.color = color
        self.target = target
        self.action = action
    }
}
