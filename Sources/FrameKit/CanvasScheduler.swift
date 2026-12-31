import AppKit
import os

package final class CanvasJob: Sendable {
    let target: CanvasTarget
    let drawing: AsyncCanvas.Drawing
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    @MainActor var completion: ((CanvasJob, CGImage?) -> Void)?

    init(target: CanvasTarget, drawing: @escaping AsyncCanvas.Drawing) {
        self.target = target
        self.drawing = drawing
    }

    var isCancelled: Bool { cancelled.withLock { $0 } }

    @MainActor package func promote() {
        CanvasScheduler.enqueue(self, promoting: true)
    }

    @MainActor package func cancel() {
        completion = nil
        cancelled.withLock { $0 = true }
        CanvasScheduler.remove(self)
    }
}

/// Workers pick the next job only after finishing the current bitmap. One lane
/// stays available for visible work even when the prefetch queue is full.
enum CanvasScheduler {
    private static let workers = (0..<2).map {
        DispatchQueue(label: "FrameKit.AsyncCanvas.\($0)", qos: .userInitiated)
    }

    private struct State {
        var visible: [CanvasJob] = []
        var speculative: [CanvasJob] = []
        var busy = [false, false]

        mutating func take(_ lane: Int) -> CanvasJob? {
            if !visible.isEmpty { return visible.removeFirst() }
            if lane == 0, !speculative.isEmpty { return speculative.removeFirst() }
            busy[lane] = false
            return nil
        }
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())

    static func enqueue(_ job: CanvasJob, prefetch: Bool = false, promoting: Bool = false) {
        let lane: Int? = state.withLock { state in
            if promoting {
                // A running job already has a worker. Only replace its completion.
                guard let index = state.speculative.firstIndex(where: { $0 === job }) else { return nil }
                state.speculative.remove(at: index)
            }
            if prefetch { state.speculative.append(job) }
            else { state.visible.append(job) }
            let index = prefetch || state.busy[1] ? 0 : 1
            guard !state.busy[index] else { return nil }
            state.busy[index] = true
            return index
        }
        guard let lane else { return }
        workers[lane].async {
            while let work = state.withLock({ $0.take(lane) }) {
                autoreleasepool {
                    guard !work.isCancelled else { return }
                    let image = AsyncCanvas.render(work.target, job: work)
                    guard !work.isCancelled else { return }
                    DispatchQueue.main.async {
                        work.completion?(work, image)
                        work.completion = nil
                    }
                }
            }
        }
    }

    static func remove(_ job: CanvasJob) {
        state.withLock {
            $0.visible.removeAll { $0 === job }
            $0.speculative.removeAll { $0 === job }
        }
    }
}

extension AsyncCanvas {
    /// Layer-only nodes share the canvas workers without creating an NSView per draw.
    @MainActor
    package static func schedule(in host: NSView, size: CGSize, prefetch: Bool, drawing: @escaping Drawing,
                                 completion: @escaping @MainActor (CGImage, CGFloat) -> Void) -> CanvasJob {
        let target = CanvasTarget(host, bounds: CGRect(origin: .zero, size: size), flipped: true)
        let job = CanvasJob(target: target, drawing: drawing)
        job.completion = { _, image in
            if let image { completion(image, target.scale) }
        }
        CanvasScheduler.enqueue(job, prefetch: prefetch)
        return job
    }
}
