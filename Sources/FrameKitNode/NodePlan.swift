import AppKit

/// A value tree built on the collection worker. Factories create actual UI objects only on demand.
public struct NodePlan: Sendable {
    public var style = FlexStyle()
    public var children: [NodePlan]
    fileprivate let measure: NodeLayoutInput.Measure?
    fileprivate let type: ObjectIdentifier
    fileprivate let make: @MainActor @Sendable () -> Node
    fileprivate let bind: @MainActor @Sendable (Node) -> Void

    public init<N: Node>(children: [NodePlan] = [], measure: NodeLayoutInput.Measure? = nil,
                         make: @escaping @MainActor @Sendable () -> N,
                         bind: @escaping @MainActor @Sendable (N) -> Void) {
        self.children = children
        self.measure = measure
        type = ObjectIdentifier(N.self)
        self.make = make
        self.bind = { bind($0 as! N) }
    }

    public init(_ direction: FlexDirection, spacing: CGFloat = 0, children: [NodePlan]) {
        self.init(children: children, make: { Node() }, bind: { _ in })
        style.direction = direction
        style.gap = spacing
    }

    public static func text(_ text: String, font: NSFont = .systemFont(ofSize: 13), lines: Int = 1,
                            insets: Insets = Insets(),
                            configure: @escaping @MainActor @Sendable (TextNode) -> Void = { _ in }) -> NodePlan {
        let snapshot = TextSnapshot(text: text, font: font as CTFont, limit: lines, insets: insets)
        return NodePlan(measure: { snapshot.layout(width: $0.width).size }, make: { TextNode() }) { node in
            node.font = snapshot.font as NSFont
            node.text = text
            node.numberOfLines = lines
            node.insets = insets
            configure(node)
        }
    }

    fileprivate func input() -> NodeLayoutInput {
        NodeLayoutInput(style: style, children: children.map { $0.input() }, measure: measure)
    }
}

private struct MeasuredPlan: Sendable {
    let type: ObjectIdentifier
    let frame: CGRect
    let make: @MainActor @Sendable () -> Node
    let bind: @MainActor @Sendable (Node) -> Void
    let children: [MeasuredPlan]

    init(_ plan: NodePlan, _ input: NodeLayoutInput, _ layout: NodeLayout) {
        type = plan.type
        frame = layout.frames[input.id]!
        make = plan.make
        bind = plan.bind
        children = zip(plan.children, input.children).map { MeasuredPlan($0, $1, layout) }
    }

    @MainActor func mount(in parent: Node) {
        let plans = [self]
        Self.mount(plans, in: parent)
    }

    @MainActor private static func mount(_ plans: [Self], in parent: Node) {
        let existing = parent.subnodes
        let compatible = existing.count == plans.count && zip(plans, existing).allSatisfy {
            $0.type == ObjectIdentifier(Swift.type(of: $1))
        }
        if !compatible {
            for child in existing { child.removeFromSupernode() }
        }
        for (index, plan) in plans.enumerated() {
            let node = compatible ? existing[index] : plan.make()
            if !compatible { parent.addSubnode(node) }
            node.frame = plan.frame
            plan.bind(node)
            if !plan.children.isEmpty || plan.type == ObjectIdentifier(Node.self) {
                mount(plan.children, in: node)
            }
        }
    }
}

private final class PlannedRow: CellNode {}

extension CollectionCell {
    /// Measure a complete row before the snapshot reaches AppKit. Unconstrained axes use infinity.
    public convenience init(plan: NodePlan, engine: any NodeLayoutEngine, constrainedTo size: CGSize,
                            scale: CGFloat, rasterized: Bool = false, variant: String = "") {
        let input = plan.input()
        let layout = engine.layout(input, size: size, scale: scale)
        let measured = MeasuredPlan(plan, input, layout)
        self.init(size: layout.size, variant: variant, make: { PlannedRow() }) { row in
            row.rasterizesSubtree = rasterized
            measured.mount(in: row)
        }
    }
}
