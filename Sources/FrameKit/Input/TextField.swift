import AppKit

public final class TextField: NSTextField {
    public convenience init(placeholder: String, target: AnyObject? = nil, action: Selector? = nil) {
        self.init(frame: .zero)
        placeholderString = placeholder
        self.target = target
        self.action = action
    }
}
