import AppKit
import Testing
import FrameKit

private final class Flipped: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class Receiver: NSObject {
    var count = 0
    @objc func activate(_ sender: Any?) { count += 1 }
}

@MainActor
@Suite(.serialized)
struct FrameKitTests {
    init() { _ = NSApplication.shared }

    @Test func hiddenSiblingsCollapseAndReturn() {
        let parent = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 60))
        let title = Label(text: "Document")
        let badge = Badge(text: "12")
        parent.addSubview(title)
        parent.addSubview(badge)
        let row = Row(spacing: 5) {
            Item(title, width: .fill)
            Item(nil)
            Item(badge)
        }
        row.layout(in: parent)
        let initial = title.frame
        #expect(initial.maxX < badge.frame.minX)
        badge.isHidden = true
        row.layout(in: parent)
        #expect(title.frame.width == parent.bounds.width)
        badge.isHidden = false
        row.layout(in: parent)
        #expect(title.frame == initial)
        #expect(parent.subviews.count == 2)
    }

    @Test(arguments: [true, false])
    func columnPreservesReadingOrder(flipped: Bool) {
        let parent = flipped ? Flipped() : NSView()
        let top = Label(text: "A")
        let bottom = Label(text: "B")
        let plan = Column(height: .fill) {
            Row { Item(top) }
            Spacer()
            Item(bottom)
        }
        plan.layout(in: parent, rect: CGRect(x: 0, y: 10, width: 200, height: 90))
        #expect((top.frame.midY < bottom.frame.midY) == flipped)
        #expect(!top.frame.intersects(bottom.frame))
    }

    @Test func narrowRowStaysWithinBounds() {
        let parent = NSView()
        let items = [NSView(), NSView(), NSView()]
        let row = Row(height: .fill, spacing: 12) {
            Item(items[0], width: 30, height: 20)
            Item(items[1], width: .fill, height: 20)
            Item(items[2], width: 10, height: 20)
        }
        for width in [0, 10, 40, 50, 120] {
            parent.setFrameSize(CGSize(width: width, height: 20))
            row.layout(in: parent)
            #expect(items.allSatisfy { $0.frame.minX >= 0 && $0.frame.maxX <= parent.bounds.maxX })
            #expect(items[0].frame.maxX <= items[2].frame.minX)
        }
    }

    @Test func flexibleItemsShareSpaceAfterFixedSpacer() {
        let parent = NSView(frame: CGRect(x: 0, y: 0, width: 100, height: 44))
        let a = NSView()
        let b = NSView()
        let layout = Row {
            Item(a, width: .fill, height: 10)
            Spacer(20)
            Item(b, width: .fill, height: 10)
        }
        layout.layout(in: parent)
        #expect(a.frame.width == b.frame.width)
        #expect(b.frame.minX - a.frame.maxX == 20)
    }

    @Test func wrappingAndGridReflow() {
        let parent = Flipped(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let cells = [NSView(), NSView(), NSView()]
        for columns in [nil, 2] as [Int?] {
            let flow = Flow(columns: columns, spacing: 4) {
                for cell in cells { Item(cell, width: 40, height: 20) }
            }
            let total = flow.height(for: parent.bounds.width)
            #expect(total == flow.layout(in: parent))
            #expect(cells[2].frame.minY > cells[0].frame.minY)
            cells[1].isHidden = true
            #expect(flow.layout(in: parent) < total)
            #expect(cells[0].frame.minY == cells[2].frame.minY)
            cells[1].isHidden = false
        }
    }

    @Test func reuseReshapesTextAndUpdatesAccessibility() {
        let label = Label(text: "Long • 研发 👋 123")
        let original = label.naturalWidth
        label.stringValue = "a"
        #expect(label.naturalWidth < original)
        #expect(label.accessibilityValue() as? String == "a")
        let small = label.naturalWidth
        label.font = .systemFont(ofSize: 32)
        #expect(label.naturalWidth > small)
        label.stringValue = ""
        #expect(label.naturalWidth == 0)
        #expect(label.accessibilityValue() as? String == "")
    }

    @Test func selectionSurvivesPrependingAndRebinding() throws {
        struct Record: Identifiable, Equatable {
            let id: Int
            let name: String
        }
        let list = ListView<Record, Label>(rowHeight: 22, make: { Label() }) { $0.stringValue = $1.name }
        list.frame = CGRect(x: 0, y: 0, width: 220, height: 120)
        let records = (1...100).map { Record(id: $0, name: String($0)) }
        list.apply(records)
        list.select(4)
        let table = try #require(list.documentView as? NSTableView)
        table.scroll(CGPoint(x: 0, y: table.rect(ofRow: 20).minY + 3))
        let y = table.visibleRect.minY
        #expect(y > 0)
        var next = [Record(id: 0, name: "First")] + records
        list.apply(next)
        #expect(list.selection == 4)
        #expect(table.visibleRect.minY == y + table.rowHeight)
        next[4] = Record(id: 4, name: "Updated")
        list.apply(next)
        #expect(list.selection == 4)
        let cell = try #require(table.view(atColumn: 0, row: 4, makeIfNecessary: true) as? Label)
        #expect(cell.stringValue == "Updated")
        list.apply([])
        #expect(list.selection == nil)
    }

    @Test func nativeActionsAndRangeLimits() {
        let receiver = Receiver()
        let button = Button(frame: .zero)
        button.target = receiver
        button.action = #selector(Receiver.activate(_:))
        button.performClick(nil)
        button.isEnabled = false
        button.performClick(nil)
        #expect(receiver.count == 1)
        let progress = ProgressView(style: .ring)
        progress.fraction = 1.5
        #expect(progress.fraction == 1)
        progress.fraction = .nan
        #expect(progress.fraction == 0)
        #expect(Slider(1...3, value: 7).doubleValue == 3)
    }

    @Test func typedInputsAndChoicesPreserveTheirNativeAPI() {
        let search = SearchField(placeholder: "Search")
        search.sendsSearchStringImmediately = true
        #expect(search.sendsSearchStringImmediately)
        let password: NSSecureTextField = SecureField(placeholder: "Password")
        #expect(password.placeholderString == "Password")
        let token = TokenField(placeholder: "People")
        token.tokenizingCharacterSet = .whitespaces
        #expect(token.tokenizingCharacterSet == .whitespaces)
        let choices = SegmentedControl(["One", "Two"], selected: 1)
        #expect(choices.selectedSegment == 1)
        #expect(SegmentedControl([], selected: 1).selectedSegment == -1)
        let options = PopUpButton(["A", "A", "B"], selected: 1)
        #expect(options.indexOfSelectedItem == 1)
        #expect(options.numberOfItems == 3)
        #expect(CheckBox("Enable", selected: true).state == .on)
        #expect(Switch(label: "Notify", isOn: false).state == .off)
    }

    @Test func nestedMenuPreservesActionTargetAndAvailability() throws {
        let receiver = Receiver()
        let action = #selector(Receiver.activate(_:))
        let menu = Menu([.group("Edit", [
            .item("Apply", target: receiver, action: action, checked: true),
            .separator,
            .item("Remove", target: receiver, action: action, enabled: false)
        ])])
        let group = try #require(menu.item(withTitle: "Edit")?.submenu)
        let apply = try #require(group.item(withTitle: "Apply"))
        #expect(apply.state == .on)
        #expect(group.item(withTitle: "Remove")?.isEnabled == false)
        group.performActionForItem(at: group.index(of: apply))
        #expect(receiver.count == 1)
    }

    @Test func customControlsKeepNativeBehavior() {
        let receiver = Receiver()
        let button = ActionButton(title: "Save", target: receiver, action: #selector(Receiver.activate(_:)))
        button.performClick(nil)
        #expect(receiver.count == 1)
        let bar = ProgressBar()
        bar.update(fraction: nil)
        #expect(bar.isIndeterminate)
        bar.update(fraction: 0.6)
        #expect(!bar.isIndeterminate)
        #expect(bar.doubleValue == 0.6)
        let drawing = Canvas(frame: .zero)
        #expect(!drawing.wantsUpdateLayer)
        let surface = Surface(frame: .zero)
        #expect(surface.wantsUpdateLayer)
        let stack = StackView([button, bar], axis: .vertical, spacing: 6)
        #expect(stack.arrangedSubviews.count == 2)
        let scroll = ScrollView(frame: .zero)
        scroll.documentView = stack
        #expect(scroll.documentView === stack)
    }
}
