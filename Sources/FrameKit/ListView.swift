import AppKit

open class ScrollView: NSScrollView {
    public enum Axis { case horizontal, vertical, both }

    public override init(frame: NSRect) {
        super.init(frame: frame)
    }

    public init(_ content: NSView, axis: Axis = .vertical) {
        super.init(frame: .zero)
        drawsBackground = false
        autohidesScrollers = true
        hasVerticalScroller = axis != .horizontal
        hasHorizontalScroller = axis != .vertical
        documentView = content
    }

    required public init?(coder: NSCoder) { super.init(coder: coder) }
}

/// A single-selection list. IDs must be stable and unique within each snapshot.
public final class ListView<Model: Identifiable & Equatable, Cell: NSView>: ScrollView,
    NSTableViewDataSource, NSTableViewDelegate {
    public typealias Anchor = ListScrollAnchor<Model.ID>
    public typealias Height = (Model, CGFloat) -> CGFloat
    public var onSelection: ((Model.ID?) -> Void)?
    public var selection: Model.ID? {
        let row = table.selectedRow
        return models.indices.contains(row) ? models[row].id : nil
    }
    public private(set) var models: [Model] = []
    public var visibleRows: Range<Int> {
        let range = table.rows(in: table.visibleRect)
        guard range.location != NSNotFound, range.location < models.count else { return 0..<0 }
        return range.location..<min(models.count, NSMaxRange(range))
    }
    public var rowHeight: CGFloat {
        get { table.rowHeight }
        set {
            let value = Self.validHeight(newValue)
            guard value != table.rowHeight else { return }
            preserving(.top) {
                table.rowHeight = value
                table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: models.indices))
            }
        }
    }

    private enum Renderer {
        case cell(() -> Cell, (Cell, Model) -> Void)
        case row((Model) -> ListItem<Model>)
    }

    private let table = NSTableView()
    private let reuseID = NSUserInterfaceItemIdentifier("FrameKit.ListView")
    private let renderer: Renderer
    private let measure: Height?
    private var heights: [Model.ID: CGFloat] = [:]
    private var measuredWidth: CGFloat = 0
    private var updating = false

    public convenience init(rowHeight: CGFloat, make: @escaping () -> Cell, bind: @escaping (Cell, Model) -> Void) {
        self.init(rowHeight: rowHeight, height: nil, renderer: .cell(make, bind))
    }

    public convenience init(height: @escaping Height, make: @escaping () -> Cell,
                            bind: @escaping (Cell, Model) -> Void) {
        self.init(rowHeight: 24, height: height, renderer: .cell(make, bind))
    }

    public convenience init(rowHeight: CGFloat = 24, height: Height? = nil,
                            row: @escaping (Model) -> ListItem<Model>) where Cell == ListRow {
        self.init(rowHeight: rowHeight, height: height, renderer: .row(row))
    }

    private init(rowHeight: CGFloat, height: Height?, renderer: Renderer) {
        self.renderer = renderer
        measure = height
        super.init(table)
        table.headerView = nil
        table.style = .plain
        table.intercellSpacing = .zero
        table.rowHeight = Self.validHeight(rowHeight)
        table.usesAutomaticRowHeights = false
        table.backgroundColor = .clear
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: reuseID)
        column.minWidth = 0
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.delegate = self
        table.dataSource = self
    }

    @available(*, unavailable)
    required public init?(coder: NSCoder) { nil }

    public func select(_ id: Model.ID?) {
        guard id != selection else { return }
        if let id, let index = index(of: id) {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
    }

    private func index(of id: Model.ID) -> Int? {
        models.firstIndex { $0.id == id }
    }

    public func apply(_ newModels: [Model]) {
        apply(newModels, anchor: .top)
    }

    public func apply(_ newModels: [Model], anchor: Anchor = .top,
                      animation: NSTableView.AnimationOptions = []) {
        guard models != newModels else { return }
        commit(ListTransition(from: models, to: newModels), anchor: anchor, animation: animation)
    }

    /// A transition prepared against an outdated snapshot is re-diffed before touching AppKit.
    public func apply(_ transition: ListTransition<Model>, anchor: Anchor = .top,
                      animation: NSTableView.AnimationOptions = []) {
        if models == transition.source {
            commit(transition, anchor: anchor, animation: animation)
        } else {
            apply(transition.models, anchor: anchor, animation: animation)
        }
    }

    private func commit(_ change: ListTransition<Model>, anchor: Anchor, animation: NSTableView.AnimationOptions) {
        let structural = !change.removed.isEmpty || !change.inserted.isEmpty
        guard structural || !change.updated.isEmpty else { return }
        let initial = models.isEmpty
        if measure != nil {
            if initial { measuredWidth = contentSize.width }
            for i in change.removed { heights[models[i].id] = nil }
            for i in change.updated { heights[change.models[i].id] = nil }
        }
        preserving(structural || measure != nil ? anchor : .none, removed: change.removed, animated: !animation.isEmpty) {
            models = change.models
            if (initial || models.isEmpty) && animation.isEmpty {
                table.reloadData()
                return
            }
            if structural {
                table.beginUpdates()
                if !change.removed.isEmpty { table.removeRows(at: change.removed, withAnimation: animation) }
                if !change.inserted.isEmpty { table.insertRows(at: change.inserted, withAnimation: animation) }
                table.endUpdates()
            }
            if !change.updated.isEmpty {
                if measure != nil { table.noteHeightOfRows(withIndexesChanged: change.updated) }
                refresh(change.updated, animation: animation)
            }
        }
    }

    private func refresh(_ rows: IndexSet, animation: NSTableView.AnimationOptions) {
        guard case let .row(describe) = renderer else {
            table.reloadData(forRowIndexes: rows, columnIndexes: IndexSet(integer: 0))
            return
        }
        // Column reloads leave NSTableRowView in place. Rebind the available rows
        // directly, replacing only those whose reuse type changed.
        var replacements = IndexSet()
        table.enumerateAvailableRowViews { [self] view, index in
            guard models.indices.contains(index), rows.contains(index), let row = view as? ListRow else { return }
            let model = models[index]
            let item = describe(model)
            if row.identifier == item.identifier {
                item.bind(row, model)
            } else {
                replacements.insert(index)
            }
        }
        guard !replacements.isEmpty else { return }
        table.beginUpdates()
        table.removeRows(at: replacements, withAnimation: animation)
        table.insertRows(at: replacements, withAnimation: animation)
        table.endUpdates()
    }

    /// Refresh only affected heights when external measurements (e.g. images) change.
    public func invalidateHeights(at rows: IndexSet? = nil, anchor: Anchor = .top, animated: Bool = false) {
        guard measure != nil, !models.isEmpty else { return }
        let all = IndexSet(integersIn: models.indices)
        let affected = rows?.intersection(all) ?? all
        guard !affected.isEmpty else { return }
        preserving(anchor, animated: animated) {
            if rows == nil { heights.removeAll(keepingCapacity: true) }
            else { for i in affected { heights[models[i].id] = nil } }
            table.noteHeightOfRows(withIndexesChanged: affected)
        }
    }

    public override func layout() {
        super.layout()
        if measure != nil, !updating, contentSize.width > 0, measuredWidth != contentSize.width {
            measuredWidth = contentSize.width
            invalidateHeights()
        }
        schedulePrefetch()
    }

    private static func validHeight(_ value: CGFloat) -> CGFloat {
        value.isFinite ? max(1, value) : 1
    }

    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard let measure, models.indices.contains(row) else { return tableView.rowHeight }
        let model = models[row]
        let id = model.id
        if let cached = heights[id] { return cached }
        let h = Self.validHeight(measure(model, measuredWidth))
        heights[id] = h
        return h
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { models.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard case let .cell(make, bind) = renderer, models.indices.contains(row) else { return nil }
        let cell = tableView.makeView(withIdentifier: reuseID, owner: nil) as? Cell ?? make()
        cell.identifier = reuseID
        bind(cell, models[row])
        return cell
    }

    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        guard case let .row(describe) = renderer, models.indices.contains(row) else { return nil }
        let model = models[row]
        let item = describe(model)
        let view = tableView.makeView(withIdentifier: item.identifier, owner: nil) as? ListRow ?? item.make()
        view.identifier = item.identifier
        item.bind(view, model)
        return view
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        if !updating { onSelection?(selection) }
    }

    // MARK: - Scrolling

    @discardableResult
    public func scroll(to id: Model.ID, position: ListScrollPosition = .nearest,
                       offset: CGFloat = 0, animated: Bool = false) -> Bool {
        guard let row = index(of: id) else { return false }
        let rect = table.rect(ofRow: row)
        let viewport = table.visibleRect
        let y: CGFloat
        switch position {
        case .top: y = rect.minY
        case .center: y = rect.midY - viewport.height / 2
        case .bottom: y = rect.maxY - viewport.height
        case .nearest:
            if rect.minY < viewport.minY { y = rect.minY }
            else if rect.maxY > viewport.maxY { y = rect.maxY - viewport.height }
            else { return true }
        }
        scrollToY(y + offset, animated: animated)
        return true
    }

    private func scrollToY(_ y: CGFloat, animated: Bool = false) {
        let maxY = max(0, table.bounds.height - contentSize.height)
        let target = CGPoint(x: contentView.bounds.minX, y: min(maxY, max(0, y)))
        guard target != contentView.bounds.origin else { return }
        if animated { contentView.animator().setBoundsOrigin(target) }
        else { table.scroll(target) }
    }

    private enum SavedPosition {
        case end
        case row(Model.ID, Int, CGFloat, Bool)
    }

    private func capture(_ anchor: Anchor, removed: IndexSet) -> SavedPosition? {
        let viewport = table.visibleRect
        let bottom: Bool
        let index: Int
        switch anchor {
        case .none: return nil
        case .item(let id):
            guard let i = self.index(of: id) else { return nil }
            index = i
            bottom = false
        case .bottom:
            let rows = visibleRows
            guard let last = rows.last else { return nil }
            index = rows.last { !removed.contains($0) } ?? last
            bottom = true
        case .top, .bottomIfAtEnd:
            if case .bottomIfAtEnd(let tolerance) = anchor,
               table.bounds.height - viewport.maxY <= tolerance { return .end }
            let rows = visibleRows
            guard let first = rows.first else { return nil }
            index = rows.first { !removed.contains($0) } ?? first
            bottom = false
        }
        let rect = table.rect(ofRow: index)
        let offset = bottom ? rect.maxY - viewport.maxY : rect.minY - viewport.minY
        return .row(models[index].id, index, offset, bottom)
    }

    private func restore(_ position: SavedPosition?, countDelta: Int) {
        guard let position, !models.isEmpty else { return }
        switch position {
        case .end: scrollToY(table.bounds.height)
        case let .row(id, oldIndex, offset, bottom):
            // Appends and prepends are common enough to avoid a linear ID search.
            let shifted = oldIndex + countDelta
            let row: Int
            if models.indices.contains(oldIndex), models[oldIndex].id == id { row = oldIndex }
            else if models.indices.contains(shifted), models[shifted].id == id { row = shifted }
            else { row = index(of: id) ?? min(oldIndex, models.count - 1) }
            let rect = table.rect(ofRow: row)
            scrollToY((bottom ? rect.maxY - contentSize.height : rect.minY) - offset)
        }
    }

    private func preserving(_ anchor: Anchor, removed: IndexSet = [], animated: Bool = false,
                            _ mutation: () -> Void) {
        let count = models.count
        let position = capture(anchor, removed: removed)
        let selected = selection
        updating = true
        NSAnimationContext.runAnimationGroup { context in
            if !animated { context.duration = 0 }
            mutation()
            select(selected)
            restore(position, countDelta: models.count - count)
        }
        updating = false
        schedulePrefetch()
    }

    // MARK: - Paging

    /// Called on the main actor once per edge entry or boundary ID change.
    public var onPrefetch: ((ListEdge) -> Void)? {
        didSet { resetPrefetch() }
    }
    public var prefetchRows: Int = 8 {
        didSet { schedulePrefetch() }
    }
    private var requested: [ListEdge: Model.ID] = [:]
    private var prefetchScheduled = false

    public func resetPrefetch(_ edge: ListEdge? = nil) {
        if let edge { requested[edge] = nil } else { requested.removeAll() }
        schedulePrefetch()
    }

    public override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        schedulePrefetch()
    }

    private func schedulePrefetch() {
        guard onPrefetch != nil, !updating, !prefetchScheduled else { return }
        prefetchScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            prefetchScheduled = false
            checkEdge(.top)
            checkEdge(.bottom)
        }
    }

    private func checkEdge(_ edge: ListEdge) {
        guard let onPrefetch else { return }
        let range = visibleRows
        let distance = edge == .top ? range.lowerBound : models.count - range.upperBound
        guard !range.isEmpty, distance <= prefetchRows else {
            requested[edge] = nil
            return
        }
        let id = models[edge == .top ? 0 : models.count - 1].id
        guard requested[edge] != id else { return }
        requested[edge] = id
        onPrefetch(edge)
    }
}
