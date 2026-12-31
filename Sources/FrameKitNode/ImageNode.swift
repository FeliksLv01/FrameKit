import AppKit
import FrameKit

/// Displays a static image or symbol. Load and decode remote images before binding.
public final class ImageNode: Node {
    public var image: NSImage? {
        didSet {
            guard oldValue !== image else { return }
            if oldValue?.size != image?.size { setNeedsLayout() }
            setNeedsDisplay()
        }
    }
    public var symbolConfiguration: NSImage.SymbolConfiguration? {
        didSet {
            guard oldValue != symbolConfiguration else { return }
            setNeedsLayout()
            setNeedsDisplay()
        }
    }
    private var artwork: NSImage? {
        symbolConfiguration.flatMap { image?.withSymbolConfiguration($0) } ?? image
    }
    public var contentTintColor: NSColor? {
        didSet { if oldValue != contentTintColor { setNeedsDisplay() } }
    }
    public var contentMode: CALayerContentsGravity = .resizeAspect {
        didSet { if oldValue != contentMode { setNeedsDisplay() } }
    }

    public init(image: NSImage? = nil) {
        self.image = image
        super.init()
        clipsToBounds = true
    }

    public convenience init(symbol: String, tint: NSColor? = nil) {
        self.init(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil))
        contentTintColor = tint
    }

    public override func makeMeasure() -> NodeLayoutInput.Measure? {
        let size = artwork?.size ?? .zero
        return { _ in size }
    }

    override func display(on layer: CALayer, in host: NodeView) {
        let scale = host.displayScale
        layer.contentsScale = scale
        layer.contentsGravity = contentMode
        layer.contents = artwork?.frameKitImage(tint: contentTintColor).layerContents(forContentsScale: scale)
    }
}

extension ImageNode {
    var supportsRasterization: Bool {
        [.resize, .resizeAspect, .resizeAspectFill, .center].contains(contentMode)
    }

    func makeImageDrawing(scale: CGFloat) -> DisplayNode.Drawing? {
        guard let image = artwork?.frameKitImage(tint: contentTintColor),
              image.size.width > 0, image.size.height > 0 else { return nil }
        var rect = bounds
        if contentMode != .resize {
            let x = bounds.width / image.size.width
            let y = bounds.height / image.size.height
            let factor = contentMode == .center ? 1 : contentMode == .resizeAspectFill ? max(x, y) : min(x, y)
            rect.size = CGSize(width: image.size.width * factor, height: image.size.height * factor)
            rect.origin = CGPoint(x: bounds.midX - rect.midX, y: bounds.midY - rect.midY)
        }
        let bitmap = image.layerContents(forContentsScale: scale)
        // Resolve NSImage representations on the main actor, then pass only a CGImage.
        let pixels: CGImage
        if CFGetTypeID(bitmap as CFTypeRef) == CGImage.typeID {
            pixels = bitmap as! CGImage
        } else if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            pixels = cg
        } else { return nil }
        let destination = rect
        return { context, _, _ in
            context.translateBy(x: destination.minX, y: destination.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(pixels, in: CGRect(origin: .zero, size: destination.size))
        }
    }
}
