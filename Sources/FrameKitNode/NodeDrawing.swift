import AppKit

/// A value-only display list captured on the main actor. Each frame is parent-relative.
struct NodeDrawing: Sendable {
    let frame: CGRect
    let alpha: CGFloat
    let radius: CGFloat
    let clip: Bool
    let background: CGColor?
    let content: DisplayNode.Drawing?
    let children: [NodeDrawing]

    @MainActor
    init(_ node: Node, scale: CGFloat, root: Bool = false) {
        frame = root ? node.bounds : node.frame
        // The root layer still owns its position, opacity, mask and background.
        alpha = root ? 1 : min(1, max(0, node.alpha))
        radius = root ? 0 : node.cornerRadius
        clip = !root && node.clipsToBounds
        background = root ? nil : node.backgroundColor?.cgColor
        if let image = node as? ImageNode {
            content = image.makeImageDrawing(scale: scale)
        } else {
            content = (node as? DisplayNode)?.makeDrawing()
        }
        children = node.subnodes.compactMap { child in
            guard !child.isHidden, child.alpha > 0 else { return nil }
            return NodeDrawing(child, scale: scale)
        }
    }

    func paint(in context: CGContext, cancelled: () -> Bool) {
        guard !cancelled() else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: frame.minX, y: frame.minY)
        let bounds = CGRect(origin: .zero, size: frame.size)
        if alpha < 1 {
            context.setAlpha(alpha)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        if clip || background != nil {
            let radius = max(0, min(radius, bounds.width / 2, bounds.height / 2))
            let path = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
            if clip {
                context.addPath(path)
                context.clip()
            }
            if let background {
                context.setFillColor(background)
                context.addPath(path)
                context.fillPath()
            }
        }
        if let content, !bounds.isEmpty {
            context.saveGState()
            context.clip(to: bounds)
            content(context, bounds, cancelled)
            context.restoreGState()
        }
        for child in children {
            if cancelled() { break }
            child.paint(in: context, cancelled: cancelled)
        }
        if alpha < 1 { context.endTransparencyLayer() }
    }
}

extension Node {
    /// Native controls need their own host. A finite bitmap also cannot express
    /// overflow outside the group's bounds unless it is explicitly clipped.
    func canRasterize(inside region: CGRect?) -> Bool {
        if self is ViewNode { return false }
        if let image = self as? ImageNode, !image.supportsRasterization { return false }
        let limit = clipsToBounds ? nil : region
        for child in subnodes {
            if let limit, !child.isHidden, !child.frame.isEmpty, !limit.contains(child.frame) { return false }
            let local = limit?.offsetBy(dx: -child.frame.minX, dy: -child.frame.minY)
            if !child.canRasterize(inside: local) { return false }
        }
        return true
    }
}
