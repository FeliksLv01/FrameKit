import AppKit

/// Displays static artwork and SF Symbols. Loading and animation belong to the caller.
public final class ImageView: View {
    public var image: NSImage? { didSet { if image !== oldValue { prepareImage() } } }
    public var symbolConfiguration: NSImage.SymbolConfiguration? {
        didSet { if symbolConfiguration != oldValue { prepareImage() } }
    }
    public var contentTintColor: NSColor? { didSet { if contentTintColor != oldValue { needsDisplay = true } } }
    public var imageScaling: NSImageScaling = .scaleProportionallyDown { didSet { needsLayout = true } }
    private var artwork: NSImage?

    public init(image: NSImage? = nil) {
        self.image = image
        super.init(frame: .zero)
        passesThroughHits = true
        setAccessibilityElement(false)
        layer?.masksToBounds = true
        prepareImage()
    }

    public convenience init(symbol: String, tint: NSColor? = nil) {
        self.init(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil))
        contentTintColor = tint
    }

    private func prepareImage() {
        artwork = symbolConfiguration.flatMap { image?.withSymbolConfiguration($0) } ?? image
        invalidateIntrinsicContentSize()
        needsLayout = true
        needsDisplay = true
    }

    public override var intrinsicContentSize: NSSize { artwork?.size ?? .zero }

    public override func layout() {
        super.layout()
        let size = intrinsicContentSize
        let fits = size.width <= bounds.width && size.height <= bounds.height
        layer?.contentsGravity = switch imageScaling {
        case .scaleAxesIndependently: .resize
        case .scaleNone: .center
        case .scaleProportionallyDown where fits: .center
        default: .resizeAspect
        }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    public override func updateLayer() {
        super.updateLayer()
        guard let layer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.contents = artwork?.frameKitImage(tint: contentTintColor).layerContents(forContentsScale: layer.contentsScale)
        }
    }
}

extension NSImage {
    @MainActor package func frameKitImage(tint contentTintColor: NSColor?) -> NSImage {
        guard isTemplate else { return self }
        let artwork = self
        let color = contentTintColor ?? .labelColor
        let tint = color.usingColorSpace(.sRGB) ?? color
        // A single-color palette can paint over a symbol's cutouts (e.g. face.smiling).
        // Tint the monochrome alpha mask just like any other template image.
        let mask = artwork.withSymbolConfiguration(.preferringMonochrome()) ?? artwork
        return NSImage(size: artwork.size, flipped: false) { rect in
            mask.draw(in: rect)
            tint.setFill()
            rect.fill(using: .sourceIn)
            return true
        }
    }
}
