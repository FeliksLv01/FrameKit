import AppKit
import FrameKit
import os

public enum NodeRangeState: Sendable {
    case inactive, preload, display, visible

    var draws: Bool { self == .display || self == .visible }
}

/// A single flipped AppKit host for a tree of layers and optional native overlays.
public final class NodeView: Surface {
    private final class Request: Sendable {
        let input: NodeLayoutInput
        let claimed = OSAllocatedUnfairLock(initialState: false)
        init(_ input: NodeLayoutInput) { self.input = input }

        func claim() -> Bool {
            claimed.withLock { started in
                guard !started else { return false }
                started = true
                return true
            }
        }
    }
    private var awaitingBinding = false
    private var preparingDisplay = false
    private var displayScheduled = false
    private static let queues = (0..<2).map {
        DispatchQueue(label: "FrameKit.NodeLayout.\($0)", qos: .userInitiated)
    }
    private static let speculative = DispatchQueue(label: "FrameKit.NodeLayout.prefetch", qos: .utility)
    private static var nextLane = 0
    private weak var referenceView: NSView?
    private var environment: CanvasTarget?
    var renderingView: NSView { referenceView ?? self }
    public private(set) var rangeState: NodeRangeState = .visible
    private let queue: DispatchQueue
    private var request: Request?
    private var requiresLayout = true
    private var proposedSize: CGSize?
    private weak var pressed: Node?
    public private(set) var root: Node?
    public let engine: (any NodeLayoutEngine)?
    var displayScale: CGFloat { renderingView.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1 }
    public var onLayout: ((CGSize) -> Void)?

    public nonisolated override var isFlipped: Bool { true }

    public init(root: Node? = nil, engine: (any NodeLayoutEngine)? = nil,
                initialState: NodeRangeState = .visible) {
        rangeState = initialState
        self.engine = engine
        // IDs often advance by a fixed, even number for rows with the same structure.
        queue = Self.queues[Self.nextLane]
        Self.nextLane = (Self.nextLane + 1) % Self.queues.count
        super.init(frame: .zero)
        setRoot(root)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { nil }

    public func setRoot(_ node: Node?) {
        guard root !== node else { return }
        precondition(node?.supernode == nil && node?.host == nil, "A host requires an unattached root")
        pressed = nil
        root?.detach()
        awaitingBinding = false
        root = node
        node?.attach(to: self)
        invalidateLayout()
    }

    /// Standalone hosts can be scheduled by their container. CollectionNode manages this automatically
    /// for its cells.
    public func setRangeState(_ state: NodeRangeState) {
        let old = rangeState
        guard old != state else { return }
        rangeState = state
        if !state.draws {
            pressed = nil
            request = nil
            if old.draws {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                root?.suspendDrawing(hide: true)
                root?.clearPixels()
                CATransaction.commit()
                invalidateLayout()
            }
        } else if !old.draws {
            invalidateLayout()
        } else if state == .visible {
            if let request { enqueue(request, on: queue) }
            root?.promoteDrawing()
            needsDisplay = true
        }
        (root as? CellNode)?.didChangeRange(from: old)
    }

    func prepare(in reference: NSView, size: CGSize, state: NodeRangeState) {
        preparingDisplay = true
        defer { preparingDisplay = false }
        referenceView = reference
        if environment == nil { environment = CanvasTarget(reference, bounds: .zero, flipped: true) }
        if frame.size != size { setFrameSize(size) }
        setRangeState(state)
        if state.draws {
            layout()
            updateLayer()
        }
    }

    func requestDisplay() {
        needsDisplay = true
        guard rangeState == .display, !preparingDisplay, !displayScheduled else { return }
        displayScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.displayScheduled = false
            guard self.rangeState == .display else { return }
            self.layout()
            self.updateLayer()
        }
    }

    func invalidateLayout() {
        request = nil
        requiresLayout = true
        needsLayout = true
        requestDisplay()
    }

    public override func layout() {
        super.layout()
        guard rangeState.draws, !awaitingBinding, requiresLayout || proposedSize != bounds.size else { return }
        startLayout(immediate: false)
    }

    /// For deterministic initial display or snapshots. Normal layout runs the engine off-main.
    public func layoutNow() {
        guard rangeState.draws else { return }
        awaitingBinding = false
        startLayout(immediate: true)
    }

    private func startLayout(immediate: Bool) {
        request = nil
        requiresLayout = false
        let size = bounds.size
        proposedSize = size
        guard let root else { return }
        guard let engine else {
            root.frame = bounds
            root.place(nil)
            updateLayer()
            onLayout?(size)
            return
        }
        let input = root.layoutInput()
        let scale = displayScale
        if immediate {
            apply(engine.layout(input, size: size, scale: scale))
            return
        }
        let token = Request(input)
        request = token
        enqueue(token, on: rangeState == .display ? Self.speculative : queue)
    }

    private func enqueue(_ token: Request, on lane: DispatchQueue) {
        guard let engine, let size = proposedSize else { return }
        let scale = displayScale
        lane.async { [weak self, weak token] in
            guard let token, token.claim() else { return }
            let layout = engine.layout(token.input, size: size, scale: scale)
            DispatchQueue.main.async { [weak self, weak token] in
                guard let self, let token, self.request === token else { return }
                guard self.bounds.size == size else {
                    self.invalidateLayout()
                    return
                }
                self.apply(layout)
            }
        }
    }

    private func apply(_ result: NodeLayout) {
        request = nil
        root?.place(result)
        updateLayer()
        onLayout?(result.size)
    }

    public override func updateLayer() {
        guard rangeState.draws, !requiresLayout, request == nil, !awaitingBinding, let layer, let root else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if environment == nil { environment = CanvasTarget(renderingView, bounds: .zero, flipped: true) }
        renderingView.effectiveAppearance.performAsCurrentDrawingAppearance {
            root.commit(to: layer, origin: .zero, hidden: false, opacity: 1)
        }
        CATransaction.commit()
    }

    public override func prepareForReuse() {
        super.prepareForReuse()
        referenceView = nil
        environment = nil
        pressed = nil
        awaitingBinding = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root?.reuse()
        CATransaction.commit()
        invalidateLayout()
    }

    /// Resume normal display after a reuse pass, including when all bound values stayed equal.
    public func finishBinding() {
        guard awaitingBinding else { return }
        awaitingBinding = false
        invalidateLayout()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshEnvironment()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshEnvironment()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { referenceView = nil }
        refreshEnvironment()
    }

    /// Redraw dynamic colors and rasterized subtrees when the app palette changes
    /// without a change to the host's effective appearance.
    public func invalidateDrawing() {
        root?.suspendDrawing()
    }

    private func refreshEnvironment() {
        if environment != nil, environment == CanvasTarget(renderingView, bounds: .zero, flipped: true) { return }
        environment = nil
        invalidateDrawing()
        invalidateLayout()
    }

    private func action(for event: NSEvent) -> Node? {
        guard let root else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        return root.action(at: CGPoint(x: point.x - root.frame.minX, y: point.y - root.frame.minY))
    }

    public override func accessibilityChildren() -> [Any]? {
        guard rangeState == .visible, let root, !awaitingBinding else { return [] }
        var children: [Any] = []
        root.appendAccessibility(to: &children)
        return children
    }

    public override func mouseDown(with event: NSEvent) {
        pressed = awaitingBinding || rangeState != .visible ? nil : action(for: event)
        if pressed == nil { super.mouseDown(with: event) }
    }

    public override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        guard let pressed else { super.mouseUp(with: event); return }
        if action(for: event) === pressed {
            pressed.onPress?()
        }
    }
}

/// A native overlay. Native views stay above all layer-backed siblings.
public final class ViewNode: Node {
    private let make: @MainActor () -> NSView
    public private(set) var view: NSView?

    public init(_ make: @escaping @MainActor () -> NSView) {
        self.make = make
        super.init()
    }

    public override func didEnterHierarchy() {
        guard host?.rangeState == .visible else { return }
        let view = make()
        self.view = view
        host?.addSubview(view)
    }

    public override func didExitHierarchy() {
        view?.removeFromSuperview()
        view = nil
    }

    public override func prepareForReuse() {
        view?.prepareForReuse()
    }

    func placeView(at origin: CGPoint, hidden: Bool, opacity: CGFloat) {
        if view == nil && !hidden { didEnterHierarchy() }
        guard let view else { return }
        let rect = CGRect(origin: origin, size: frame.size)
        if view.frame != rect { view.frame = rect }
        if view.isHidden != hidden { view.isHidden = hidden }
        if view.alphaValue != opacity { view.alphaValue = opacity }
    }
}
