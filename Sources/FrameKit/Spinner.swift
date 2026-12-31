import AppKit

public final class Spinner: NSProgressIndicator {
    public init(size: NSControl.ControlSize = .small) {
        super.init(frame: .zero)
        style = .spinning
        controlSize = size
        isIndeterminate = true
        isDisplayedWhenStopped = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
