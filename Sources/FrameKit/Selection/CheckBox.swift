import AppKit

public final class CheckBox: NSButton {
    public convenience init(_ title: String, selected: Bool = false, target: AnyObject? = nil, action: Selector? = nil) {
        self.init(frame: .zero)
        setButtonType(.switch)
        self.title = title
        state = selected ? .on : .off
        self.target = target
        self.action = action
    }
}
