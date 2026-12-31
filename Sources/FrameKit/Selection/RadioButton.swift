import AppKit

public final class RadioButton: NSButton {
    public convenience init(_ title: String, selected: Bool = false, target: AnyObject? = nil, action: Selector? = nil) {
        self.init(frame: .zero)
        setButtonType(.radio)
        self.title = title
        state = selected ? .on : .off
        self.target = target
        self.action = action
    }
}
