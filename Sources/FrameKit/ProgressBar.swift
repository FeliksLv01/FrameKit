import AppKit

/// A native progress bar that can switch between unknown and measured progress.
public final class ProgressBar: NSProgressIndicator {
    public init(size: NSControl.ControlSize = .small) {
        super.init(frame: .zero)
        style = .bar
        controlSize = size
        minValue = 0
        maxValue = 1
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    public func update(fraction: Double?) {
        if let fraction, fraction.isFinite {
            if isIndeterminate { stopAnimation(nil) }
            isIndeterminate = false
            doubleValue = max(0, min(1, fraction))
        } else {
            isIndeterminate = true
            startAnimation(nil)
        }
    }
}
