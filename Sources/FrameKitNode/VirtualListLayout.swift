import Foundation

/// Vertical document geometry independent of AppKit and the current viewport.
public struct VirtualListLayout<ID: Hashable> {
    public struct Row: Equatable {
        public let id: ID
        public let height: CGFloat

        public init(id: ID, height: CGFloat) {
            precondition(height.isFinite && height >= 0)
            self.id = id
            self.height = height
        }
    }

    public private(set) var rows: [Row]
    private let indices: [ID: Int]
    private let width: CGFloat
    private let top: CGFloat
    private let bottom: CGFloat

    // A complete binary tree stores subtree heights. The root is at 1 and the
    // leaves start at base. Recomputing from children avoids accumulating
    // rounding errors when a row repeatedly expands and collapses.
    private let base: Int
    private var sums: [CGFloat]

    public init(rows: [Row], width: CGFloat, top: CGFloat = 0, bottom: CGFloat = 0) {
        precondition(width.isFinite && width >= 0 && top.isFinite && top >= 0 && bottom.isFinite && bottom >= 0)
        self.rows = rows
        self.width = width
        self.top = top
        self.bottom = bottom
        var capacity = 1
        while capacity < rows.count { capacity *= 2 }
        base = capacity
        var indices = [ID: Int](minimumCapacity: rows.count)
        var sums = [CGFloat](repeating: 0, count: capacity * 2)
        for (index, row) in rows.enumerated() {
            let previous = indices.updateValue(index, forKey: row.id)
            precondition(previous == nil, "Duplicate virtual list row ID")
            sums[capacity + index] = row.height
        }
        for node in (1..<capacity).reversed() {
            sums[node] = sums[2 * node] + sums[2 * node + 1]
        }
        self.indices = indices
        self.sums = sums
    }

    public var contentSize: CGSize {
        CGSize(width: width, height: top + sums[1] + bottom)
    }

    public func index(for id: ID) -> Int? { indices[id] }

    public func frame(at index: Int) -> CGRect {
        let row = rows[index]
        var y = top
        var node = 1
        var bit = base >> 1
        while bit != 0 {
            node *= 2
            if index & bit != 0 {
                y += sums[node]
                node += 1
            }
            bit >>= 1
        }
        return CGRect(x: 0, y: y, width: width, height: row.height)
    }

    /// A half-open range spanning the intersecting rows. Zero-height rows
    /// between the two endpoints may be present and need no display host.
    public func visibleRange(in rect: CGRect) -> Range<Int> {
        guard width > 0, !rect.isEmpty, rect.maxX > 0, rect.minX < width else { return 0..<0 }
        let start = max(top, rect.minY)
        let end = min(top + sums[1], rect.maxY)
        guard start < end else { return 0..<0 }
        let first = row(at: start, upperEdge: false)
        let last = row(at: end, upperEdge: true)
        return first..<(last + 1)
    }

    // At an exact row boundary, the viewport's start belongs to the next
    // nonempty row and its end belongs to the previous nonempty row.
    private func row(at y: CGFloat, upperEdge: Bool) -> Int {
        var origin = top
        var node = 1
        while node < base {
            node *= 2
            let split = origin + sums[node]
            if sums[node] == 0 || (sums[node + 1] > 0 && (upperEdge ? y > split : y >= split)) {
                origin = split
                node += 1
            }
        }
        return node - base
    }

    /// Update each affected leaf and its ancestors without moving later rows.
    public mutating func updateHeights(_ changes: [Int: CGFloat]) {
        for (index, height) in changes {
            let row = rows[index]
            guard row.height != height else { continue }
            rows[index] = Row(id: row.id, height: height)
            var node = base + index
            sums[node] = height
            while node > 1 {
                node /= 2
                let height = sums[2 * node] + sums[2 * node + 1]
                guard sums[node] != height else { break }
                sums[node] = height
            }
        }
    }

    /// The offset is the row's top relative to the viewport's top.
    public func anchoredOrigin(index: Int, offset: CGFloat, viewportHeight: CGFloat) -> CGFloat {
        let limit = max(0, contentSize.height - viewportHeight)
        return min(limit, max(0, frame(at: index).minY - offset))
    }
}

extension VirtualListLayout.Row: Sendable where ID: Sendable {}
extension VirtualListLayout: Sendable where ID: Sendable {}
