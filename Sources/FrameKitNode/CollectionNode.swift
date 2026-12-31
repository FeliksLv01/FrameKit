import AppKit
import FrameKit

private final class CollectionDocument: NSCollectionView {
    var pointerChanged: ((NSPoint?) -> Void)?
    override func mouseMoved(with event: NSEvent) { pointerChanged?(event.locationInWindow) }
    override func mouseEntered(with event: NSEvent) { pointerChanged?(event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { pointerChanged?(nil) }
}

private final class HostItem: NSCollectionViewItem {
    override func loadView() { view = NSView(frame: .zero) }

    func show(_ host: NodeView) {
        guard host.superview !== view else { return }
        for old in view.subviews { old.removeFromSuperview() }
        host.removeFromSuperview()
        host.frame.origin = .zero
        view.addSubview(host)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        for child in view.subviews { child.removeFromSuperview() }
    }
}

@MainActor
public final class CollectionBatchContext {
    private var completion: ((Bool) -> Void)?
    init(_ completion: @escaping (Bool) -> Void) { self.completion = completion }

    fileprivate func cancel() { completion = nil }

    public func complete(hasMore: Bool = true) {
        let finish = completion
        completion = nil
        finish?(hasMore)
    }
}

private final class Submission: Sendable {}

/// A sectioned, asynchronous collection backed by an AppKit collection view.
public final class CollectionNode<Model: Identifiable & Equatable & Sendable>: ScrollView,
    NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout where Model.ID: Sendable {
    public typealias ID = Model.ID
    public typealias Section = CollectionSection<Model>
    public typealias Anchor = ListScrollAnchor<ID>
    public typealias Factory = @Sendable (Model, CGSize) -> CollectionCell
    public let collectionView: NSCollectionView
    public let ranges: CollectionRangeController<ID>
    public let axis: CollectionAxis
    public let inverted: Bool
    public var sections: [Section] { snapshot.sections }
    public var visibleIDs: [ID] { ranges.visibleIDs }
    public var isProcessingUpdates: Bool { submission != nil || committing }
    public var onVisibleItemsChanged: (([ID]) -> Void)?
    public var onSelectionChanged: ((Set<ID>) -> Void)?
    public var supplementaryView: ((NSCollectionView, NSCollectionView.SupplementaryElementKind, IndexPath) -> NSView)?
    public var onBatchFetch: ((ListEdge, CollectionBatchContext) -> Void)? {
        didSet { resetBatchFetching() }
    }
    public var leadingScreensForBatching: CGFloat = 1 { didSet { scheduleRanges() } }
    public private(set) var selectedIDs: Set<ID> = []
    public var allowsSelection: Bool {
        get { collectionView.isSelectable }
        set { collectionView.isSelectable = newValue; if !newValue { select([]) } }
    }
    public var allowsMultipleSelection: Bool {
        get { collectionView.allowsMultipleSelection }
        set { collectionView.allowsMultipleSelection = newValue }
    }

    private let factory: @Sendable (Model, CGSize, CGFloat) -> CollectionCell
    private let layoutEngine: NSCollectionViewLayout
    private let worker = DispatchQueue(label: "FrameKit.CollectionNode.prepare", qos: .userInitiated)
    private let hostIdentifier = NSUserInterfaceItemIdentifier("FrameKit.CollectionNode.item")
    private var submission: Submission?
    private var pendingCompletion: ((Bool) -> Void)?
    private var waiting: [() -> Void] = []
    private var requested: [Section] = []
    private var invalidated: Set<ID> = []
    private var requestedSize = CGSize.zero
    private var requestedScale: CGFloat = 0
    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1 }
    private var requestedAnchor: Anchor = .top
    private var committing = false
    private var scheduled = false
    private var expiryScheduled = false
    private weak var hovered: CellNode?
    private var notifyingSelection = true
    public var canSelect: ((Model) -> Bool)?
    public var tracksHover = false {
        didSet {
            guard tracksHover != oldValue else { return }
            if tracksHover { collectionView.addTrackingArea(hoverArea) }
            else { collectionView.removeTrackingArea(hoverArea); updateHover(nil) }
        }
    }
    private lazy var hoverArea = NSTrackingArea(rect: .zero,
        options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited, .mouseMoved],
        owner: collectionView, userInfo: nil)

    private func updateHover(_ point: NSPoint?) {
        var next: CellNode?
        if let point, window?.isKeyWindow == true {
            let local = collectionView.convert(point, from: nil)
            if viewport.contains(local), let path = collectionView.indexPathForItem(at: local),
               let model = snapshot.model(at: path), canSelect?(model) != false {
                next = node(for: model.id)
            }
        }
        if hovered !== next { hovered?.isHovered = false; hovered = next }
        if let next, !next.isHovered { next.isHovered = true }
    }
    private var pressureSource: DispatchSourceMemoryPressure?
    private var snapshot = CollectionSnapshot<Model>()
    private var fetching: [ListEdge: CollectionBatchContext] = [:]
    private var exhausted: Set<ListEdge> = []
    private var boundaries: [ListEdge: ID] = [:]
    private var horizontal: Bool { axis == .horizontal }
    private var viewport: CGRect { contentView.bounds }
    private var availableSize: CGSize {
        CGSize(width: max(1, viewport.width), height: max(1, viewport.height))
    }

    public convenience init(axis: CollectionAxis = .vertical, inverted: Bool = false, layout: NSCollectionViewLayout? = nil,
                            tuning: CollectionRange = CollectionRange(), prepare: @escaping Factory) {
        self.init(axis: axis, inverted: inverted, layout: layout, tuning: tuning) { model, viewport, _ in prepare(model, viewport) }
    }

    public init(axis: CollectionAxis = .vertical, inverted: Bool = false, layout: NSCollectionViewLayout? = nil,
                tuning: CollectionRange = CollectionRange(),
                prepare: @escaping @Sendable (Model, CGSize, CGFloat) -> CollectionCell) {
        precondition(!inverted || layout == nil, "A custom layout controls its own ordering")
        self.inverted = inverted
        self.axis = axis
        self.factory = prepare
        ranges = CollectionRangeController(tuning)
        layoutEngine = layout ?? LinearNodeLayout()
        let view = CollectionDocument(frame: .zero)
        collectionView = view
        super.init(view, axis: axis == .vertical ? .vertical : .horizontal)
        (layoutEngine as? LinearNodeLayout)?.horizontal = horizontal
        view.pointerChanged = { [weak self] in self?.updateHover($0) }
        view.collectionViewLayout = layoutEngine
        view.backgroundColors = [.clear]
        view.register(HostItem.self, forItemWithIdentifier: hostIdentifier)
        view.dataSource = self
        view.delegate = self
        view.isSelectable = true
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in self?.ranges.trim() }
        source.activate()
        pressureSource = source
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { nil }

    public func indexPath(for id: ID) -> IndexPath? { snapshot.paths[id] }
    public func model(at path: IndexPath) -> Model? { snapshot.model(at: path) }
    public func node(for id: ID) -> CellNode? { ranges.host(for: id)?.root as? CellNode }
    public func frame(for id: ID) -> CGRect? {
        guard let path = snapshot.paths[id] else { return nil }
        return layoutEngine.layoutAttributesForItem(at: path)?.frame
    }

    public func apply(_ models: [Model], anchor: Anchor = .top, completion: ((Bool) -> Void)? = nil) {
        apply(sections: [Section(id: "main", items: models)], anchor: anchor, completion: completion)
    }

    public func apply(sections: [Section], anchor: Anchor = .top, completion: ((Bool) -> Void)? = nil) {
        let previous = pendingCompletion
        pendingCompletion = completion
        requested = sections
        requestedAnchor = anchor
        submit()
        previous?(false)
    }

    /// Mutate the latest requested snapshot, including changes still being prepared.
    public func performBatchUpdates(anchor: Anchor = .top, _ update: (inout [Section]) -> Void,
                                    completion: ((Bool) -> Void)? = nil) {
        var next = requested
        update(&next)
        apply(sections: next, anchor: anchor, completion: completion)
    }

    /// Immediately discard content and pending work, for example when closing a document.
    public func clear() {
        let previous = pendingCompletion
        pendingCompletion = nil
        submission = nil
        requested.removeAll()
        invalidated.removeAll()
        resetBatchFetching()
        let callbacks = waiting
        waiting.removeAll()
        let wasVisible = !visibleIDs.isEmpty
        ranges.reset()
        commit(CollectionSnapshot(), changes: CollectionChanges(), anchor: .none)
        if wasVisible { onVisibleItemsChanged?([]) }
        previous?(false)
        for callback in callbacks { callback() }
    }

    public func reload(_ ids: Set<ID>, anchor: Anchor = .top) {
        invalidated.formUnion(ids)
        requestedAnchor = anchor
        submit()
    }

    public func whenReady(_ action: @escaping () -> Void) {
        if isProcessingUpdates { waiting.append(action) } else { action() }
    }

    private func submit() {
        let ticket = Submission()
        submission = ticket
        requestedSize = availableSize
        let size = requestedSize
        requestedScale = scale
        let backingScale = requestedScale
        worker.async { [weak self, weak ticket, snapshot, requested, factory, invalidated, horizontal, inverted] in
            guard ticket != nil else { return }
            let result = snapshot.preparing(requested, viewport: size, scale: backingScale, horizontal: horizontal, inverted: inverted,
                                            invalidated: invalidated, factory: factory, cancelled: { ticket == nil })
            guard let result else { return }
            DispatchQueue.main.async { [weak self, weak ticket] in
                guard let self, let ticket, self.submission === ticket else { return }
                if self.availableSize != size || self.scale != backingScale { self.submit(); return }
                self.submission = nil
                self.invalidated.removeAll()
                let completion = self.pendingCompletion
                self.pendingCompletion = nil
                self.commit(result.0, changes: result.1, anchor: self.requestedAnchor)
                completion?(true)
                if !self.isProcessingUpdates {
                    let callbacks = self.waiting
                    self.waiting = []
                    for callback in callbacks { callback() }
                }
            }
        }
    }

    private func commit(_ next: CollectionSnapshot<Model>, changes: CollectionChanges, anchor: Anchor) {
        committing = true
        let position = capture(anchor, surviving: next.paths)
        let initial = snapshot.paths.isEmpty || next.paths.isEmpty
        let oldSelection = selectedIDs
        let linear = layoutEngine as? LinearNodeLayout
        let install = { [self] in
            snapshot = next
            linear?.geometry = next.geometry
            if let linear, initial || changes.structural || changes.resized { linear.target = destination(position) }
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            if initial {
                install()
                collectionView.reloadData()
                layoutEngine.invalidateLayout()
            } else if changes.structural {
                collectionView.performBatchUpdates {
                    install()
                    if !changes.removeItems.isEmpty { collectionView.deleteItems(at: changes.removeItems) }
                    if !changes.removeSections.isEmpty { collectionView.deleteSections(changes.removeSections) }
                    if !changes.insertSections.isEmpty { collectionView.insertSections(changes.insertSections) }
                    if !changes.insertItems.isEmpty { collectionView.insertItems(at: changes.insertItems) }
                    layoutEngine.invalidateLayout()
                }
            } else {
                install()
                if changes.resized { layoutEngine.invalidateLayout() }
            }
            if initial || changes.structural || changes.resized {
                // A change in document coordinates can move the viewport without any scrolling.
                ranges.resetPrediction()
                collectionView.layoutSubtreeIfNeeded()
                if let point = destination(position) { move(to: point) }
                linear?.target = nil
            }
        }
        selectedIDs = oldSelection.filter { next.paths[$0] != nil }
        collectionView.selectionIndexPaths = Set(selectedIDs.compactMap { next.paths[$0] })
        committing = false
        refreshRanges()
        if oldSelection != selectedIDs { onSelectionChanged?(selectedIDs) }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        // NSScrollView can reset the clip origin before the new heights are available.
        let previous = contentView.bounds
        super.setFrameSize(newSize)
        if !snapshot.paths.isEmpty, previous.size != viewport.size, !committing {
            move(to: point(start(previous)))
        }
    }

    public override func layout() {
        super.layout()
        if !committing, !requested.isEmpty, availableSize != requestedSize {
            if submission == nil { requestedAnchor = .top }
            submit()
        }
        scheduleRanges()
    }

    public override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        scheduleRanges()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { refreshRanges() } else { scheduleRanges() }
    }

    public override func viewDidHide() {
        super.viewDidHide()
        refreshRanges()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        scheduleRanges()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        ranges.trim()
        scheduleRanges()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if !requested.isEmpty, requestedScale != scale { submit() }
        ranges.trim()
        scheduleRanges()
    }

    private func scheduleRanges() {
        guard !scheduled, !committing else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.scheduled else { return }
            self.refreshRanges()
        }
    }

    /// Keep at most one wake-up pending during a gesture. A trim or reset clears the deadline.
    private func schedulePredictionExpiry() {
        guard !expiryScheduled, let deadline = ranges.predictionDeadline else { return }
        expiryScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline - CACurrentMediaTime())) { [weak self] in
            guard let self else { return }
            self.expiryScheduled = false
            guard let current = self.ranges.predictionDeadline else { return }
            if current > CACurrentMediaTime() { self.schedulePredictionExpiry() }
            else { self.refreshRanges() }
        }
    }

    public func refreshRanges() {
        guard !committing else { return }
        scheduled = false
        let old = visibleIDs
        guard window != nil, !isHiddenOrHasHiddenAncestor, !viewport.isEmpty else {
            ranges.reset()
            if !old.isEmpty { onVisibleItemsChanged?([]) }
            return
        }
        ranges.update(in: collectionView, viewport: viewport, horizontal: horizontal) { rect in
            elements(in: rect)
        }
        schedulePredictionExpiry()
        ranges.forEachHost { id, host in
            let selected = selectedIDs.contains(id)
            if let cell = host.root as? CellNode, cell.isSelected != selected { cell.isSelected = selected }
            if host.rangeState == .visible, let path = snapshot.paths[id] {
                (collectionView.item(at: path) as? HostItem)?.show(host)
            } else if host.superview != nil {
                host.removeFromSuperview()
            }
        }
        if tracksHover { updateHover(window?.mouseLocationOutsideOfEventStream) }
        if old != visibleIDs { onVisibleItemsChanged?(visibleIDs) }
        checkEdges()
    }

    private func elements(in rect: CGRect) -> [CollectionRangeController<ID>.Element] {
        layoutEngine.layoutAttributesForElements(in: rect).compactMap { attribute in
            guard attribute.representedElementCategory == .item, let path = attribute.indexPath,
                  let id = snapshot.model(at: path)?.id, let cell = snapshot.cells[id] else { return nil }
            return .init(id: id, frame: attribute.frame, cell: cell)
        }
    }

    public func numberOfSections(in collectionView: NSCollectionView) -> Int { snapshot.sections.count }
    public func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        snapshot.sections[section].items.count
    }
    public func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: hostIdentifier, for: path) as! HostItem
        if let id = snapshot.model(at: path)?.id, let cell = snapshot.cells[id],
           let frame = layoutEngine.layoutAttributesForItem(at: path)?.frame, frame.intersects(viewport) {
            let host = ranges.install(.init(id: id, frame: frame, cell: cell), state: .visible, in: collectionView)
            (host.root as? CellNode)?.isSelected = selectedIDs.contains(id)
            item.show(host)
        }
        return item
    }

    public func collectionView(_ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem,
                               forRepresentedObjectAt indexPath: IndexPath) {
        scheduleRanges()
    }

    public func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout,
                               sizeForItemAt path: IndexPath) -> NSSize {
        guard let id = snapshot.model(at: path)?.id else { return .zero }
        return snapshot.cells[id]?.size ?? .zero
    }

    public func collectionView(_ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
                               at path: IndexPath) -> NSView {
        supplementaryView?(collectionView, kind, path) ?? NSView()
    }

    public func collectionView(_ collectionView: NSCollectionView, shouldSelectItemsAt indexPaths: Set<IndexPath>) -> Set<IndexPath> {
        guard let canSelect else { return indexPaths }
        return indexPaths.filter { snapshot.model(at: $0).map(canSelect) == true }
    }

    public func select(_ ids: Set<ID>, notify: Bool = true) {
        let previous = notifyingSelection
        notifyingSelection = notify
        defer { notifyingSelection = previous }
        let paths = ids.compactMap { snapshot.paths[$0] }.sorted()
        collectionView.selectionIndexPaths = allowsSelection ? Set(paths.prefix(allowsMultipleSelection ? paths.count : 1)) : []
        selectionChanged()
    }

    private func selectionChanged() {
        guard !committing else { return }
        let new = Set(collectionView.selectionIndexPaths.compactMap { snapshot.model(at: $0)?.id })
        guard new != selectedIDs else { return }
        for id in new.symmetricDifference(selectedIDs) { node(for: id)?.isSelected = new.contains(id) }
        selectedIDs = new
        if notifyingSelection { onSelectionChanged?(new) }
    }

    public func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        selectionChanged()
    }

    public func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        selectionChanged()
    }
}

extension CollectionNode {
    private enum Position {
        case item(ID, CGFloat, Bool)
        case end
    }

    private func start(_ rect: CGRect) -> CGFloat { horizontal ? rect.minX : rect.minY }
    private func end(_ rect: CGRect) -> CGFloat { horizontal ? rect.maxX : rect.maxY }
    private var length: CGFloat { horizontal ? viewport.width : viewport.height }
    private var extent: CGFloat {
        let size = layoutEngine.collectionViewContentSize
        return horizontal ? size.width : size.height
    }

    private func capture(_ anchor: Anchor, surviving: [ID: IndexPath]) -> Position? {
        if case .none = anchor { return nil }
        if case .bottomIfAtEnd(let tolerance) = anchor,
           snapshot.paths.isEmpty || extent - end(viewport) <= tolerance { return .end }
        if case .item(let id) = anchor, surviving[id] != nil, let rect = frame(for: id) {
            return .item(id, start(rect) - start(viewport), false)
        }
        let bottom: Bool
        if case .bottom = anchor { bottom = true } else { bottom = false }
        let visible = elements(in: viewport).filter { surviving[$0.id] != nil }
        if bottom, let item = visible.max(by: { end($0.frame) < end($1.frame) }) {
            return .item(item.id, end(item.frame) - end(viewport), true)
        }
        if let item = visible.min(by: { start($0.frame) < start($1.frame) }) {
            return .item(item.id, start(item.frame) - start(viewport), false)
        }
        return nil
    }

    private func destination(_ position: Position?) -> CGPoint? {
        switch position {
        case .none: return nil
        case .end: return point(extent - length)
        case let .item(id, offset, bottom):
            guard let rect = frame(for: id) else { return nil }
            return point((bottom ? end(rect) - length : start(rect)) - offset)
        }
    }

    private func point(_ offset: CGFloat) -> CGPoint {
        let value = min(max(0, extent - length), max(0, offset))
        return horizontal ? CGPoint(x: value, y: viewport.minY) : CGPoint(x: viewport.minX, y: value)
    }

    private func move(to origin: CGPoint) {
        guard origin != viewport.origin else { return }
        contentView.scroll(to: origin)
        reflectScrolledClipView(contentView)
    }

    @discardableResult
    public func scroll(to id: ID, position: ListScrollPosition = .nearest, offset: CGFloat = 0) -> Bool {
        guard let frame = frame(for: id) else { return false }
        let value: CGFloat
        switch position {
        case .top: value = start(frame)
        case .center: value = (start(frame) + end(frame) - length) / 2
        case .bottom: value = end(frame) - length
        case .nearest:
            if start(frame) < start(viewport) { value = start(frame) }
            else if end(frame) > end(viewport) { value = end(frame) - length }
            else { return true }
        }
        ranges.resetPrediction()
        move(to: point(value - offset))
        refreshRanges()
        return true
    }

    public func resetBatchFetching(_ edge: ListEdge? = nil) {
        for side in edge.map({ [$0] }) ?? [.top, .bottom] {
            fetching[side]?.cancel()
            fetching[side] = nil
            boundaries[side] = nil
            exhausted.remove(side)
        }
        scheduleRanges()
    }

    private func checkEdges() {
        guard let onBatchFetch, !visibleIDs.isEmpty, submission == nil else { return }
        for edge in [ListEdge.top, .bottom] {
            let distance = edge == .top ? start(viewport) : extent - end(viewport)
            if distance > length * max(0, leadingScreensForBatching) {
                boundaries[edge] = nil
                continue
            }
            let path = edge == .top ? snapshot.geometry.order.first : snapshot.geometry.order.last
            guard let path, let id = snapshot.model(at: path)?.id, boundaries[edge] != id,
                  fetching[edge] == nil, !exhausted.contains(edge) else { continue }
            boundaries[edge] = id
            let context = CollectionBatchContext { [weak self] hasMore in
                guard let self else { return }
                self.fetching[edge] = nil
                if !hasMore { self.exhausted.insert(edge) }
                self.scheduleRanges()
            }
            fetching[edge] = context
            onBatchFetch(edge, context)
        }
    }
}
