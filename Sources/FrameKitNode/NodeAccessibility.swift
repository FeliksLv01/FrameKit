import AppKit

final class NodeAccessibility: NSAccessibilityElement {
    private weak var node: Node?

    init(_ node: Node) {
        self.node = node
        super.init()
    }

    override func accessibilityParent() -> Any? {
        guard Thread.isMainThread else { return nil }
        return MainActor.assumeIsolated { [node] () -> NodeView? in node?.host }
    }

    override func accessibilityLabel() -> String? {
        guard Thread.isMainThread else { return nil }
        return MainActor.assumeIsolated { [node] in node?.accessibilityLabel ?? (node as? TextNode)?.text }
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        guard Thread.isMainThread else { return nil }
        return MainActor.assumeIsolated { [node] in
            if node?.onPress != nil { return .button }
            return node is ImageNode ? .image : .staticText
        }
    }

    override func accessibilityFrame() -> NSRect {
        guard Thread.isMainThread else { return .zero }
        return MainActor.assumeIsolated { [node] in
            guard let node, let host = node.host, let window = host.window else { return .zero }
            return window.convertToScreen(host.convert(node.absoluteFrame, to: nil))
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard Thread.isMainThread else { return false }
        return MainActor.assumeIsolated { [node] in
            guard let node, let press = node.onPress, node.isVisibleInHierarchy else { return false }
            press()
            return true
        }
    }
}

extension Node {
    func appendAccessibility(to children: inout [Any]) {
        guard !isHidden, alpha > 0 else { return }
        if let view = (self as? ViewNode)?.view { children.append(view) }
        else if accessibilityLabel != nil || (self as? TextNode)?.text.isEmpty == false {
            children.append(accessibilityElement)
        }
        for child in subnodes { child.appendAccessibility(to: &children) }
    }
}
