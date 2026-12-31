import AppKit
import FrameKitNode
import FrameKitYoga

final class Conversation: CellNode {
    private lazy var avatar = ImageNode(symbol: "face.smiling", tint: .systemBlue)
    private lazy var title = TextNode("Design team", font: .systemFont(ofSize: 15, weight: .semibold))
    private lazy var time = TextNode("10:24", font: .systemFont(ofSize: 11))
    private lazy var badge = BadgeNode(count: 3)
    lazy var summary = TextNode("Updated the onboarding flow · 已更新")

    override init() {
        super.init()
        avatar.symbolConfiguration = .init(pointSize: 36, weight: .regular)
        time.textColor = .secondaryLabelColor
        summary.textColor = .secondaryLabelColor
        flex.direction(.row).alignItems(.center).padding(14).gap(12).define { row in
            row.addItem(avatar).size(40)
            row.addItem().grow(1).shrink(1).gap(4).define { column in
                column.addItem().direction(.row).gap(6).alignItems(.center).define { header in
                    header.addItem(title).grow(1).shrink(1)
                    header.addItem(time)
                }
                column.addItem().direction(.row).gap(6).alignItems(.center).define { body in
                    body.addItem(summary).grow(1).shrink(1)
                    body.addItem(badge)
                }
            }
        }
    }
}

@MainActor
func benchmark() {
    let row = Conversation()
    let engine = YogaLayout()
    let size = CGSize(width: 360, height: 72)
    let summaries = ["The latest draft is ready for review.", "Updated the onboarding flow · 已更新"]
    func sample(_ name: String, batch: Int = 1, _ run: (Int) -> NodeLayout) {
        var durations = [Double]()
        for index in 0..<1100 {
            autoreleasepool {
                let start = CACurrentMediaTime()
                var layout = run(index)
                for _ in 1..<batch { layout = run(index) }
                let duration = 1_000_000 * (CACurrentMediaTime() - start) / Double(batch)
                precondition(layout.size == size && layout.frames[row.summary.id]!.width > 0)
                if index >= 100 { durations.append(duration) }
            }
        }
        durations.sort()
        print(name, String(format: "p50 %.3f µs   p95 %.3f µs", durations[500], durations[950]))
    }
    sample("Rebuild Yoga tree + change summary") { i in
        row.summary.text = summaries[i % 2]
        return YogaLayout().layout(row.layoutInput(), size: size, scale: 2)
    }
    sample("Reuse Yoga tree + change summary  ") { i in
        row.summary.text = summaries[i % 2]
        return engine.layout(row.layoutInput(), size: size, scale: 2)
    }
    sample("Reuse unchanged layout            ", batch: 100) { _ in
        engine.layout(row.layoutInput(), size: size, scale: 2)
    }
}

@MainActor
func preview(_ path: String) throws {
    let rect = CGRect(x: 0, y: 0, width: 360, height: 72)
    let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let row = Conversation()
    row.rasterizesSubtree = CommandLine.arguments[1] == "--merged-preview"
    row.backgroundColor = .windowBackgroundColor
    let host = NodeView(root: row, engine: YogaLayout())
    window.contentView = host
    host.layoutNow()
    func ready(_ node: Node) -> Bool {
        if node.isRasterized { return node.layer?.contents != nil }
        if node is DisplayNode || node is ImageNode { return node.layer?.contents != nil }
        return node.subnodes.allSatisfy { ready($0) }
    }
    let deadline = Date().addingTimeInterval(3)
    while !ready(row), Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.005))
    }
    precondition(ready(row), "The row did not finish rendering")
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(rect.width * 2),
                                  pixelsHigh: Int(rect.height * 2), bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
    context.translateBy(x: 0, y: rect.height * 2)
    context.scaleBy(x: 2, y: -2)
    host.layer!.render(in: context)
    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

_ = NSApplication.shared
if CommandLine.arguments.contains("--collection") {
    let first = CommandLine.arguments.contains("--preload-first")
    collectionBenchmark(preload: first)
    collectionBenchmark(preload: !first)
} else if CommandLine.arguments.count == 3 && ["--preview", "--merged-preview"].contains(CommandLine.arguments[1]) {
    try preview(CommandLine.arguments[2])
} else {
    benchmark()
}
