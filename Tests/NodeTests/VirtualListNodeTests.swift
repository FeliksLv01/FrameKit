import AppKit
import FrameKitNode
import Testing

@MainActor
@Suite(.serialized)
struct VirtualListNodeTests {
    private final class Document: NSView {
        override var isFlipped: Bool { true }
    }

    private final class RowController: NSViewController {
        override func loadView() { view = NSView(frame: .zero) }
    }

    private typealias List = VirtualListNode<Int, RowController>
    private typealias Layout = VirtualListLayout<Int>

    init() { _ = NSApplication.shared }

    private func layout(_ ids: [Int]) -> Layout {
        Layout(rows: ids.map { .init(id: $0, height: 20) }, width: 100)
    }

    private func viewport(_ y: CGFloat, height: CGFloat = 40) -> CGRect {
        CGRect(x: 0, y: y, width: 100, height: height)
    }

    @Test func preparedViewsCanBeReassignedAtTheViewportBoundary() {
        let document = Document(frame: viewport(0, height: 100))
        let first = NodeView(root: CellNode())
        let second = NodeView(root: CellNode())
        let list = VirtualListNode<Int, NodeView>(documentView: document, recycleLimit: 0)
        list.makeItem = { $0.isMultiple(of: 2) ? first : second }
        list.update(layout: layout([10, 20, 30]), viewport: viewport(0))
        list.scroll(to: viewport(20))
        #expect(list.item(at: 1) === second)
        #expect(list.item(at: 2) === first)
        #expect(first.superview === document)
        #expect(first.frame.minY == second.frame.maxY)
        list.scroll(to: .zero)
        #expect(document.subviews.isEmpty)
    }

    @Test func prependKeepsIdentitiesAndUpdatesChangedRowsInNewCoordinates() throws {
        let document = Document(frame: viewport(0, height: 500))
        let overlay = NSView(frame: document.bounds)
        document.addSubview(overlay)
        let list = List(documentView: document)
        var bindings: [Int] = []
        var retired: [RowController] = []
        list.makeItem = { _ in RowController() }
        list.bind = { item, index in
            #expect(item.view.superview === document)
            bindings.append(index)
        }
        list.unbind = { retired.append($0) }
        list.update(layout: layout([5, 6, 7]), viewport: viewport(0))
        let five = try #require(list.item(at: 0))
        let six = try #require(list.item(at: 1))
        var next = layout([3, 4, 5, 6, 7])
        next.updateHeights([2: 14])
        list.update(layout: next, viewport: viewport(40, height: 34), changed: [2])
        #expect(bindings == [0, 1, 2])
        #expect(retired.isEmpty)
        #expect(list.mountedIndices == [2, 3])
        #expect(list.item(at: 2) === five)
        #expect(list.item(at: 3) === six)
        #expect(five.view.frame == next.frame(at: 2))
        #expect(six.view.frame == next.frame(at: 3))
        #expect(document.subviews.last === overlay)
        #expect(document.frame == viewport(0, height: 500))

        list.update(layout: layout([6, 5]), viewport: viewport(0), changed: [0], reloaded: [0])
        #expect(retired.count == 1)
        #expect(retired.first === six)
        #expect(six.view.superview == nil)
        #expect(list.item(at: 0) !== six)
        #expect(list.item(at: 1) === five)
        #expect(bindings == [0, 1, 2, 0])
        list.update(layout: layout([]), viewport: viewport(0))
        #expect(list.mountedIndices.isEmpty)
        #expect(retired.count == 3)
        #expect(document.subviews == [overlay])
    }

    @Test func scrollingTouchesOnlyEnteringAndLeavingRowsAndSkipsCollapsedRows() throws {
        let document = Document(frame: viewport(0))
        let list = List(documentView: document)
        var bindings: [Int] = []
        var retired = 0
        list.makeItem = { _ in RowController() }
        list.bind = { _, index in bindings.append(index) }
        list.unbind = { _ in retired += 1 }
        var rows = layout(Array(0..<100))
        rows.updateHeights([1: 0])
        list.update(layout: rows, viewport: viewport(0))
        let retained = try #require(list.item(at: 2))
        #expect(list.mountedIndices == [0, 2])
        list.scroll(to: viewport(2, height: 36))
        list.scroll(to: viewport(20))
        #expect(list.item(at: 2) === retained)
        #expect(bindings == [0, 2, 3])
        #expect(retired == 1)
        list.scroll(to: viewport(1_000))
        #expect(list.mountedIndices == [51, 52])
        #expect(retained.view.superview == nil)
        list.scroll(to: viewport(0))
        #expect(list.mountedIndices == [0, 2])
        #expect(document.subviews.count == 2)
        #expect(bindings == [0, 2, 3, 51, 52, 0, 2])
        list.scroll(to: .zero)
        #expect(retired == bindings.count)
        #expect(document.subviews.isEmpty)
    }

    @Test func reuseIsKeyedBoundedAcrossTypesAndCanBePurged() throws {
        let document = Document(frame: viewport(0))
        let list = List(documentView: document, recycleLimit: 1)
        var created = 0
        list.makeItem = { [unowned list] index in
            list.dequeue(index.isMultiple(of: 2) ? "even" : "odd") {
                created += 1
                return RowController()
            }
        }
        list.update(layout: layout([0, 1, 2, 3]), viewport: viewport(0, height: 20))
        let even = try #require(list.item(at: 0))
        list.scroll(to: viewport(40, height: 20))
        #expect(list.item(at: 2) === even)
        list.scroll(to: viewport(60, height: 20))
        let odd = try #require(list.item(at: 3))
        #expect(odd !== even)
        list.scroll(to: .zero)
        list.scroll(to: viewport(0, height: 20))
        #expect(created == 3)
        #expect(list.item(at: 0) !== even)
        list.scroll(to: .zero)
        list.clearRecycledItems()
        list.scroll(to: viewport(0, height: 20))
        #expect(created == 4)
    }

    @Test func nestedLayoutReplacementStopsUsingStaleIndices() {
        let document = Document(frame: viewport(0))
        let list = List(documentView: document)
        var bindings: [Int] = []
        list.makeItem = { _ in RowController() }
        list.bind = { [unowned list] _, index in
            bindings.append(index)
            if bindings.count == 1 {
                list.update(layout: self.layout([9]), viewport: self.viewport(0))
            }
        }
        list.update(layout: layout([1, 2, 3]), viewport: viewport(0))
        #expect(bindings == [0, 0])
        #expect(list.mountedIndices == [0])
        #expect(document.subviews.count == 1)

        list.unbind = { [weak list] _ in list?.scroll(to: self.viewport(40, height: 20)) }
        list.update(layout: layout([9, 10, 11]), viewport: viewport(0, height: 20))
        list.scroll(to: viewport(20, height: 20))
        #expect(list.mountedIndices == [2])
        #expect(document.subviews.count == 1)
    }

    @Test func nodeDetachesOnReleaseAndDoesNotRetainTheDocument() {
        weak var reference: Document?
        var list: List?
        autoreleasepool {
            var document: Document? = Document(frame: viewport(0))
            reference = document
            list = List(documentView: document!)
            var retired = 0
            list?.makeItem = { _ in RowController() }
            list?.unbind = { _ in retired += 1 }
            list?.update(layout: layout([1, 2]), viewport: viewport(0))
            list = nil
            #expect(document?.subviews.isEmpty == true)
            #expect(retired == 2)
            list = List(documentView: document!)
            document = nil
        }
        #expect(reference == nil)
        #expect(list?.mountedIndices.isEmpty == true)
    }
}
