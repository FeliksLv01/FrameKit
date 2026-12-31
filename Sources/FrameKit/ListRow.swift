import AppKit

/// A reusable, full-width row. Override prepareForReuse() to cancel work tied to the old model.
open class ListRow: NSTableRowView {}

/// A typed factory for one kind of full-width row in a heterogeneous list.
/// Reuse is keyed by the concrete Row type and optional variant.
@MainActor
public struct ListItem<Model> {
    let identifier: NSUserInterfaceItemIdentifier
    let make: () -> ListRow
    let bind: (ListRow, Model) -> Void

    public init<Row: ListRow>(variant: String = "", make: @escaping () -> Row,
                              bind: @escaping (Row, Model) -> Void) {
        identifier = NSUserInterfaceItemIdentifier("FrameKit.\(ObjectIdentifier(Row.self)).\(variant)")
        self.make = make
        self.bind = { row, model in bind(row as! Row, model) }
    }
}
