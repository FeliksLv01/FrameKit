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

/// A fixed-height, single-selection table. Row identities must be unique.
public final class ListView<Model: Identifiable & Equatable, Cell: NSView>: ScrollView,
    NSTableViewDataSource, NSTableViewDelegate {
    public var onSelection: ((Model.ID?) -> Void)?
    public var selection: Model.ID? {
        let row = table.selectedRow
        return models.indices.contains(row) ? models[row].id : nil
    }
    private let table = NSTableView()
    private let reuseID = NSUserInterfaceItemIdentifier("FrameKit.ListView")
    private let make: () -> Cell
    private let bind: (Cell, Model) -> Void
    private var models: [Model] = []
    private var updating = false

    public init(rowHeight: CGFloat, make: @escaping () -> Cell, bind: @escaping (Cell, Model) -> Void) {
        self.make = make
        self.bind = bind
        super.init(table)
        table.headerView = nil
        table.style = .plain
        table.intercellSpacing = .zero
        table.rowHeight = max(1, rowHeight)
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
        if let id, let index = models.firstIndex(where: { $0.id == id }) {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
    }

    /// Keep the top visible model and scroll offset when items are prepended.
    public func apply(_ newModels: [Model]) {
        guard models != newModels else { return }
        let selected = selection
        let origin = contentView.bounds.origin
        let row = table.row(at: origin)
        let anchor = models.indices.contains(row) ? models[row].id : nil
        let inset = anchor == nil ? 0 : origin.y - table.rect(ofRow: row).minY
        updating = true
        defer { updating = false }
        let old = models
        models = newModels
        if old.elementsEqual(newModels, by: { $0.id == $1.id }) {
            let changed = IndexSet(old.indices.filter { old[$0] != newModels[$0] })
            table.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integer: 0))
        } else {
            table.reloadData()
            if let anchor, let index = models.firstIndex(where: { $0.id == anchor }) {
                table.scroll(CGPoint(x: origin.x, y: table.rect(ofRow: index).minY + inset))
            }
        }
        select(selected)
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { models.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard models.indices.contains(row) else { return nil }
        let cell = tableView.makeView(withIdentifier: reuseID, owner: nil) as? Cell ?? make()
        cell.identifier = reuseID
        bind(cell, models[row])
        return cell
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        if !updating { onSelection?(selection) }
    }
}
