import AppKit

/// A layer-backed canvas that draws immutable snapshots off the main thread.
open class AsyncCanvas: Surface {
    public typealias Drawing = @Sendable (_ context: CGContext, _ bounds: CGRect, _ isCancelled: () -> Bool) -> Void

    private var target: CanvasTarget?
    private var pending: CanvasJob?

    public weak var drawingCache: CanvasCache? {
        didSet { if oldValue !== drawingCache { invalidateDrawing() } }
    }

    /// Return nil to keep the bitmap local to this view.
    open var drawingKey: AnyHashable? { nil }

    /// Called on the main actor. Capture values here and keep the view out of the drawing closure.
    /// Returning nil clears the canvas without allocating a bitmap.
    open func makeDrawing() -> Drawing? { nil }

    /// Invalidate on content changes. The previous bitmap is cleared immediately for safe reuse.
    public final func invalidateDrawing() {
        pending?.cancel()
        pending = nil
        target = nil
        if layer?.contents != nil {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.contents = nil
            CATransaction.commit()
        }
        needsDisplay = true
    }

    public override func prepareForReuse() {
        super.prepareForReuse()
        invalidateDrawing()
    }

    public override func layout() {
        super.layout()
        if target?.bounds != bounds { needsDisplay = true }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            if pending != nil { invalidateDrawing() }
        } else {
            needsDisplay = true
        }
    }

    public override func viewDidHide() {
        super.viewDidHide()
        if pending != nil { invalidateDrawing() }
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        if target == nil { needsDisplay = true }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        invalidateDrawing()
    }

    public final override func updateLayer() {
        guard bounds.width > 0, bounds.height > 0, bounds.isFiniteForDrawing else {
            if target != nil { invalidateDrawing() }
            return
        }
        let destination = CanvasTarget(self, bounds: bounds, flipped: isFlipped)
        guard target != destination else { return }
        pending?.cancel()
        pending = nil
        target = destination
        let cache = drawingCache
        let generation = cache?.generation
        let key = cache == nil ? nil : drawingKey.map { CanvasKey($0, destination) }
        if let key, let image = cache?.image(for: key) {
            present(image, scale: destination.scale)
            return
        }
        let prefetched = key.flatMap { cache?.take($0) }
        let job: CanvasJob
        if let prefetched {
            job = prefetched
        } else {
            var snapshot: Drawing?
            effectiveAppearance.performAsCurrentDrawingAppearance { snapshot = makeDrawing() }
            guard let drawing = snapshot else {
                layer?.contents = nil
                return
            }
            job = CanvasJob(target: destination, drawing: drawing)
        }
        pending = job
        job.completion = { [weak self, weak cache] job, image in
            guard let self, self.pending === job else { return }
            self.pending = nil
            guard self.bounds == destination.bounds else {
                self.target = nil
                self.needsDisplay = true
                return
            }
            guard let image else {
                self.target = nil
                return
            }
            if let key, let cache, cache.generation == generation { cache.store(image, for: key) }
            self.present(image, scale: destination.scale)
        }
        CanvasScheduler.enqueue(job, promoting: prefetched != nil)
    }

    private func present(_ image: CGImage, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contentsScale = scale
        layer?.contents = image
        CATransaction.commit()
    }

    nonisolated static func render(_ target: CanvasTarget, job: CanvasJob) -> CGImage? {
        let rect = target.bounds
        // Limit memory even for untrusted document sizes. Preserve the full logical bounds.
        let scale = min(target.scale, 8192 / max(rect.width, rect.height),
                        sqrt(4_194_304 / (rect.width * rect.height)))
        guard scale.isFinite, scale > 0 else { return nil }
        let width = max(1, Int(ceil(rect.width * scale)))
        let height = max(1, Int(ceil(rect.height * scale)))
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: target.space, bitmapInfo: info) else { return nil }
        if target.flipped { context.translateBy(x: 0, y: CGFloat(height)) }
        context.scaleBy(x: scale, y: target.flipped ? -scale : scale)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: target.flipped)
        let draw = { job.drawing(context, rect, { job.isCancelled }) }
        if let appearance = NSAppearance(named: target.appearance) {
            appearance.performAsCurrentDrawingAppearance(draw)
        } else {
            draw()
        }
        return job.isCancelled ? nil : context.makeImage()
    }
}

private extension CGRect {
    var isFiniteForDrawing: Bool {
        width.isFinite && height.isFinite && origin.x.isFinite && origin.y.isFinite
    }
}
