import AppKit

public final class DatePicker: NSDatePicker {
    public convenience init(_ value: Date, range: ClosedRange<Date>? = nil,
                            target: AnyObject? = nil, action: Selector? = nil) {
        self.init(frame: .zero)
        datePickerElements = .yearMonthDay
        minDate = range?.lowerBound
        maxDate = range?.upperBound
        dateValue = range.map { min($0.upperBound, max(value, $0.lowerBound)) } ?? value
        self.target = target
        self.action = action
    }
}
