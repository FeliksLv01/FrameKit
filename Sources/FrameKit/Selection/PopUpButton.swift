import AppKit

public final class PopUpButton: NSPopUpButton {
    public convenience init(_ titles: [String], selected: Int = 0,
                            target: AnyObject? = nil, action: Selector? = nil) {
        self.init(frame: .zero, pullsDown: false)
        for title in titles { menu?.addItem(withTitle: title, action: nil, keyEquivalent: "") }
        selectItem(at: titles.indices.contains(selected) ? selected : -1)
        self.target = target
        self.action = action
    }
}
