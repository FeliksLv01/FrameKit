import AppKit

/// Base class for custom target/action controls with their own drawing and tracking.
open class Control: NSControl {
    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }

    open override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// A native button without extra tracking areas. Use Button for built-in hover styles.
open class ActionButton: NSButton {
    public convenience init(symbol: String, label: String, target: AnyObject? = nil, action: Selector? = nil) {
        self.init(frame: .zero)
        title = ""
        imagePosition = .imageOnly
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        setAccessibilityLabel(label)
        toolTip = label
        self.target = target
        self.action = action
    }

    open override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
