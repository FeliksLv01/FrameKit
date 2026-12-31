# Lists

Use the fixed-height initializer in the [README](../README.md) for a single cell type.
Use a `ListRow` subclass to render a complete row without a separate cell. Both paths
use the AppKit reuse pool and support single selection. Create and update views on the main actor.

## Mixed rows and measurement

```swift
import AppKit
import FrameKit

struct Entry: Identifiable, Equatable {
    let id: Int
    let title: String
    let isHeading: Bool
    let height: CGFloat
}

final class TextRow: ListRow {
    private lazy var label = Label()

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        label.frame = bounds.insetBy(dx: 12, dy: 0)
    }

    func bind(_ entry: Entry, size: CGFloat) {
        label.font = .systemFont(ofSize: size)
        label.stringValue = entry.title
    }
}

@MainActor
func makeList() -> ListView<Entry, ListRow> {
    let heading = ListItem<Entry>(variant: "heading", make: { TextRow() }) {
        $0.bind($1, size: 16)
    }
    let body = ListItem<Entry>(make: { TextRow() }) { $0.bind($1, size: 13) }
    return ListView<Entry, ListRow>(height: { entry, _ in entry.height }) {
        $0.isHeading ? heading : body
    }
}
```

Build descriptors once. Each concrete row class has its own reuse identifier.
Use a variant for different layouts within a class. Bind all mutable state and cancel
outstanding work in `prepareForReuse()`. Avoid strong captures of the list in closures.

The height closure receives a model and the available width in points. AppKit may
request heights for offscreen rows. Keep the closure cheap, ideally returning a
precomputed value. FrameKit caches measurements by ID and invalidates changed entries
and width changes. Call `list.invalidateHeights(at: IndexSet(integer: index))` when
external measurements change. For uniform rows, set `list.rowHeight` instead.

## Updates and selection

Use immutable models with stable, unique IDs. Equality must cover every value used
in rendering, row type selection and measurement. Use `list.apply(next)` for normal updates.
Selection follows the ID and snapshot changes do not invoke `onSelection`.

```swift
let previous = list.models
let change = await Task.detached {
    ListTransition(from: previous, to: next)
}.value
list.apply(change, anchor: .top, animation: .effectFade)
```

Prepare large transitions off the main actor with Sendable models. Discard obsolete
requests before applying them. If the source snapshot differs from the displayed one,
the list recomputes the delta against the current models and still applies the supplied target.
The animation option controls insertions and removals. Omit it during rapid paging.

Common prefixes and suffixes allow a linear scan for a page or a contiguous edit.
Mixed reorders use a longest increasing subsequence of old offsets to minimize moves.
Removals refer to the old snapshot. Insertions and updates refer to the new one.
A moved item is removed and reinserted. Equal snapshots do no view work.

## Scrolling and paging

```swift
list.apply(history, anchor: .top)
list.apply(incoming, anchor: .bottomIfAtEnd(tolerance: 8))
list.scroll(to: 42, position: .center, animated: true)
```

The default anchor preserves the first surviving visible row and its offset.
Use `.bottom` for the lower edge of the visible rows, `.item(id)` for a particular row,
or `.none` to leave positioning to AppKit. Positions are clamped to the scrollable range.
A positive scroll offset increases the document's visible origin.

Set `prefetchRows` and install `onPrefetch` to receive `.top` and `.bottom` on the main
queue. A short list can request both edges. Each edge fires once until it leaves the
threshold or the boundary ID changes. Call `resetPrefetch(.top)` to retry a failed load.
The caller owns requests, in-flight guards and end-of-data flags. Populate an empty
list explicitly. Use `visibleRows` to inspect the current range.
