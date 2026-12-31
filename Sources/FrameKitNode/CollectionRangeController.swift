import AppKit

/// A worker builds this immutable recipe. Its AppKit factories run only for the active range.
public final class CollectionCell: Sendable {
    public let size: CGSize
    fileprivate struct Key: Hashable, Sendable {
        let type: ObjectIdentifier
        let variant: String
    }
    fileprivate let key: Key
    fileprivate let make: @MainActor @Sendable () -> NodeView
    fileprivate let bind: @MainActor @Sendable (CellNode) -> Void

    public init<Row: CellNode>(size: CGSize, variant: String = "",
                               engine: @escaping @MainActor @Sendable () -> (any NodeLayoutEngine)? = { nil },
                               make: @escaping @MainActor @Sendable () -> Row,
                               bind: @escaping @MainActor @Sendable (Row) -> Void) {
        precondition(size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0)
        self.size = size
        key = Key(type: ObjectIdentifier(Row.self), variant: variant)
        self.make = { NodeView(root: make(), engine: engine(), initialState: .inactive) }
        self.bind = { bind($0 as! Row) }
    }
}

public struct CollectionRange: Sendable {
    public var displayAhead: CGFloat
    public var displayBehind: CGFloat
    public var preloadAhead: CGFloat
    public var preloadBehind: CGFloat
    public var maxOffscreenItems: Int
    public var reuseLimit: Int
    public var displayByteLimit: Int
    /// Seconds of motion to anticipate when extending the forward display range. Zero disables prediction.
    public var predictionInterval: TimeInterval

    public init(displayAhead: CGFloat = 1, displayBehind: CGFloat = 0.5,
                preloadAhead: CGFloat = 2, preloadBehind: CGFloat = 1,
                maxOffscreenItems: Int = 32, reuseLimit: Int = 12, displayByteLimit: Int = 16 * 1024 * 1024,
                predictionInterval: TimeInterval = 0) {
        self.displayAhead = displayAhead
        self.displayBehind = displayBehind
        self.preloadAhead = preloadAhead
        self.preloadBehind = preloadBehind
        self.maxOffscreenItems = maxOffscreenItems
        self.reuseLimit = reuseLimit
        self.displayByteLimit = displayByteLimit
        self.predictionInterval = predictionInterval
    }
}

/// A container supplies elements intersecting a rectangle in document coordinates.
/// The same prepared host moves from the display range into an AppKit item.
@MainActor
public final class CollectionRangeController<ID: Hashable> {
    public struct Element {
        public let id: ID
        public let frame: CGRect
        public let cell: CollectionCell

        public init(id: ID, frame: CGRect, cell: CollectionCell) {
            self.id = id
            self.frame = frame
            self.cell = cell
        }
    }

    private struct Entry {
        let cell: CollectionCell
        let host: NodeView
    }

    public var tuning: CollectionRange
    public private(set) var visibleIDs: [ID] = []
    public var activeIDs: Set<ID> { Set(active.keys) }
    private var active: [ID: Entry] = [:]
    private var pool: [(key: CollectionCell.Key, host: NodeView)] = []
    private var lastOffset: CGFloat?
    private var forward = true
    private var sample: (time: TimeInterval, size: CGSize, horizontal: Bool)?
    private var predictedScreens: CGFloat = 0
    private(set) var predictionDeadline: TimeInterval?

    public init(_ tuning: CollectionRange = CollectionRange()) {
        self.tuning = tuning
    }

    public func host(for id: ID) -> NodeView? { active[id]?.host }

    func resetPrediction() {
        sample = nil
        predictedScreens = 0
        predictionDeadline = nil
    }

    private func displayAhead(viewport: CGRect, horizontal: Bool, time: TimeInterval) -> CGFloat {
        let base = max(0, tuning.displayAhead)
        let offset = horizontal ? viewport.minX : viewport.minY
        let delta = offset - (lastOffset ?? offset)
        lastOffset = offset
        if delta != 0 { forward = delta > 0 }
        guard tuning.predictionInterval > 0, tuning.predictionInterval.isFinite,
              tuning.maxOffscreenItems > 0, tuning.displayByteLimit > 0 else {
            resetPrediction()
            return base
        }
        let length = horizontal ? viewport.width : viewport.height
        let idle: TimeInterval = 0.1
        let previous = sample
        // Resize, page jumps and the first movement after a pause start a fresh sample.
        guard let previous, previous.size == viewport.size, previous.horizontal == horizontal,
              time >= previous.time, time < previous.time + idle, abs(delta) < length else {
            resetPrediction()
            sample = (time, viewport.size, horizontal)
            return base
        }
        // Repeated layout passes at the same position should neither cancel nor prolong a prediction.
        guard delta != 0 else { return max(base, predictedScreens) }
        sample = (time, viewport.size, horizontal)
        let elapsed = max(time - previous.time, 1.0 / 120)
        let travel = abs(delta) / length * CGFloat(tuning.predictionInterval / elapsed)
        predictedScreens = min(base + 1, travel)
        predictionDeadline = predictedScreens > base ? time + idle : nil
        return max(base, predictedScreens)
    }

    public func update(in reference: NSView, viewport: CGRect, horizontal: Bool = false,
                       elementsIn: (CGRect) -> [Element]) {
        update(in: reference, viewport: viewport, horizontal: horizontal, at: CACurrentMediaTime(), elementsIn: elementsIn)
    }

    package func update(in reference: NSView, viewport: CGRect, horizontal: Bool = false, at time: TimeInterval,
                        elementsIn: (CGRect) -> [Element]) {
        guard !viewport.isEmpty else { reset(); return }
        let ahead = displayAhead(viewport: viewport, horizontal: horizontal, time: time)
        func expanded(_ ahead: CGFloat, _ behind: CGFloat) -> CGRect {
            let start = max(0, forward ? behind : ahead)
            let end = max(0, forward ? ahead : behind)
            var rect = viewport
            if horizontal {
                rect.origin.x -= viewport.width * start
                rect.size.width *= 1 + start + end
            } else {
                rect.origin.y -= viewport.height * start
                rect.size.height *= 1 + start + end
            }
            return rect
        }
        // Moving the origin and scaling the extent can round the far edge inward by one ULP.
        let display = expanded(ahead, tuning.displayBehind).union(viewport)
        let preload = display.union(expanded(tuning.preloadAhead, tuning.preloadBehind)).union(viewport)
        var visible: [Element] = []
        var outside: [(Element, NodeRangeState, CGFloat)] = []
        for item in elementsIn(preload) where preload.intersects(item.frame) {
            if viewport.intersects(item.frame) {
                visible.append(item)
            } else {
                let delta = horizontal ? item.frame.midX - viewport.midX : item.frame.midY - viewport.midY
                let distance = abs(delta) * ((delta > 0) == forward ? 1 : 2)
                outside.append((item, display.intersects(item.frame) ? .display : .preload, distance))
            }
        }
        outside.sort { $0.1 == $1.1 ? $0.2 < $1.2 : $0.1 == .display }
        let nearby = outside.prefix(max(0, tuning.maxOffscreenItems))
        visibleIDs = visible.map(\.id)
        var wanted = Set(visibleIDs)
        for item in nearby { wanted.insert(item.0.id) }
        // Let incoming rows claim departing hosts before capping the idle pool.
        // Otherwise a page jump allocates a new page whenever the pool is small.
        for id in active.keys where !wanted.contains(id) { recycle(id, duringUpdate: true) }
        for item in visible { install(item, state: .visible, in: reference) }
        let scale = reference.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        var remaining = CGFloat(max(0, tuning.displayByteLimit))
        for (item, state, _) in nearby {
            // Estimate one full RGBA surface. Oversized rows still enter the preload range.
            let cost = ceil(item.frame.width * scale) * ceil(item.frame.height * scale) * 4
            let render = state == .display && cost <= remaining
            if render { remaining -= cost }
            install(item, state: render ? .display : .preload, in: reference)
        }
        let limit = max(0, tuning.reuseLimit)
        if pool.count > limit { pool.removeFirst(pool.count - limit) }
    }

    @discardableResult
    func install(_ item: Element, state: NodeRangeState, in reference: NSView) -> NodeView {
        if let entry = active[item.id], entry.cell.key != item.cell.key { recycle(item.id) }
        let previous = active[item.id]
        let host: NodeView
        if let previous {
            host = previous.host
        } else if let index = pool.lastIndex(where: { $0.key == item.cell.key }) {
            host = pool.remove(at: index).host
        } else {
            host = item.cell.make()
        }
        let changed = previous?.cell !== item.cell
        if changed {
            active[item.id] = Entry(cell: item.cell, host: host)
            item.cell.bind(host.root as! CellNode)
            host.finishBinding()
        }
        if changed || host.rangeState != state || host.frame.size != item.frame.size {
            host.prepare(in: reference, size: item.frame.size, state: state)
        }
        return host
    }

    func forEachHost(_ visit: (ID, NodeView) -> Void) {
        for (id, entry) in active { visit(id, entry.host) }
    }

    private func recycle(_ id: ID, duringUpdate: Bool = false) {
        guard let entry = active.removeValue(forKey: id) else { return }
        entry.host.setRangeState(.inactive)
        entry.host.removeFromSuperview()
        entry.host.prepareForReuse()
        if tuning.reuseLimit > 0 && (duringUpdate || pool.count < tuning.reuseLimit) {
            pool.append((entry.cell.key, entry.host))
        }
    }

    public func trim() {
        resetPrediction()
        for (id, entry) in active where entry.host.rangeState != .visible { recycle(id) }
        pool.removeAll()
    }

    public func reset() {
        resetPrediction()
        for id in active.keys { recycle(id) }
        pool.removeAll()
        visibleIDs.removeAll()
        lastOffset = nil
        forward = true
    }
}
