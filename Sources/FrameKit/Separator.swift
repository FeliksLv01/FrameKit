import AppKit

public final class Separator: NSBox {
    public init(vertical: Bool = false) {
        super.init(frame: CGRect(x: 0, y: 0, width: vertical ? 1 : 32, height: vertical ? 32 : 1))
        boxType = .separator
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
