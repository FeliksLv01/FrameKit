import AppKit
import FrameKit
import Testing

private struct Entry: Identifiable, Equatable {
    let id: Int
    var detail = false
}

private final class TitleRow: ListRow { var value: Entry? }
private final class DetailRow: ListRow { var value: Entry? }

@Suite(.serialized)
@MainActor
struct ListTests {
    private let entries = (0..<100).map { Entry(id: $0) }
    private let frame = CGRect(x: 0, y: 0, width: 300, height: 140)
    init() { _ = NSApplication.shared }

    private func fixedList() -> ListView<Entry, Label> {
        let list = ListView<Entry, Label>(rowHeight: 20, make: { Label() }) {
            $0.stringValue = "\($1.id) \($1.detail)"
        }
        list.frame = frame
        list.apply(entries)
        return list
    }

    @Test func transitionReconstructsTargetAfterMixedChanges() {
        for seed in 1...60 {
            let old = entries.filter { ($0.id + seed) % 5 != 0 }
            let next = entries.filter { ($0.id + seed) % 7 != 0 }
                .sorted { ($0.id * seed) % 101 < ($1.id * seed) % 101 }
                .map { Entry(id: $0.id, detail: $0.id.isMultiple(of: 3)) }
            let change = ListTransition(from: old, to: next)
            var result = old
            for i in change.removed.reversed() { result.remove(at: i) }
            for i in change.inserted { result.insert(next[i], at: i) }
            for i in change.updated { result[i] = next[i] }
            #expect(result == next)
            #expect(change.updated.isDisjoint(with: change.inserted))
        }
    }

    @Test func staleTransitionAndSelectionAcrossReorder() throws {
        let list = fixedList()
        let table = try #require(list.documentView as? NSTableView)
        list.select(30)
        var events = 0
        list.onSelection = { _ in events += 1 }
        var next = Array(entries.reversed())
        next[69].detail = true
        let prepared = ListTransition(from: entries, to: next)
        list.apply(Array(entries.dropLast(10)))
        list.apply(prepared, anchor: .item(30))
        #expect(list.selection == 30)
        #expect(table.selectedRow == 69)
        #expect(events == 0)
        let label = try #require(table.view(atColumn: 0, row: 69, makeIfNecessary: true) as? Label)
        #expect(label.stringValue == "30 true")
        list.apply(next.filter { $0.id != 30 })
        #expect(list.selection == nil)
    }

    @Test func rowTypeCanChangeAtStableID() throws {
        let title = ListItem<Entry>(make: { TitleRow() }) { $0.value = $1 }
        let detail = ListItem<Entry>(make: { DetailRow() }) { $0.value = $1 }
        let list = ListView<Entry, ListRow>(rowHeight: 20) { $0.detail ? detail : title }
        list.frame = frame
        let table = try #require(list.documentView as? NSTableView)
        list.apply(entries)
        let first = try #require(table.rowView(atRow: 0, makeIfNecessary: true) as? TitleRow)
        #expect(first.value == entries[0])
        var updated = entries
        updated[0].detail = true
        list.apply(updated)
        let replacement = try #require(table.rowView(atRow: 0, makeIfNecessary: true) as? DetailRow)
        #expect(replacement.value == updated[0])
        #expect(table.view(atColumn: 0, row: 0, makeIfNecessary: false) == nil)
    }

    @Test func variableHeightCacheAndAnchor() throws {
        var calls: [Int: Int] = [:]
        var extra: CGFloat = 0
        let list = ListView<Entry, Label>(height: { entry, width in
            calls[entry.id, default: 0] += 1
            return (entry.detail ? 60 : 20) + (entry.id == 1 ? extra : 0) + (width < 230 ? 10 : 0)
        }, make: { Label() }) { _, _ in }
        list.frame = frame
        list.layoutSubtreeIfNeeded()
        list.apply(entries)
        let table = try #require(list.documentView as? NSTableView)
        #expect(list.scroll(to: 40, position: .top, offset: 5))
        let offset = table.rect(ofRow: 40).minY - table.visibleRect.minY
        #expect(offset == -5)
        let original = calls[10]
        var changed = entries
        changed[2].detail = true
        list.apply([Entry(id: -1)] + changed)
        #expect(table.rect(ofRow: 3).height == 60)
        #expect(table.rect(ofRow: 41).minY - table.visibleRect.minY == offset)
        extra = 25
        list.invalidateHeights(at: IndexSet(integer: 2))
        #expect(table.rect(ofRow: 2).height == 45)
        #expect(table.rect(ofRow: 41).minY - table.visibleRect.minY == offset)
        #expect(calls[10] == original)
        list.frame.size.width = 200
        list.layoutSubtreeIfNeeded()
        #expect(table.rect(ofRow: 3).height == 70)
        #expect(table.rect(ofRow: 41).minY - table.visibleRect.minY == offset)
    }

    @Test func followBottomOnlyWhilePinnedAndKeepPartialRows() throws {
        let list = fixedList()
        let table = try #require(list.documentView as? NSTableView)
        list.scroll(to: 99, position: .bottom)
        list.apply(entries + [Entry(id: 100)], anchor: .bottomIfAtEnd())
        #expect(list.visibleRows.last == 100)
        list.scroll(to: 40, position: .center)
        #expect(table.rect(ofRow: 40).midY == table.visibleRect.midY)
        list.apply(entries, anchor: .bottomIfAtEnd())
        #expect(table.rect(ofRow: 40).midY == table.visibleRect.midY)
        list.scroll(to: 40, position: .top, offset: 4)
        list.rowHeight = 32
        #expect(table.rect(ofRow: 40).minY - table.visibleRect.minY == -4)
        let last = try #require(list.visibleRows.last)
        let offset = table.rect(ofRow: last).maxY - table.visibleRect.maxY
        list.apply([Entry(id: -1)] + entries, anchor: .bottom)
        #expect(table.rect(ofRow: last + 1).maxY - table.visibleRect.maxY == offset)
    }

    @Test func pagingCoalescesAndRearmsAtBothEdges() async {
        let list = fixedList()
        var events: [ListEdge] = []
        list.prefetchRows = 2
        list.onPrefetch = { events.append($0) }
        await drainQueue()
        #expect(events == [.top])
        list.scroll(to: 1, position: .top)
        await drainQueue()
        #expect(events == [.top])
        list.scroll(to: 99, position: .bottom)
        await drainQueue()
        #expect(events == [.top, .bottom])
        list.scroll(to: 0, position: .top)
        await drainQueue()
        list.apply([Entry(id: -1)] + entries)
        await drainQueue()
        #expect(events == [.top, .bottom, .top, .top])
    }

    private func drainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

extension ListTests {
    @Test func disappearingAnchorKeepsNextVisibleItemStill() throws {
        let list = fixedList()
        let table = try #require(list.documentView as? NSTableView)
        list.scroll(to: 42, position: .top, offset: 6)
        let old = table.rect(ofRow: 43).minY - table.visibleRect.minY
        let next = [Entry(id: -1), Entry(id: -2)] + entries.filter { $0.id != 42 }
        list.apply(next)
        #expect(table.rect(ofRow: 44).minY - table.visibleRect.minY == old)
    }

    @Test func mixedRowsRecycleAcrossPagesAndRebindInPlace() throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var made = 0
        let title = ListItem<Entry>(make: { () -> TitleRow in made += 1; return TitleRow() }) { $0.value = $1 }
        let detail = ListItem<Entry>(make: { () -> DetailRow in made += 1; return DetailRow() }) { $0.value = $1 }
        let list = ListView<Entry, ListRow>(height: { entry, _ in entry.id.isMultiple(of: 2) ? 20 : 32 }) {
            $0.id.isMultiple(of: 2) ? title : detail
        }
        list.frame = frame
        window.contentView = list
        list.apply(entries)
        let table = try #require(list.documentView as? NSTableView)
        for id in stride(from: 0, to: 96, by: 6) {
            list.scroll(to: id, position: .top)
            window.displayIfNeeded()
            for index in list.visibleRows {
                let row = table.rowView(atRow: index, makeIfNecessary: true)
                let value = (row as? TitleRow)?.value ?? (row as? DetailRow)?.value
                #expect(value == entries[index])
            }
        }
        #expect(made < entries.count / 2)
        list.scroll(to: 42, position: .top)
        window.displayIfNeeded()
        let row = try #require(table.rowView(atRow: 42, makeIfNecessary: true) as? TitleRow)
        var next = entries
        next[42].detail = true
        list.apply(next)
        #expect(row.value == next[42])
        #expect(table.rowView(atRow: 42, makeIfNecessary: true) === row)
    }
}

extension ListTests {
    @Test func animatedBatchKeepsSelectionAndBindsTheNewContents() throws {
        let list = fixedList()
        list.select(3)
        let table = try #require(list.documentView as? NSTableView)
        var next = entries
        next.remove(at: 1)
        next.insert(Entry(id: 200), at: 10)
        next[2].detail = true
        list.apply(next, animation: [.effectFade])
        #expect(table.numberOfRows == next.count)
        #expect(list.selection == 3)
        let cell = try #require(table.view(atColumn: 0, row: 2, makeIfNecessary: true) as? Label)
        #expect(cell.stringValue == "3 true")
    }

    @Test func noRebindOrRemeasureOnUnchangedSnapshot() {
        var measurements = 0, bindings = 0
        let list = ListView<Entry, Label>(height: { _, _ in measurements += 1; return 32 },
                                         make: { Label() }) { _, _ in bindings += 1 }
        list.frame = frame
        list.apply(entries)
        list.layoutSubtreeIfNeeded()
        let initial = (measurements, bindings)
        list.apply(entries)
        list.apply(ListTransition(from: entries, to: entries))
        #expect(measurements == initial.0)
        #expect(bindings == initial.1)
    }
}
