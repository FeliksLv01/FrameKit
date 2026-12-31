import AppKit

public final class Popover: NSPopover {
    public convenience init(_ view: NSView, size: CGSize, behavior: NSPopover.Behavior = .transient) {
        self.init()
        let controller = NSViewController()
        controller.view = view
        contentViewController = controller
        contentSize = size
        self.behavior = behavior
    }
}
