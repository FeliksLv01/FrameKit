import AppKit
import FrameKit
import FrameKitNode
import FrameKitYoga
import Testing
import os

private struct Message: Identifiable, Equatable, Sendable {
    let id: Int
    var height: CGFloat = 44
    var revision = 0
}

private final class Bubble: CellNode {
    let title = TextNode()
    var model: Message?
    var states: [NodeRangeState] = []
    override init() {
        super.init()
        addSubnode(title)
        rasterizesSubtree = true
    }

    override func layout() { title.frame = bounds }
    override func didChangeRange(from previous: NodeRangeState) { states.append(rangeState) }
}

private final class Marker: CellNode {}

@MainActor
@Suite(.serialized)
struct CollectionNodeTests {
    private typealias Feed = CollectionNode<Message>
    private typealias Section = CollectionSection<Message>
    private struct Timeout: Error {}
    private let messages = (1...100).map { Message(id: $0, height: CGFloat(36 + $0 % 5 * 4)) }
    init() { _ = NSApplication.shared }

    private func waitFor(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !ready() {
            if ContinuousClock.now >= deadline { throw Timeout() }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    nonisolated private static func recipe(_ model: Message, _ size: CGSize) -> CollectionCell {
        let frame = CGSize(width: size.width, height: model.height)
        if model.id < 0 {
            return CollectionCell(size: frame, make: { Marker() }, bind: { _ in })
        }
        return CollectionCell(size: frame, make: { Bubble() }) { node in
            node.model = model
            node.title.text = "Message \(model.id) · \(model.revision)"
        }
    }

    private func mount(_ feed: Feed) -> NSWindow {
        let rect = NSRect(x: 0, y: 0, width: 320, height: 220)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = feed
        window.displayIfNeeded()
        feed.layoutSubtreeIfNeeded()
        return window
    }

    @Test func prependResizeAndSectionEditsPreserveReadingPosition() async throws {
        let feed = Feed(prepare: Self.recipe)
        let window = mount(feed)
        defer { window.close() }
        let sections = messages.map { Section(id: String($0.id), items: [$0]) }
        feed.apply(sections: sections)
        try await waitFor { !feed.isProcessingUpdates }
        #expect(feed.scroll(to: 40, position: .top, offset: -8))
        try await waitFor { feed.visibleIDs.contains(40) }
        let original = try #require(feed.node(for: 40) as? Bubble)
        let oldPosition = try #require(feed.frame(for: 40)).minY - feed.contentView.bounds.minY
        feed.select([40])
        feed.performBatchUpdates { next in
            next.insert(Section(id: "history", items: [Message(id: 0)]), at: 0)
            next[38].items[0].height += 60
            next[39].items.insert(Message(id: -1, height: 18), at: 0)
            next[40].items[0].revision += 1
        }
        try await waitFor { !feed.isProcessingUpdates }
        let newPosition = try #require(feed.frame(for: 40)).minY - feed.contentView.bounds.minY
        #expect(abs(oldPosition - newPosition) < 1)
        #expect(feed.node(for: 40) === original)
        #expect(original.model?.revision == 1)
        #expect(feed.selectedIDs == [40])
        #expect(feed.node(for: -1) is Marker)
        #expect(original.host?.window === window)
        feed.performBatchUpdates { next in
            next[39].items.removeFirst()
            next.removeFirst()
        }
        try await waitFor { !feed.isProcessingUpdates }
        #expect(feed.indexPath(for: -1) == nil)
        #expect(abs(feed.frame(for: 40)!.minY - feed.contentView.bounds.minY - oldPosition) < 1)
    }

    @Test(arguments: [false, true])
    func reverseOverscanKeepsTheLastPartiallyVisibleHost(horizontal: Bool) {
        let ranges = CollectionRangeController<Int>(.init(
            displayAhead: 0.5, displayBehind: 0, preloadAhead: 1, preloadBehind: 0, maxOffscreenItems: 0))
        func rect(_ offset: CGFloat, _ length: CGFloat) -> CGRect {
            horizontal ? CGRect(x: offset, y: 0, width: length, height: 40)
                       : CGRect(x: 0, y: offset, width: 40, height: length)
        }
        let reference = NSView()
        ranges.update(in: reference, viewport: rect(50_010, 300.3), horizontal: horizontal) { _ in [] }
        let viewport = rect(50_000, 300.3)
        let frame = rect((horizontal ? viewport.maxX : viewport.maxY).nextDown, 40)
        #expect(viewport.intersects(frame))
        ranges.update(in: reference, viewport: viewport, horizontal: horizontal) { query in
            guard query.intersects(frame) else { return [] }
            return [.init(id: 1, frame: frame, cell: Self.recipe(Message(id: 1, height: 40), frame.size))]
        }
        #expect(ranges.visibleIDs == [1])
        #expect(ranges.host(for: 1)?.rangeState == .visible)
    }

    @Test func pageJumpReusesDepartingCellsBeforeTrimmingIdlePool() {
        let ranges = CollectionRangeController<Int>(.init(maxOffscreenItems: 0, reuseLimit: 2))
        let viewport = CGRect(x: 0, y: 0, width: 240, height: 320)
        let reference = NSView(frame: viewport)
        func show(_ ids: Range<Int>) {
            ranges.update(in: reference, viewport: viewport) { _ in
                ids.enumerated().map { index, id in
                    let frame = CGRect(x: 0, y: CGFloat(index) * 40, width: 240, height: 40)
                    return .init(id: id, frame: frame, cell: Self.recipe(Message(id: id, height: 40), frame.size))
                }
            }
        }
        show(0..<8)
        let first = (0..<8).compactMap { ranges.host(for: $0) }
        show(8..<16)
        let second = (8..<16).compactMap { ranges.host(for: $0) }
        #expect(first.count == 8)
        #expect(Set(first.map(ObjectIdentifier.init)) == Set(second.map(ObjectIdentifier.init)))
        show(16..<16)
        show(16..<24)
        let third = (16..<24).compactMap { ranges.host(for: $0) }
        #expect(third.filter { host in first.contains { $0 === host } }.count == 2)
    }

    @Test func preparedPixelsSurvivePromotionAndDistantNodesAreRecycled() async throws {
        let feed = Feed(tuning: CollectionRange(maxOffscreenItems: 10), prepare: Self.recipe)
        let window = mount(feed)
        defer { window.close() }
        feed.apply(messages)
        try await waitFor { !feed.isProcessingUpdates && !feed.visibleIDs.isEmpty }
        let nearby = try #require(feed.ranges.activeIDs.sorted().first { feed.node(for: $0)?.rangeState == .display })
        let row = try #require(feed.node(for: nearby) as? Bubble)
        try await waitFor { row.layer?.contents != nil }
        let pixels = row.layer?.contents as AnyObject?
        #expect(row.title.layer == nil)
        #expect(!feed.visibleIDs.contains(nearby))
        #expect(feed.ranges.activeIDs.contains { feed.node(for: $0)?.rangeState == .preload })
        feed.scroll(to: nearby, position: .center)
        window.displayIfNeeded()
        try await waitFor { row.host?.window === window }
        #expect(feed.node(for: nearby) === row)
        #expect(row.rangeState == .visible)
        #expect(row.layer?.contents as AnyObject? === pixels)
        let generation = row.reuseGeneration
        for id in [70, 15, 92, 5, 69] {
            feed.scroll(to: id, position: .top)
            window.displayIfNeeded()
            #expect(feed.ranges.activeIDs.count <= feed.visibleIDs.count + 10)
            for current in feed.visibleIDs {
                #expect((feed.node(for: current) as? Bubble)?.model?.id == current)
            }
        }
        #expect(row.reuseGeneration > generation)
        #expect(feed.node(for: nearby) == nil)
        feed.ranges.trim()
        #expect(feed.ranges.activeIDs == Set(feed.visibleIDs))
    }

    @Test func newerUpdatesSupersedeBlockedPreparationAndOnlyChangesRebuild() async throws {
        let calls = OSAllocatedUnfairLock(initialState: [Int]())
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let feed = Feed { model, size in
            if model.id == 101 && !Thread.isMainThread {
                started.signal()
                _ = release.wait(timeout: .now() + 3)
            }
            calls.withLock { $0.append(model.id) }
            return Self.recipe(model, size)
        }
        let window = mount(feed)
        defer { window.close() }
        var results: [Bool] = []
        feed.apply([Message(id: 101)]) { results.append($0) }
        try await waitFor { started.wait(timeout: .now()) == .success }
        feed.apply(messages) { results.append($0) }
        release.signal()
        try await waitFor { !feed.isProcessingUpdates }
        #expect(results == [false, true])
        #expect(feed.indexPath(for: 101) == nil)
        calls.withLock { $0.removeAll() }
        feed.performBatchUpdates { $0[0].items[1].revision += 1 }
        try await waitFor { !feed.isProcessingUpdates }
        #expect(calls.withLock { $0 } == [2])
        #expect((feed.node(for: 2) as? Bubble)?.model?.revision == 1)
    }

    @Test func bottomFollowingAndSingleFlightBatchFetch() async throws {
        let feed = Feed(prepare: Self.recipe)
        let window = mount(feed)
        defer { window.close() }
        var fetches: [CollectionBatchContext] = []
        feed.onBatchFetch = { edge, context in
            if edge == .bottom { fetches.append(context) } else { context.complete() }
        }
        feed.apply(messages, anchor: .bottomIfAtEnd())
        try await waitFor { !feed.isProcessingUpdates }
        #expect(feed.visibleIDs.contains(100))
        #expect(fetches.count == 1)
        feed.performBatchUpdates(anchor: .bottomIfAtEnd()) { $0[0].items.append(Message(id: 101)) }
        try await waitFor { !feed.isProcessingUpdates }
        #expect(feed.visibleIDs.contains(101))
        #expect(fetches.count == 1)
        fetches.first?.complete()
        try await waitFor { fetches.count == 2 }
        fetches.last?.complete(hasMore: false)
        feed.scroll(to: 3)
        feed.scroll(to: 101)
        #expect(fetches.count == 2)
        feed.apply([])
        try await waitFor { !feed.isProcessingUpdates }
        #expect(feed.ranges.activeIDs.isEmpty)
    }
}

extension CollectionNodeTests {
    @Test func workerPlanWrapsTextAndResizesWithoutLosingTheAnchor() async throws {
        let engine = YogaLayout()
        let feed = Feed { model, viewport, scale in
            var plan = NodePlan(.column, spacing: 3, children: [
                .text("Message \(model.id)"),
                .text(String(repeating: "line wrapping 演示 ", count: 8), lines: 0)
            ])
            plan.style.padding = Insets(horizontal: 8, vertical: 6)
            return CollectionCell(plan: plan, engine: engine,
                                  constrainedTo: CGSize(width: viewport.width, height: CGFloat.infinity),
                                  scale: scale, rasterized: true)
        }
        let window = mount(feed)
        defer { window.close() }
        feed.apply(messages)
        try await waitFor { !feed.isProcessingUpdates }
        feed.scroll(to: 20, position: .top)
        let row = try #require(feed.node(for: 20))
        let old = try #require(feed.frame(for: 20))
        try await waitFor { row.layer?.contents != nil }
        #expect(row.isRasterized)
        window.setContentSize(CGSize(width: 220, height: 220))
        window.displayIfNeeded()
        feed.layoutSubtreeIfNeeded()
        try await waitFor { !feed.isProcessingUpdates && feed.frame(for: 20)!.width < old.width }
        #expect(feed.frame(for: 20)!.height > old.height)
        #expect(abs(feed.frame(for: 20)!.minY - feed.contentView.bounds.minY) < 1)
    }

    @Test func customFlowLayoutAndSelectionSurviveMixedReorder() async throws {
        let layout = NSCollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 4
        layout.minimumLineSpacing = 4
        let feed = Feed(layout: layout) { model, _ in Self.recipe(model, CGSize(width: 90, height: 40)) }
        let window = mount(feed)
        defer { window.close() }
        feed.apply(messages)
        try await waitFor { !feed.isProcessingUpdates }
        #expect(feed.frame(for: 2)!.minX > feed.frame(for: 1)!.minX)
        feed.allowsMultipleSelection = true
        feed.select([1, 2])
        feed.performBatchUpdates { next in
            next[0].items.swapAt(0, 4)
            next[0].items.remove(at: 1)
        }
        try await waitFor { !feed.isProcessingUpdates }
        #expect(feed.selectedIDs == [1])
        #expect(feed.indexPath(for: 1) == IndexPath(item: 3, section: 0))
        #expect(feed.node(for: 1)?.isSelected == true)
    }

    @Test func horizontalScrollingPreservesItemAcrossInsertion() async throws {
        let feed = Feed(axis: .horizontal) { model, size in
            Self.recipe(model, CGSize(width: 88, height: size.height))
        }
        let window = mount(feed)
        defer { window.close() }
        feed.apply(messages)
        try await waitFor { !feed.isProcessingUpdates }
        feed.scroll(to: 20, position: .top)
        feed.performBatchUpdates { $0[0].items.insert(Message(id: 0), at: 0) }
        try await waitFor { !feed.isProcessingUpdates }
        #expect(abs(feed.frame(for: 20)!.minX - feed.contentView.bounds.minX) < 1)
        #expect(feed.visibleIDs.contains(20))
    }

    @Test func busyYogaTreeDoesNotBlockAnotherLayout() async throws {
        final class Slow: Node {
            let started = DispatchSemaphore(value: 0)
            let release = DispatchSemaphore(value: 0)
            let timedOut = OSAllocatedUnfairLock(initialState: false)
            override func makeMeasure() -> NodeLayoutInput.Measure? {
                { [started, release, timedOut] _ in
                    started.signal()
                    if release.wait(timeout: .now() + 3) == .timedOut { timedOut.withLock { $0 = true } }
                    return CGSize(width: 40, height: 30)
                }
            }
        }
        let slow = Slow()
        let input = slow.layoutInput()
        let engine = YogaLayout()
        let size = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = engine.layout(input, size: size, scale: 2)
            finished.signal()
        }
        defer { slow.release.signal() }
        try await waitFor { slow.started.wait(timeout: .now()) == .success }
        let independent = TextNode("Ready")
        let result = engine.layout(independent.layoutInput(), size: size, scale: 2)
        slow.release.signal()
        try await waitFor { finished.wait(timeout: .now()) == .success }
        #expect(result.size.width > 0)
        #expect(!slow.timedOut.withLock { $0 })
    }
}

extension CollectionNodeTests {
    @Test func invertedHistoryGrowsAwayFromNewestItem() async throws {
        let feed = Feed(inverted: true, prepare: Self.recipe)
        let window = mount(feed)
        defer { window.close() }
        feed.apply(Array(messages.prefix(2)), anchor: .bottomIfAtEnd())
        try await waitFor { !feed.isProcessingUpdates }
        #expect(feed.frame(for: 1)?.maxY == feed.contentView.bounds.maxY)
        feed.apply(messages, anchor: .bottomIfAtEnd())
        try await waitFor { !feed.isProcessingUpdates }
        #expect(feed.frame(for: 1)?.maxY == feed.contentView.bounds.maxY)
        #expect(feed.visibleIDs.last == 1)
        feed.scroll(to: 58, position: .top)
        feed.performBatchUpdates { $0[0].items.insert(Message(id: 0), at: 0) }
        try await waitFor { !feed.isProcessingUpdates }
        #expect(abs(feed.frame(for: 58)!.minY - feed.contentView.bounds.minY) < 1)
    }

    @Test func nativeOverlayStaysInteractiveWhileSiblingGroupRendersAsOneImage() async throws {
        let root = CellNode()
        let group = Node()
        let title = TextNode("Reply")
        var presses = 0
        title.onPress = { presses += 1 }
        group.addSubnode(title)
        root.addSubnode(group)
        root.rasterizesSubtree = true
        group.rasterizesSubtree = true
        let overlay = ViewNode { NSButton() }
        root.addSubnode(overlay)
        let host = NodeView(root: root, initialState: .preload)
        host.setFrameSize(CGSize(width: 240, height: 42))
        group.frame = CGRect(x: 0, y: 0, width: 100, height: 42)
        title.frame = group.bounds
        overlay.frame = CGRect(x: 100, y: 0, width: 100, height: 42)
        host.setRangeState(.display)
        host.layoutNow()
        try await waitFor { group.layer?.contents != nil }
        #expect(overlay.view == nil)
        #expect(!root.isRasterized)
        #expect(group.isRasterized)
        host.setRangeState(.visible)
        host.updateLayer()
        #expect(overlay.view?.superview === host)
        let button = try #require(host.accessibilityChildren()?.first as? NSAccessibilityElement)
        #expect(button.accessibilityPerformPress())
        #expect(presses == 1)
        let original = group.layer?.contents as AnyObject?
        title.text = "New reply"
        host.layoutNow()
        try await waitFor { group.layer?.contents != nil && group.layer?.contents as AnyObject? !== original }
        overlay.removeFromSupernode()
        host.layoutNow()
        try await waitFor { root.layer?.contents != nil }
        #expect(root.isRasterized)
        #expect(group.layer == nil)
        host.setRangeState(.inactive)
        #expect(!button.accessibilityPerformPress())
        #expect(root.layer?.contents == nil)
    }

    @Test func clearInvalidatesOutstandingCallbacksAndOldFetchCompletions() async throws {
        let feed = Feed(prepare: Self.recipe)
        let window = mount(feed)
        defer { window.close() }
        var requests: [CollectionBatchContext] = []
        feed.onBatchFetch = { edge, context in if edge == .top { requests.append(context) } }
        feed.apply(messages)
        try await waitFor { requests.count == 1 }
        let row = try #require(feed.node(for: 1))
        var result: Bool?
        feed.apply([Message(id: 501)]) { result = $0 }
        feed.clear()
        #expect(result == false)
        #expect(feed.visibleIDs.isEmpty)
        #expect(row.rangeState == .inactive)
        #expect(row.layer?.contents == nil)
        feed.apply(messages)
        try await waitFor { requests.count == 2 }
        requests[0].complete(hasMore: false)
        feed.performBatchUpdates { $0[0].items.insert(Message(id: 0), at: 0) }
        try await waitFor { !feed.isProcessingUpdates }
        #expect(requests.count == 2)
        requests[1].complete()
        try await waitFor { requests.count == 3 }
        #expect(feed.indexPath(for: 501) == nil)
    }
}

extension CollectionNodeTests {
    @Test(arguments: [false, true])
    func predictionFollowsMotionWithinBothBudgets(horizontal: Bool) {
        let reference = NSView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let scale = NSScreen.main?.backingScaleFactor ?? 1
        let bitmapBytes = Int(ceil(100 * scale) * ceil(24 * scale) * 4)
        let ranges = CollectionRangeController<Int>(.init(
            displayAhead: 0.25, displayBehind: 0, preloadAhead: 0.25, preloadBehind: 0,
            maxOffscreenItems: 3, displayByteLimit: 2 * bitmapBytes, predictionInterval: 0.060
        ))
        let cells = (0..<50).map { id in
            let offset = CGFloat(id * 25) + 0.5
            let frame = horizontal ? CGRect(x: offset, y: 0, width: 24, height: 100)
                                   : CGRect(x: 0, y: offset, width: 100, height: 24)
            let cell = Self.recipe(Message(id: id, height: frame.height), frame.size)
            return CollectionRangeController<Int>.Element(id: id, frame: frame, cell: cell)
        }
        func show(_ offset: CGFloat, at time: TimeInterval) -> Set<Int> {
            let viewport = reference.bounds.offsetBy(dx: horizontal ? offset : 0, dy: horizontal ? 0 : offset)
            ranges.update(in: reference, viewport: viewport, horizontal: horizontal, at: time) { _ in cells }
            return ranges.activeIDs.subtracting(ranges.visibleIDs)
        }
        #expect(show(200, at: 0) == [12])
        #expect(show(225, at: 0.01) == [13, 14, 15])
        #expect(ranges.visibleIDs == [9, 10, 11, 12])
        #expect(ranges.host(for: 14)?.rangeState == .display)
        #expect(ranges.host(for: 15)?.rangeState == .preload)
        #expect(show(225, at: 0.02) == [13, 14, 15])
        #expect(show(200, at: 0.03) == [5, 6, 7])
        #expect(ranges.host(for: 6)?.rangeState == .display)
        #expect(ranges.host(for: 5)?.rangeState == .preload)
        #expect(show(200, at: 0.20) == [7])
        #expect(show(700, at: 0.21) == [32])
        #expect(show(725, at: 0.22) == [33, 34, 35])
        ranges.trim()
        #expect(show(750, at: 0.23) == [34])
        ranges.tuning.predictionInterval = 0
        #expect(show(775, at: 0.24) == [35])
    }

    @Test func zeroSpeculativeBudgetKeepsOnlyVisibleBitmaps() async throws {
        let feed = Feed(tuning: CollectionRange(displayByteLimit: 0), prepare: Self.recipe)
        let window = mount(feed)
        defer { window.close() }
        feed.apply(messages)
        try await waitFor { !feed.isProcessingUpdates }
        let offscreen = feed.ranges.activeIDs.subtracting(feed.visibleIDs)
        #expect(!offscreen.isEmpty)
        for id in offscreen {
            #expect(feed.node(for: id)?.rangeState == .preload)
            #expect(feed.node(for: id)?.layer?.contents == nil)
        }
        let upcoming = try #require(offscreen.min())
        feed.scroll(to: upcoming)
        try await waitFor { feed.node(for: upcoming)?.layer?.contents != nil }
        #expect(feed.node(for: upcoming)?.rangeState == .visible)
    }
}
