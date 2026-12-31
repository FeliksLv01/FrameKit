import AppKit

public final class Slider: NSSlider {
    public convenience init(_ range: ClosedRange<Double>, value: Double, steps: Int? = nil,
                            target: AnyObject? = nil, action: Selector? = nil) {
        self.init(frame: .zero)
        minValue = range.lowerBound
        maxValue = range.upperBound
        if let steps, steps > 1 {
            numberOfTickMarks = steps
            allowsTickMarkValuesOnly = true
        }
        doubleValue = min(range.upperBound, max(range.lowerBound, value))
        self.target = target
        self.action = action
    }
}
