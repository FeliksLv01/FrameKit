import Foundation

/// Imperative configuration for a node. A group added without an argument is a plain node.
@MainActor
public struct Flex {
    public let node: Node
    init(_ node: Node) { self.node = node }

    @discardableResult public func define(_ body: (Flex) -> Void) -> Self { body(self); return self }
    @discardableResult public func addItem(_ child: Node = Node()) -> Flex {
        node.addSubnode(child)
        return child.flex
    }
    @discardableResult public func direction(_ value: FlexDirection) -> Self { node.style.direction = value; return self }
    @discardableResult public func alignItems(_ value: FlexAlignment) -> Self { node.style.alignItems = value; return self }
    @discardableResult public func alignSelf(_ value: FlexAlignment?) -> Self { node.style.alignSelf = value; return self }
    @discardableResult public func justifyContent(_ value: FlexJustification) -> Self { node.style.justifyContent = value; return self }
    @discardableResult public func wrap(_ value: Bool = true) -> Self { node.style.wrap = value; return self }
    @discardableResult public func gap(_ value: CGFloat) -> Self { node.style.gap = value; return self }
    @discardableResult public func grow(_ value: CGFloat) -> Self { node.style.grow = value; return self }
    @discardableResult public func shrink(_ value: CGFloat) -> Self { node.style.shrink = value; return self }
    @discardableResult public func width(_ value: CGFloat?) -> Self { node.style.width = value; return self }
    @discardableResult public func height(_ value: CGFloat?) -> Self { node.style.height = value; return self }
    @discardableResult public func basis(_ value: CGFloat?) -> Self { node.style.basis = value; return self }
    @discardableResult public func aspectRatio(_ value: CGFloat?) -> Self { node.style.aspectRatio = value; return self }
    @discardableResult public func minWidth(_ value: CGFloat?) -> Self { node.style.minWidth = value; return self }
    @discardableResult public func minHeight(_ value: CGFloat?) -> Self { node.style.minHeight = value; return self }
    @discardableResult public func maxWidth(_ value: CGFloat?) -> Self { node.style.maxWidth = value; return self }
    @discardableResult public func maxHeight(_ value: CGFloat?) -> Self { node.style.maxHeight = value; return self }
    @discardableResult public func size(_ value: CGFloat) -> Self { width(value).height(value) }
    @discardableResult public func padding(_ value: Insets) -> Self { node.style.padding = value; return self }
    @discardableResult public func padding(_ value: CGFloat) -> Self { padding(Insets(horizontal: value, vertical: value)) }
    @discardableResult public func margin(_ value: Insets) -> Self { node.style.margin = value; return self }
}

@resultBuilder
@MainActor
public enum NodeBuilder {
    public static func buildExpression(_ node: Node) -> [Node] { [node] }
    public static func buildExpression(_ flex: Flex) -> [Node] { [flex.node] }
    public static func buildBlock(_ children: [Node]...) -> [Node] { children.flatMap { $0 } }
    public static func buildOptional(_ nodes: [Node]?) -> [Node] { nodes ?? [] }
    public static func buildEither(first nodes: [Node]) -> [Node] { nodes }
    public static func buildEither(second nodes: [Node]) -> [Node] { nodes }
    public static func buildArray(_ nodes: [[Node]]) -> [Node] { nodes.flatMap { $0 } }
}

extension Node {
    public static func row(spacing: CGFloat = 0, @NodeBuilder _ children: () -> [Node]) -> Node {
        group(.row, spacing, children())
    }

    public static func column(spacing: CGFloat = 0, @NodeBuilder _ children: () -> [Node]) -> Node {
        group(.column, spacing, children())
    }

    private static func group(_ direction: FlexDirection, _ spacing: CGFloat, _ children: [Node]) -> Node {
        let parent = Node()
        parent.flex.direction(direction).gap(spacing)
        for child in children { parent.addSubnode(child) }
        return parent
    }
}
