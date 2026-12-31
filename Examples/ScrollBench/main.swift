import AppKit
import FrameKit

@MainActor
func sample(native: Bool) -> (total: Double, p95: Double) {
    let rect = CGRect(x: 0, y: 0, width: 360, height: 680)
    let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let document = NSView(frame: CGRect(x: 0, y: 0, width: rect.width, height: 128 * 60))
    document.wantsLayer = true
    let scroll = ScrollView(document)
    scroll.hasVerticalScroller = false
    scroll.frame = rect
    window.contentView = scroll
    let strings = (0..<128).map { i in
        ["Project \(i) 👋", "12:\(i % 60)", "更新 · Report \(i) — a long sentence with a truncated ending"]
    }
    let pool = (0..<18).map { index in
        let row = NSView(frame: CGRect(x: 0, y: index * 60, width: 360, height: 60))
        row.wantsLayer = true
        document.addSubview(row)
        for (column, size) in [14.0, 11.0, 13.0].enumerated() {
            let field: NSView
            if native {
                let text = NSTextField(labelWithString: "")
                text.font = .systemFont(ofSize: size)
                text.lineBreakMode = .byTruncatingTail
                text.maximumNumberOfLines = 1
                field = text
            } else {
                field = Label(size: size)
            }
            field.frame = CGRect(x: column == 1 ? 268 : 40, y: column == 2 ? 8 : 32,
                                 width: column == 1 ? 80 : 218, height: 20)
            row.addSubview(field)
        }
        return row
    }

    func bind(_ index: Int) {
        let row = pool[index % pool.count]
        row.setFrameOrigin(CGPoint(x: 0, y: index * 60))
        for (column, field) in row.subviews.enumerated() {
            let text = strings[index][column]
            if let label = field as? Label { label.stringValue = text }
            else { (field as! NSTextField).stringValue = text }
        }
    }

    for index in pool.indices { bind(index) }
    window.displayIfNeeded()
    CATransaction.flush()
    var durations = [Double]()
    for step in 1...630 {
        let start = CACurrentMediaTime()
        autoreleasepool {
            if step.isMultiple(of: 6) { bind(step / 6 + 17) }
            scroll.contentView.scroll(to: CGPoint(x: 0, y: step * 10))
            scroll.reflectScrolledClipView(scroll.contentView)
            window.displayIfNeeded()
            CATransaction.flush()
        }
        durations.append(1000 * (CACurrentMediaTime() - start))
    }
    precondition(document.visibleRect.minY == 6300)
    for index in 105..<116 {
        let row = pool[index % pool.count]
        precondition(row.frame.minY == CGFloat(index * 60))
        for (column, field) in row.subviews.enumerated() {
            let value = (field as? Label)?.stringValue ?? (field as! NSTextField).stringValue
            precondition(value == strings[index][column])
        }
    }
    return (durations.reduce(0, +), durations.sorted()[598])
}

_ = NSApplication.shared
var samples = [[(total: Double, p95: Double)]](repeating: [], count: 2)
for run in 0..<12 {
    for offset in 0..<2 {
        let index = (run + offset) % 2
        let result = autoreleasepool { sample(native: index == 1) }
        if run > 0 { samples[index].append(result) }
    }
}
for (index, data) in samples.enumerated() {
    print(index == 0 ? "Label" : "NSTextField", "median total ms", data.map(\.total).sorted()[5],
          "median step p95 ms", data.map(\.p95).sorted()[5])
}
