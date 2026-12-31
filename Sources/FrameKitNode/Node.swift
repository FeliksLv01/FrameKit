import AppKit
import FrameKit

/// A persistent UI object. Geometry and appearance are mutated on the main actor.
/// Only immutable measurements and drawing closures leave the main actor.
@MainActor
open class Node {
    private static var nextID: UInt64 = 0
    public let id: UInt64
    public private(set) weak var supernode: Node?
    public private(set) var subnodes: [Node] = []
    public private(set) weak var host: NodeView?
    public private(set) var layer: CALayer?
    public var flex: Flex { Flex(self) }
    public var style = FlexStyle() {
        didSet { if oldValue != style { invalidateLayout() } }
    }
    public var frame: CGRect = .zero {
        didSet {
            guard oldValue != frame else { return }
            if oldValue.origin != frame.origin { movesDescendants = true }
            if oldValue.size != frame.size { setNeedsDisplay() }
            else { requestCommit() }
        }
    }
    public var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    public var isHidden = false {
        didSet {
            guard oldValue != isHidden else { return }
            movesDescendants = true
            if isHidden {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                suspendDrawing(hide: true)
                CATransaction.commit()
            }
            requestCommit()
            invalidateLayout()
        }
    }
    public var alpha: CGFloat = 1 {
        didSet {
            guard oldValue != alpha else { return }
            movesDescendants = true
            requestCommit()
        }
    }
    public var cornerRadius: CGFloat = 0 { didSet { if oldValue != cornerRadius { requestCommit() } } }
    public var clipsToBounds = false { didSet { if oldValue != clipsToBounds { requestCommit() } } }
    public var backgroundColor: NSColor? { didSet { if oldValue != backgroundColor { requestCommit() } } }
    /// Combine this node and its descendants into one asynchronously rendered layer.
    public var rasterizesSubtree = false {
        didSet { if oldValue != rasterizesSubtree { setNeedsDisplay() } }
    }
    public private(set) var isRasterized = false
    private weak var rasterOwner: Node?

    public var onPress: (@MainActor () -> Void)?
    public var accessibilityLabel: String?
    lazy var accessibilityElement = NodeAccessibility(self)

    var isVisibleInHierarchy: Bool {
        guard host?.rangeState == .visible, (rasterOwner?.layer ?? layer)?.isHidden == false else { return false }
        var cursor: Node? = self
        while let node = cursor {
            if node.isHidden || node.alpha <= 0 { return false }
            cursor = node.supernode
        }
        return true
    }

    var absoluteFrame: CGRect {
        var result = frame
        var parent = supernode
        while let node = parent {
            result = result.offsetBy(dx: node.frame.minX, dy: node.frame.minY)
            parent = node.supernode
        }
        return result
    }

    private var cachedInput: NodeLayoutInput?
    private(set) var measurementRevision: UInt64 = 0
    private var dirty = true
    private var needsCommit = true
    private var movesDescendants = false
    private var job: CanvasJob?

    public init() {
        Node.nextID &+= 1
        id = Node.nextID
    }

    public func addSubnode(_ child: Node) {
        if child.supernode === self { return }
        var ancestor: Node? = self
        while let current = ancestor {
            precondition(child !== current, "A node cannot contain itself")
            ancestor = current.supernode
        }
        precondition(child.host?.root !== child, "Detach the root from its host before reparenting")
        child.removeFromSupernode()
        child.supernode = self
        subnodes.append(child)
        if isRasterized { setNeedsDisplay() } else { requestCommit() }
        if let host { child.attach(to: host) }
        invalidateLayout()
    }

    public func removeFromSupernode() {
        guard let parent = supernode else { return }
        detach()
        parent.subnodes.removeAll { $0 === self }
        supernode = nil
        parent.setNeedsDisplay()
        parent.invalidateLayout()
    }

    public func layoutInput() -> NodeLayoutInput {
        if let cachedInput { return cachedInput }
        let input = NodeLayoutInput(self)
        cachedInput = input
        return input
    }

    /// Supply a pure, thread-safe measurement for a leaf. Capture values, never the node.
    open func makeMeasure() -> NodeLayoutInput.Measure? { nil }
    /// Called for manual layouts, with bounds already assigned.
    open func layout() {}
    open func didEnterHierarchy() {}
    open func didExitHierarchy() {}
    open func prepareForReuse() {}

    public func setNeedsLayout() {
        measurementRevision &+= 1
        invalidateLayout()
    }

    private func invalidateLayout() {
        var cursor: Node? = self
        while let node = cursor {
            node.cachedInput = nil
            cursor = node.supernode
        }
        host?.invalidateLayout()
    }

    public func setNeedsDisplay() {
        job?.cancel()
        job = nil
        dirty = true
        requestCommit()
    }

    private func requestCommit() {
        if let rasterOwner {
            rasterOwner.setNeedsDisplay()
            return
        }
        var cursor: Node? = self
        while let node = cursor, !node.needsCommit {
            node.needsCommit = true
            cursor = node.supernode
        }
        host?.requestDisplay()
    }

    func attach(to host: NodeView) {
        if layer != nil || rasterOwner != nil { detach() }
        self.host = host
        needsCommit = true
        dirty = true
        for child in subnodes { child.attach(to: host) }
    }

    func detach() {
        for child in subnodes { child.detach() }
        setNeedsDisplay()
        if let rasterOwner {
            rasterOwner.layer?.contents = nil
            self.rasterOwner = nil
            didExitHierarchy()
        }
        isRasterized = false
        if let layer {
            didExitHierarchy()
            layer.removeFromSuperlayer()
            self.layer = nil
        }
        host = nil
    }

    func suspendDrawing(hide: Bool = false) {
        setNeedsDisplay()
        if hide {
            rasterOwner?.layer?.contents = nil
            layer?.isHidden = true
            (self as? ViewNode)?.view?.isHidden = true
        }
        for child in subnodes { child.suspendDrawing(hide: hide) }
    }

    func promoteDrawing() {
        if self is ViewNode { requestCommit() }
        job?.promote()
        for child in subnodes { child.promoteDrawing() }
    }

    func clearPixels() {
        layer?.contents = nil
        for child in subnodes { child.clearPixels() }
    }

    private func joinRasterGroup(_ owner: Node) {
        if rasterOwner !== owner {
            let mounted = layer != nil || rasterOwner != nil
            job?.cancel()
            job = nil
            layer?.removeFromSuperlayer()
            layer = nil
            rasterOwner = owner
            isRasterized = false
            if !mounted { didEnterHierarchy() }
        }
        for child in subnodes { child.joinRasterGroup(owner) }
    }

    func reuse() {
        (self as? CellNode)?.beginReuse()
        prepareForReuse()
        for child in subnodes { child.reuse() }
        setNeedsDisplay()
        layer?.contents = nil
        layer?.isHidden = true
        (self as? ViewNode)?.view?.isHidden = true
    }

    func place(_ layout: NodeLayout?) {
        if let layout {
            guard let rect = layout.frames[id] else { return }
            frame = rect
        } else {
            self.layout()
        }
        for child in subnodes where !child.isHidden { child.place(layout) }
    }

    func commit(to parent: CALayer, origin: CGPoint, hidden: Bool, opacity: CGFloat,
                index: UInt32 = 0, parentMoved: Bool = false) {
        guard let host, needsCommit || parentMoved || layer?.superlayer !== parent else { return }
        needsCommit = false
        let propagate = movesDescendants || parentMoved
        movesDescendants = false
        let invisible = hidden || isHidden
        if invisible && layer == nil { return }
        let wasGrouped = rasterOwner != nil
        if wasGrouped {
            rasterOwner = nil
            dirty = true
        }
        let surface = layer ?? CALayer()
        if surface.superlayer !== parent { parent.insertSublayer(surface, at: index) }
        if layer == nil {
            layer = surface
            if !wasGrouped { didEnterHierarchy() }
        }
        if surface.isHidden != invisible { surface.isHidden = invisible }
        let absolute = CGPoint(x: origin.x + frame.minX, y: origin.y + frame.minY)
        if !invisible {
            if surface.frame != frame { surface.frame = frame }
            let value = Float(min(1, max(0, alpha)))
            if surface.opacity != value { surface.opacity = value }
            if surface.cornerRadius != cornerRadius { surface.cornerRadius = cornerRadius }
            if surface.masksToBounds != clipsToBounds { surface.masksToBounds = clipsToBounds }
            let background = backgroundColor?.cgColor
            if surface.backgroundColor != background { surface.backgroundColor = background }
            let grouped = rasterizesSubtree && canRasterize(inside: bounds)
            if grouped != isRasterized {
                job?.cancel()
                job = nil
                surface.contents = nil
                surface.contentsGravity = .resize
                isRasterized = grouped
                dirty = true
            }
            if grouped {
                for child in subnodes { child.joinRasterGroup(self) }
            }
            if dirty, frame.width > 0, frame.height > 0, frame.width.isFinite, frame.height.isFinite {
                dirty = false
                if grouped {
                    let snapshot = NodeDrawing(self, scale: host.displayScale, root: true)
                    draw({ context, _, cancelled in
                        snapshot.paint(in: context, cancelled: cancelled)
                    }, on: surface, in: host)
                } else {
                    display(on: surface, in: host)
                }
            }
            if grouped { return }
        }
        if let bridge = self as? ViewNode {
            bridge.placeView(at: absolute, hidden: invisible, opacity: opacity * alpha)
        }
        var nextIndex: UInt32 = 0
        for child in subnodes {
            child.commit(to: surface, origin: absolute, hidden: invisible, opacity: opacity * alpha,
                         index: nextIndex, parentMoved: propagate)
            if child.layer != nil { nextIndex += 1 }
        }
    }

    func display(on layer: CALayer, in host: NodeView) {}

    fileprivate func draw(_ drawing: AsyncCanvas.Drawing?, on layer: CALayer, in host: NodeView) {
        guard let draw = drawing else { layer.contents = nil; return }
        job = AsyncCanvas.schedule(in: host.renderingView, size: frame.size,
                                   prefetch: host.rangeState == .display, drawing: draw) { [weak self, weak layer] image, scale in
            guard let self, let layer, self.host != nil, self.layer === layer else { return }
            self.job = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.contentsScale = scale
            layer.contents = image
            CATransaction.commit()
        }
    }

    func action(at point: CGPoint) -> Node? {
        guard !isHidden, alpha > 0, bounds.contains(point) else { return nil }
        for child in subnodes.reversed() {
            let local = CGPoint(x: point.x - child.frame.minX, y: point.y - child.frame.minY)
            if let result = child.action(at: local) { return result }
        }
        return onPress == nil ? nil : self
    }
}

open class DisplayNode: Node {
    public typealias Drawing = AsyncCanvas.Drawing
    open func makeDrawing() -> Drawing? { nil }

    override func display(on layer: CALayer, in host: NodeView) {
        draw(makeDrawing(), on: layer, in: host)
    }
}

/// Root for a reusable ListView row. Override prepareForReuse() to cancel model work.
open class CellNode: Node {
    public var isHovered = false {
        didSet { if oldValue != isHovered { didChangeHover() } }
    }
    open func didChangeHover() {}
    public var isSelected = false {
        didSet { if oldValue != isSelected { didChangeSelection() } }
    }
    open func didChangeSelection() {}
    public var rangeState: NodeRangeState { host?.rangeState ?? .inactive }
    open func didChangeRange(from previous: NodeRangeState) {}
    public private(set) var reuseGeneration: UInt64 = 0
    internal func beginReuse() {
        reuseGeneration &+= 1
        isSelected = false
        isHovered = false
    }
}
