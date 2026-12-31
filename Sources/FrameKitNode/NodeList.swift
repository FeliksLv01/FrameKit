import Foundation
import FrameKit

extension ListView where Cell == NodeView {
    /// Creates one persistent root and one optional layout engine per reusable cell.
    public convenience init<Row: CellNode>(
        rowHeight: CGFloat, engine: @escaping () -> (any NodeLayoutEngine)? = { nil },
        makeNode: @escaping () -> Row, bind: @escaping (Row, Model) -> Void
    ) {
        self.init(rowHeight: rowHeight, make: {
            NodeView(root: makeNode(), engine: engine())
        }, bind: { host, model in host.bind(model, using: bind) })
    }

    /// Supply precomputed heights here to avoid measuring text while scrolling.
    public convenience init<Row: CellNode>(
        height: @escaping Height, engine: @escaping () -> (any NodeLayoutEngine)? = { nil },
        makeNode: @escaping () -> Row, bind: @escaping (Row, Model) -> Void
    ) {
        self.init(height: height, make: {
            NodeView(root: makeNode(), engine: engine())
        }, bind: { host, model in host.bind(model, using: bind) })
    }
}

private extension NodeView {
    func bind<Row: CellNode, Model>(_ model: Model, using update: (Row, Model) -> Void) {
        guard let node = root as? Row else { preconditionFailure("The row root was replaced") }
        update(node, model)
        finishBinding()
    }
}
