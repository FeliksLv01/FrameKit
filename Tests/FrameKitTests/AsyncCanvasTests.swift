import AppKit
import FrameKit
import Testing

@MainActor
@Suite(.serialized)
struct AsyncCanvasTests {
    private final class Sample: AsyncCanvas {
        var snapshots = 0
        var key: String?
        override var drawingKey: AnyHashable? { key }
        var drawing: Drawing? {
            didSet { invalidateDrawing() }
        }

        override func makeDrawing() -> Drawing? {
            snapshots += 1
            return drawing
        }
    }

    private struct Timeout: Error {}

    private func waitFor(_ ready: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(3)
        while !ready() {
            if ContinuousClock.now > end { throw Timeout() }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func reuseCancelsInFlightDrawingAndRejectsItsBitmap() async throws {
        _ = NSApplication.shared
        let view = Sample(frame: CGRect(x: 0, y: 0, width: 44, height: 16))
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let cancelled = DispatchSemaphore(value: 0)
        defer { release.signal() }
        view.drawing = { _, _, isCancelled in
            guard !Thread.isMainThread else { return }
            started.signal()
            _ = release.wait(timeout: .now() + 3)
            if isCancelled() { cancelled.signal() }
        }
        view.updateLayer()
        try await waitFor { started.wait(timeout: .now()) == .success }
        view.prepareForReuse()
        view.drawing = { context, rect, _ in context.fill(rect) }
        view.updateLayer()
        release.signal()
        try await waitFor { cancelled.wait(timeout: .now()) == .success }
        try await waitFor { view.layer?.contents != nil }
        view.drawing = nil
        #expect(view.layer?.contents == nil)
        view.updateLayer()
        #expect(view.layer?.contents == nil)
    }

    @Test func displayPassesReusePixelsUntilSizeOrContentChanges() async throws {
        _ = NSApplication.shared
        let view = Sample(frame: CGRect(x: 0, y: 0, width: 60, height: 30))
        view.drawing = { context, rect, _ in context.fill(rect) }
        view.updateLayer()
        view.updateLayer()
        try await waitFor { view.layer?.contents != nil }
        view.updateLayer()
        #expect(view.snapshots == 1)
        view.setFrameSize(CGSize(width: 120, height: 30))
        view.updateLayer()
        #expect(view.snapshots == 2)
        try await waitFor {
            guard let layer = view.layer, let image = layer.contents else { return false }
            return (image as! CGImage).width == Int(ceil(view.bounds.width * layer.contentsScale))
        }
        view.invalidateDrawing()
        view.updateLayer()
        #expect(view.snapshots == 3)
    }

    @Test func cacheReusesOnlyMatchingContentAndTarget() async throws {
        _ = NSApplication.shared
        let cache = CanvasCache()
        let rect = CGRect(x: 0, y: 0, width: 60, height: 30)
        let first = Sample(frame: rect)
        first.drawingCache = cache
        first.key = "body"
        first.drawing = { context, bounds, _ in context.fill(bounds) }
        first.updateLayer()
        try await waitFor { first.layer?.contents != nil }
        first.prepareForReuse()

        let next = Sample(frame: rect)
        next.drawingCache = cache
        next.key = "body"
        next.updateLayer()
        #expect(next.snapshots == 0)
        #expect(next.layer?.contents != nil)
        next.setFrameSize(CGSize(width: 45, height: 30))
        next.updateLayer()
        #expect(next.snapshots == 1)
        next.setFrameSize(rect.size)
        next.key = "edited"
        next.invalidateDrawing()
        next.updateLayer()
        #expect(next.snapshots == 2)
        next.key = "body"
        next.invalidateDrawing()
        cache.removeAll()
        next.updateLayer()
        #expect(next.snapshots == 3)
    }

    @Test func visibleCanvasPromotesPrefetchAheadOfBlockedSpeculativeWork() async throws {
        _ = NSApplication.shared
        let view = Sample(frame: CGRect(x: 0, y: 0, width: 70, height: 18))
        let cache = CanvasCache()
        view.drawingCache = cache
        view.key = "visible"
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let cancelled = DispatchSemaphore(value: 0)
        defer { release.signal() }
        cache.prefetch(in: view) { batch in
            batch.add(key: "other", size: view.bounds.size, flipped: false) {
                { _, _, isCancelled in
                    started.signal()
                    _ = release.wait(timeout: .now() + 5)
                    if isCancelled() { cancelled.signal() }
                }
            }
            batch.add(key: "visible", size: view.bounds.size, flipped: false) {
                { context, bounds, _ in context.fill(bounds) }
            }
        }
        try await waitFor { started.wait(timeout: .now()) == .success }
        view.updateLayer()
        try await waitFor { view.layer?.contents != nil }
        #expect(view.snapshots == 0)
        cache.prefetch(in: view) { _ in }
        release.signal()
        try await waitFor { cancelled.wait(timeout: .now()) == .success }
    }

    @Test func clearingWhileDrawingPreventsLateCacheInsertion() async throws {
        _ = NSApplication.shared
        let cache = CanvasCache()
        let view = Sample(frame: CGRect(x: 0, y: 0, width: 50, height: 26))
        view.key = "old"
        view.drawingCache = cache
        view.drawing = { context, bounds, _ in context.fill(bounds) }
        view.updateLayer()
        cache.removeAll()
        try await waitFor { view.layer?.contents != nil }
        view.prepareForReuse()
        view.updateLayer()
        #expect(view.snapshots == 2)
    }
}
