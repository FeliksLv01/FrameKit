import AppKit

public final class Switch: NSSwitch {
    public convenience init(label: String, isOn: Bool, target: AnyObject? = nil, action: Selector? = nil) {
        self.init(frame: .zero)
        setAccessibilityLabel(label)
        state = isOn ? .on : .off
        self.target = target
        self.action = action
    }
}
