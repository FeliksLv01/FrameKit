import Foundation

public enum FlexDirection: Sendable { case row, column }
public enum FlexAlignment: Sendable { case start, center, end, stretch }
public enum FlexJustification: Sendable { case start, center, end, spaceBetween, spaceAround, spaceEvenly }

public struct Insets: Sendable, Equatable {
    public var top, left, bottom, right: CGFloat

    public init(top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    public init(horizontal: CGFloat, vertical: CGFloat) {
        self.init(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
    }
}

public struct FlexStyle: Sendable, Equatable {
    public var direction: FlexDirection = .column
    public var alignItems: FlexAlignment = .stretch
    public var alignSelf: FlexAlignment?
    public var justifyContent: FlexJustification = .start
    public var wrap = false
    public var gap: CGFloat = 0
    public var grow: CGFloat = 0
    public var shrink: CGFloat = 0
    public var width, height, minWidth, maxWidth, minHeight, maxHeight, basis, aspectRatio: CGFloat?
    public var padding = Insets()
    public var margin = Insets()

    public init() {}
}

/// An immutable, shareable snapshot. An unconstrained dimension is represented by infinity.
public final class NodeLayoutInput: Sendable {
    public typealias Measure = @Sendable (CGSize) -> CGSize

    private let liveID: UInt64?
    /// Detached plan inputs have identity only for the lifetime of this snapshot.
    public var id: UInt64 {
        liveID ?? (UInt64(UInt(bitPattern: ObjectIdentifier(self))) | (1 << 63))
    }
    public let style: FlexStyle
    public let children: [NodeLayoutInput]
    public let measure: Measure?
    public let measurementRevision: UInt64

    init(style: FlexStyle, children: [NodeLayoutInput], measure: Measure?) {
        liveID = nil
        self.style = style
        self.children = children
        self.measure = children.isEmpty ? measure : nil
        measurementRevision = 0
    }

    @MainActor init(_ node: Node) {
        liveID = node.id
        style = node.style
        measurementRevision = node.measurementRevision
        children = node.subnodes.compactMap { $0.isHidden ? nil : $0.layoutInput() }
        measure = node.subnodes.isEmpty ? node.makeMeasure() : nil
    }
}

/// Frames use top-left coordinates relative to the parent node.
public struct NodeLayout: Sendable {
    public let size: CGSize
    public let frames: [UInt64: CGRect]

    public init(size: CGSize, frames: [UInt64: CGRect]) {
        self.size = size
        self.frames = frames
    }
}

public protocol NodeLayoutEngine: Sendable {
    func layout(_ input: NodeLayoutInput, size: CGSize, scale: CGFloat) -> NodeLayout
}
