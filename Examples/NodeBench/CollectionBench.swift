import AppKit
import FrameKitNode
import FrameKitYoga

private struct Record: Sendable, Equatable, Identifiable {
    let id: Int
    let text: String
}

@MainActor
func collectionBenchmark(preload: Bool) {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 680), styleMask: .borderless,
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let engine = YogaLayout()
    let tuning = CollectionRange(maxOffscreenItems: preload ? 32 : 0)
    let feed = CollectionNode<Record>(tuning: tuning) { record, viewport, scale in
        var plan = NodePlan(.column, spacing: 4, children: [
            .text("Team \(record.id)", font: .systemFont(ofSize: 14, weight: .semibold)),
            .text(record.text, lines: 0)
        ])
        plan.style.padding = Insets(horizontal: 14, vertical: 8)
        return CollectionCell(plan: plan, engine: engine, constrainedTo: CGSize(width: viewport.width, height: CGFloat.infinity),
                              scale: scale, rasterized: true)
    }
    window.contentView = feed
    window.displayIfNeeded()
    let records = (0..<1000).map {
        Record(id: $0, text: String(repeating: "Design update · 更新 \($0) ", count: 1 + $0 % 6))
    }
    feed.apply(sections: records.map { CollectionSection(id: String($0.id), items: [$0]) })
    let deadline = Date().addingTimeInterval(10)
    while (feed.isProcessingUpdates || feed.visibleIDs.isEmpty) && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.005))
    }
    precondition(!feed.visibleIDs.isEmpty)
    var times: [Double] = []
    var entering = 0, ready = 0, peak = 0
    for step in 0..<360 {
        let old = Set(feed.visibleIDs)
        let y = CGFloat(step < 220 ? step : 440 - step) * 36
        let start = CACurrentMediaTime()
        autoreleasepool {
            feed.contentView.scroll(to: NSPoint(x: 0, y: y))
            feed.reflectScrolledClipView(feed.contentView)
            feed.refreshRanges()
            window.displayIfNeeded()
            CATransaction.flush()
        }
        let elapsed = (CACurrentMediaTime() - start) * 1000
        if step >= 30 {
            times.append(elapsed)
            peak = max(peak, feed.ranges.activeIDs.count)
            for id in feed.visibleIDs where !old.contains(id) {
                entering += 1
                if feed.node(for: id)?.layer?.contents != nil { ready += 1 }
            }
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.002))
    }
    times.sort()
    precondition(entering > 0)
    print(preload ? "Pre-render" : "Visible only",
          String(format: "sync p50 %.3f ms   p95 %.3f ms   p99 %.3f ms", times[times.count / 2],
                 times[times.count * 95 / 100], times[times.count * 99 / 100]),
          "ready on entry \(ready)/\(entering)   peak active \(peak)")
}
