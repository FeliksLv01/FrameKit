import AppKit
import FrameKit

final class Gallery: View {
    private struct Document: Equatable, Identifiable {
        let id: Int
        let name: String
    }

    private lazy var heading = Label(text: "Documents", font: .systemFont(ofSize: 23, weight: .bold))
    private lazy var badge = Badge(text: "24", color: .controlAccentColor)
    private lazy var filter = SearchField(placeholder: "Filter documents")
    private lazy var tabs = SegmentedControl(["All", "Favorites"], selected: 0, target: self, action: #selector(refresh))
    private lazy var ring = ProgressView(style: .ring)
    private lazy var progress = ProgressView()
    private lazy var slider = Slider(0...1, value: 0.65, target: self, action: #selector(updateProgress))
    private lazy var separator = Separator()
    private lazy var add: Button = {
        let button = Button(frame: .zero)
        button.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "Add document")
        button.imagePosition = .imageOnly
        button.normal = .init(fill: .controlAccentColor, tint: .white)
        button.hover = .init(fill: .selectedControlColor, tint: .labelColor)
        button.target = self
        button.action = #selector(insert)
        return button
    }()
    private lazy var list = ListView<Document, DocumentRow>(rowHeight: 38, make: { DocumentRow() }) { cell, doc in
        cell.name.stringValue = doc.name
        cell.star.isHidden = !doc.id.isMultiple(of: 3)
    }
    private lazy var plan = Column(height: .fill, spacing: 14) {
        Row(height: 36, spacing: 8) {
            Item(heading)
            Item(badge)
            Spacer()
            Item(add, width: 30, height: 30)
        }
        Row(height: 28, spacing: 12) {
            Item(filter, width: .fill)
            Item(tabs)
        }
        Item(list, width: .fill, height: .fill)
        Item(separator, width: .fill, height: 1)
        Row(height: 28, spacing: 12) {
            Item(ring)
            Item(progress, width: .fill)
            Item(slider, width: 120)
        }
    }
    private var total = 24

    override init(frame: CGRect) {
        super.init(frame: frame)
        fill = .windowBackgroundColor
        for view in [heading, badge, add, filter, tabs, list, separator, ring, progress, slider] as [NSView] {
            addSubview(view)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: NSControl.textDidChangeNotification, object: filter)
        refresh()
        updateProgress()
    }

    override func layout() {
        super.layout()
        plan.layout(in: self, rect: bounds.insetBy(dx: 22, dy: 22))
    }

    @objc private func insert() {
        total += 1
        refresh()
    }

    @objc private func refresh() {
        let rows = (1...total).reversed().map { Document(id: $0, name: "Document \($0)") }.filter {
            (tabs.selectedSegment != 1 || $0.id.isMultiple(of: 3)) &&
                (filter.stringValue.isEmpty || $0.name.localizedCaseInsensitiveContains(filter.stringValue))
        }
        list.apply(rows)
        badge.stringValue = String(rows.count)
        needsLayout = true
    }

    @objc private func updateProgress() {
        ring.fraction = slider.doubleValue
        progress.fraction = slider.doubleValue
    }
}

final class DocumentRow: View {
    lazy var name = Label()
    lazy var star = ImageView(symbol: "star.fill", tint: .systemOrange)
    private lazy var icon = ImageView(symbol: "doc.text", tint: .secondaryLabelColor)
    private lazy var plan = Row(spacing: 10) {
        Item(icon, width: 18, height: 18)
        Item(name, width: .fill)
        Item(star, width: 16, height: 16)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(icon)
        addSubview(name)
        addSubview(star)
    }

    override func layout() {
        super.layout()
        plan.layout(in: self, rect: bounds.insetBy(dx: 8, dy: 0))
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
let rect = CGRect(x: 0, y: 0, width: 480, height: 580)
let window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
window.title = "FrameKit"
window.contentMinSize = CGSize(width: 360, height: 300)
window.contentView = Gallery(frame: rect)
window.center()
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
app.run()
