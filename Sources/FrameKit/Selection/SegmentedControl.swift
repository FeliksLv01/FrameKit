import AppKit

public final class SegmentedControl: NSSegmentedControl {
    public convenience init(_ titles: [String], selected: Int? = nil,
                            target: AnyObject? = nil, action: Selector? = nil) {
        self.init(labels: titles, trackingMode: .selectOne, target: target, action: action)
        selectedSegment = selected.flatMap { titles.indices.contains($0) ? $0 : nil } ?? -1
    }
}
