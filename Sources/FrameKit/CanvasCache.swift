import AppKit

package struct CanvasTarget: Equatable, Sendable {
    let bounds: CGRect
    let flipped: Bool
    let scale: CGFloat
    let space: CGColorSpace
    let appearance: NSAppearance.Name

    @MainActor package init(_ view: NSView, bounds: CGRect, flipped: Bool) {
        self.bounds = bounds
        self.flipped = flipped
        scale = view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        let colorSpace = view.window?.colorSpace?.cgColorSpace ?? NSScreen.main?.colorSpace?.cgColorSpace
        space = colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        appearance = view.effectiveAppearance.name
    }
}

final class CanvasKey: NSObject {
    private let cachedHash: Int
    let content: AnyHashable
    let target: CanvasTarget

    init(_ content: AnyHashable, _ target: CanvasTarget) {
        var hasher = Hasher()
        hasher.combine(content)
        hasher.combine(target.bounds.width)
        hasher.combine(target.bounds.height)
        hasher.combine(target.scale)
        cachedHash = hasher.finalize()
        self.content = content
        self.target = target
    }

    override var hash: Int { cachedHash }
    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? CanvasKey else { return false }
        return content == other.content && target == other.target
    }
}

/// Own one cache per document or list. Keys must describe every input to the
/// drawing except bounds, orientation, backing scale, color space and appearance.
@MainActor
public final class CanvasCache {
    private let images = NSCache<CanvasKey, CGImage>()
    private var jobs: [CanvasKey: CanvasJob] = [:]
    private let maxPrefetch: Int
    private(set) var generation: UInt64 = 0

    public init(byteLimit: Int = 8 * 1024 * 1024, countLimit: Int = 128, prefetchLimit: Int = 12) {
        images.totalCostLimit = max(1, byteLimit)
        images.countLimit = max(1, countLimit)
        maxPrefetch = max(0, prefetchLimit)
    }

    func image(for key: CanvasKey) -> CGImage? { images.object(forKey: key) }

    func store(_ image: CGImage, for key: CanvasKey) {
        let cost = image.bytesPerRow * image.height
        if cost <= images.totalCostLimit { images.setObject(image, forKey: key, cost: cost) }
    }

    func take(_ key: CanvasKey) -> CanvasJob? { jobs.removeValue(forKey: key) }

    /// Each call replaces the speculative range. Overlapping jobs continue.
    public func prefetch(in view: NSView, _ populate: (Batch) -> Void) {
        let batch = Batch(cache: self, view: view)
        view.effectiveAppearance.performAsCurrentDrawingAppearance { populate(batch) }
        batch.cache = nil
        for (key, job) in jobs where !batch.requested.contains(key) {
            job.cancel()
            jobs[key] = nil
        }
    }

    public func cancelPrefetch() {
        for job in jobs.values { job.cancel() }
        jobs.removeAll(keepingCapacity: true)
    }

    public func removeAll() {
        generation &+= 1
        cancelPrefetch()
        images.removeAllObjects()
    }

    @MainActor
    public final class Batch {
        fileprivate weak var cache: CanvasCache?
        private weak var view: NSView?
        fileprivate var requested: Set<CanvasKey> = []

        fileprivate init(cache: CanvasCache, view: NSView) {
            self.cache = cache
            self.view = view
        }

        public var isFull: Bool { requested.count >= (cache?.maxPrefetch ?? 0) }

        public func add(key: AnyHashable, size: CGSize, flipped: Bool,
                        makeDrawing: () -> AsyncCanvas.Drawing?) {
            guard let cache, let view, !isFull, size.width > 0, size.height > 0,
                  size.width.isFinite, size.height.isFinite else { return }
            let target = CanvasTarget(view, bounds: CGRect(origin: .zero, size: size), flipped: flipped)
            let id = CanvasKey(key, target)
            guard requested.insert(id).inserted, cache.image(for: id) == nil,
                  cache.jobs[id] == nil, let drawing = makeDrawing() else { return }
            let job = CanvasJob(target: target, drawing: drawing)
            cache.jobs[id] = job
            job.completion = { [weak cache] job, image in
                guard let cache, cache.jobs[id] === job else { return }
                cache.jobs[id] = nil
                if let image { cache.store(image, for: id) }
            }
            CanvasScheduler.enqueue(job, prefetch: true)
        }
    }
}
