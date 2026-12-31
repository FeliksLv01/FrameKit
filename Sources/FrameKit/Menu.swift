import AppKit

@MainActor
public enum MenuEntry {
    case item(String, target: AnyObject?, action: Selector, key: String = "", enabled: Bool = true, checked: Bool = false)
    case group(String, [MenuEntry])
    case separator
}

public final class Menu: NSMenu {
    public convenience init(_ entries: [MenuEntry], title: String = "") {
        self.init(title: title)
        autoenablesItems = false
        for entry in entries {
            switch entry {
            case .separator:
                addItem(.separator())
            case let .group(name, children):
                let item = addItem(withTitle: name, action: nil, keyEquivalent: "")
                item.submenu = Menu(children, title: name)
            case let .item(name, target, action, key, enabled, checked):
                let item = addItem(withTitle: name, action: action, keyEquivalent: key)
                item.target = target
                item.isEnabled = enabled
                item.state = checked ? .on : .off
            }
        }
    }
}
