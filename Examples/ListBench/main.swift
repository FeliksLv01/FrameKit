import AppKit
import FrameKit

struct Record: Identifiable, Equatable {
    let id: Int
    var revision = 0
}

@MainActor
func sample() -> [Double] {
    let rect = CGRect(x: 0, y: 0, width: 360, height: 640)
    let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    var makes = 0, binds = 0
    let list = ListView<Record, Label>(rowHeight: 40, make: {
        makes += 1
        return Label()
    }) { label, record in
        binds += 1
        label.stringValue = "Row \(record.id) · \(record.revision)"
    }
    list.frame = rect
    window.contentView = list
    let table = list.documentView as! NSTableView
    var records = (0..<10_000).map { Record(id: $0) }
    func flush() {
        window.displayIfNeeded()
        CATransaction.flush()
    }
    func timed(_ body: () -> Void) -> Double {
        let start = CACurrentMediaTime()
        body()
        flush()
        return 1_000 * (CACurrentMediaTime() - start)
    }
    let initial = timed { list.apply(records) }
    table.scroll(CGPoint(x: 0, y: table.rect(ofRow: 5_000).minY + 3))
    flush()
    var steps: [Double] = []
    for _ in 0..<240 {
        steps.append(timed { table.scroll(CGPoint(x: 0, y: table.visibleRect.minY + 10)) })
    }
    steps.sort()
    let before = binds
    var pages: [Double] = [], edits: [Double] = []
    for i in 1...24 {
        let page = (0..<40).map { Record(id: $0 - i * 40) }
        records.insert(contentsOf: page, at: 0)
        pages.append(timed { list.apply(records) })
        records[5_063 + i * 40].revision += 1
        edits.append(timed { list.apply(records) })
    }
    precondition(binds > 0 && table.numberOfRows == records.count)
    precondition(abs(table.rect(ofRow: 5_060 + 24 * 40).minY + 3 - table.visibleRect.minY) < 1)
    return [initial, steps[228], pages.sorted()[12], pages.sorted()[22], edits.sorted()[12],
            Double(makes), Double(binds - before)]
}

_ = NSApplication.shared
_ = sample()
let runs = (0..<9).map { _ in autoreleasepool { sample() } }
let names = ["initial ms", "scroll p95 ms", "prepend ms", "prepend p95 ms", "edit ms", "made", "page + edit binds"]
for (i, name) in names.enumerated() {
    print(name, String(format: "%.4f", runs.map { $0[i] }.sorted()[4]))
}
