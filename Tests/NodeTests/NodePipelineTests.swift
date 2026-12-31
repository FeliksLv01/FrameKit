import AppKit
import FrameKit
import FrameKitNode
import FrameKitYoga
import Testing
import os

@Suite(.serialized)
@MainActor
struct NodePipelineTests {
    private struct Timeout: Error {}
    private let size = CGSize(width: 300, height: 54)
    init() { _ = NSApplication.shared }

    private func waitFor(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !ready() {
            if ContinuousClock.now > deadline { throw Timeout() }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func reuseDiscardsInFlightLayoutEvenWhenTheRootIsRetained() async throws {
        final class Engine: NodeLayoutEngine {
            let started = DispatchSemaphore(value: 0)
            let release = DispatchSemaphore(value: 0)
            let calls = OSAllocatedUnfairLock(initialState: 0)

            func layout(_ input: NodeLayoutInput, size: CGSize, scale: CGFloat) -> NodeLayout {
                let first = calls.withLock { count in
                    count += 1
                    return count == 1
                }
                if first && !Thread.isMainThread {
                    started.signal()
                    _ = release.wait(timeout: .now() + 3)
                }
                return YogaLayout().layout(input, size: size, scale: scale)
            }
        }
        let engine = Engine()
        defer { engine.release.signal() }
        let row = CellNode()
        let view = NodeView(root: row, engine: engine)
        var results: [CGSize] = []
        view.onLayout = { results.append($0) }
        view.setFrameSize(size)
        row.flex.width(40)
        view.layout()
        try await waitFor { engine.started.wait(timeout: .now()) == .success }
        let generation = row.reuseGeneration
        view.prepareForReuse()
        #expect(row.reuseGeneration != generation)
        row.flex.width(nil)
        view.finishBinding()
        view.layout()
        engine.release.signal()
        try await waitFor { results.last == size }
        #expect(results == [size])
        #expect(row.frame.size == size)
    }

    @Test func reuseCancelsRunningDrawingAndDoesNotRedrawUntilBound() async throws {
        final class Tile: DisplayNode {
            var snapshots = 0
            var draw: Drawing?
            override func makeDrawing() -> Drawing? {
                snapshots += 1
                return draw
            }
        }
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let cancelled = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let tile = Tile()
        let view = NodeView(root: tile)
        view.setFrameSize(size)
        tile.draw = { _, _, isCancelled in
            guard !Thread.isMainThread else { return }
            started.signal()
            _ = release.wait(timeout: .now() + 3)
            if isCancelled() { cancelled.signal() }
        }
        view.layoutNow()
        try await waitFor { started.wait(timeout: .now()) == .success }
        view.prepareForReuse()
        view.layout()
        view.updateLayer()
        release.signal()
        try await waitFor { cancelled.wait(timeout: .now()) == .success }
        #expect(tile.layer?.contents == nil)
        #expect(tile.snapshots == 1)
        tile.draw = { context, bounds, _ in context.fill(bounds) }
        view.finishBinding()
        view.layout()
        try await waitFor { tile.layer?.contents != nil }
        view.updateLayer()
        tile.frame.origin.x += 1
        view.updateLayer()
        #expect(tile.snapshots == 2)
    }

    @Test func normalPassPaintsTextAndRetainsUnchangedSiblingPixels() async throws {
        let title = TextNode("Hello 你好")
        let badge = BadgeNode(count: 2)
        let row = Node.row(spacing: 8) { title; badge }
        let view = NodeView(root: row, engine: YogaLayout())
        view.setFrameSize(size)
        view.layout()
        try await waitFor { title.layer?.contents != nil && badge.layer?.contents != nil }
        let oldTitle = try #require(title.layer?.contents)
        let oldBadge = try #require(badge.layer?.contents)
        title.textColor = .systemRed
        view.updateLayer()
        try await waitFor { title.layer?.contents as AnyObject? !== oldTitle as AnyObject }
        #expect(badge.layer?.contents as AnyObject? === oldBadge as AnyObject)
        badge.count = 0
        view.layoutNow()
        #expect(badge.layer?.isHidden == true)
        view.setRoot(nil)
        #expect(title.layer == nil)
        #expect(row.host == nil)
    }

    @Test func listRebindsVisibleRowsByModel() throws {
        struct Record: Identifiable, Equatable {
            let id: Int
            var text: String
        }
        final class Row: CellNode {
            let title = TextNode()
            override init() {
                super.init()
                addSubnode(title)
            }
        }
        let list = ListView<Record, NodeView>(rowHeight: size.height, engine: { YogaLayout() }, makeNode: { Row() }) {
            $0.title.text = $1.text
        }
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = list
        let table = try #require(list.documentView as? NSTableView)
        for value in ["First", "Second"] {
            list.apply([Record(id: 1, text: value)])
            window.displayIfNeeded()
            let host = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NodeView)
            let row = try #require(host.root as? Row)
            #expect(row.title.text == value)
        }
    }
}
