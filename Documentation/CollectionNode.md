# CollectionNode

The 0.2.0 development version includes a macOS collection backed by
`NSCollectionView`. It supports heterogeneous cells, sections, incremental
updates, custom layouts and bounded pre-rendering. Link the products listed in
[Nodes](Nodes.md). The collection lives in `FrameKitNode`. Yoga is optional.

## Variable-height messages

The worker builds a value tree, measures it and prepares the collection
geometry. AppKit creates the live nodes on the main actor when their rows
enter the active range.

```swift
import AppKit
import FrameKit
import FrameKitNode
import FrameKitYoga

struct Message: Identifiable, Equatable, Sendable {
    let id: Int
    var sender: String
    var body: String
}

@MainActor
func makeTimeline(_ messages: [Message]) -> CollectionNode<Message> {
    let engine = YogaLayout()
    let timeline = CollectionNode<Message> { message, viewport, scale in
        var plan = NodePlan(.column, spacing: 4, children: [
            .text(message.sender, font: .systemFont(ofSize: 14, weight: .semibold)),
            .text(message.body, lines: 0)
        ])
        plan.style.padding = Insets(horizontal: 12, vertical: 8)
        return CollectionCell(plan: plan, engine: engine,
                              constrainedTo: CGSize(width: viewport.width, height: CGFloat.infinity),
                              scale: scale, rasterized: true)
    }
    timeline.frame = CGRect(x: 0, y: 0, width: 400, height: 680)
    timeline.apply(sections: messages.map {
        CollectionSection(id: String($0.id), items: [$0])
    }, anchor: .bottomIfAtEnd())
    return timeline
}
```

Use stable, unique section IDs. Item IDs must be unique across the entire
snapshot. Include every change that affects presentation in model equality.
The factory receives a value snapshot. Keep I/O, view access and shared
mutable state out of it. It can run for every item on first load and resize.
The collection retains the measured geometry and cell recipes for the
snapshot, so keep large media and live controls out of their captures.

### Custom cells

A premeasured row can return a typed `CollectionCell` directly. Each concrete
row type has its own reuse pool. Use a distinct `variant` if the same type
requires different factories, layout engines or control configurations.

```swift
final class MessageRow: CellNode {
    private lazy var title = TextNode()
    override init() {
        super.init()
        addSubnode(title)
    }

    override func layout() { title.frame = bounds.insetBy(dx: 12, dy: 6) }
    func bind(_ message: Message) { title.text = message.body }
}

@MainActor
func makeCompactList() -> CollectionNode<Message> {
    CollectionNode { message, viewport in
        CollectionCell(size: CGSize(width: viewport.width, height: 44),
                       make: { MessageRow() }, bind: { $0.bind(message) })
    }
}
```

Use a model enum and switch in the factory to mix separators, text, cards
and media. Bind all mutable state on reuse. `CellNode.didChangeSelection()`
and `isSelected` drive custom highlights. Use `ViewNode` for native focus,
text selection, editing or media. The native control is created on display
in the visible range.

## Updates and scrolling

- `apply(_:anchor:completion:)` accepts a flat array. `apply(sections:anchor:completion:)`
  accepts multiple sections. A superseded completion receives `false`.
- `performBatchUpdates` mutates the latest requested sections including pending
  edits. Insertions, removals and reorders use old and new coordinates.
  Reorders use removal and insertion. Unchanged models retain their recipes.
  Use `reload(_:anchor:)` for external size or content changes.
- `whenReady` waits for geometry and AppKit updates. Bitmaps may still be
  rendering. The default layout preserves the top surviving item's offset.
  Use `.item(id)` to pin a particular message or `.bottomIfAtEnd()` to
  follow new messages while already at the end.
- `scroll(to:position:offset:)`, `frame(for:)`, `indexPath(for:)`, `model(at:)`
  and `node(for:)` operate on the committed snapshot. Live nodes exist only
  inside the active range. `select(_:)` accepts stable IDs.
- The built-in layout supports either axis and `inverted: true` for newest-first
  data. It reverses visual order without flipping text. Supply a custom
  `NSCollectionViewLayout` for grids or other layouts. Custom layouts control
  ordering and report item frames. Flow layouts receive each recipe's size.
  Use `supplementaryView` with the native registration API for headers and footers.
- `clear()` immediately cancels outstanding submissions, clears visible content,
  drops prepared rows and invalidates pending fetch contexts. Call it before
  switching documents or accounts.

## Ranges and pre-rendering

`CollectionRange` uses viewport lengths ahead of and behind the current
scroll direction. Use `ranges.tuning` and `refreshRanges()` to change policy.
`CollectionRangeController` can also be used separately with a custom
container. Supply document-space elements intersecting the requested
rectangle, and mount the returned hosts for the visible IDs.

| State | Work |
| --- | --- |
| `.preload` | Bind the model. Start cancellable data loads here. |
| `.display` | Prepare geometry and pixels on the speculative queues. |
| `.visible` | Mount the same host, promote pending work and allow interaction. |
| `.inactive` | Cancel rendering, clear pixels and recycle the host. |

Override `CellNode.didChangeRange(from:)` and inspect `rangeState`. A fast
jump may skip intermediate states. Cancel model requests on exit and reuse.
Check the model ID and reuse generation before accepting late callbacks.
`visibleIDs` and `onVisibleItemsChanged` report viewport intersections.
Applications still decide whether their window is active and readable.

`maxOffscreenItems` caps speculative hosts. `displayByteLimit` estimates one
RGBA bitmap per offscreen frame at the window scale. It is a scheduling
budget, not a hard limit on process memory or multiple layer backing stores.
`ranges.trim()` drops offscreen hosts and pooled cells. The collection also
trims on memory pressure.

Set `predictionInterval: 0.060` on `CollectionRange` to anticipate 60 ms of
travel at the current scroll speed. The default is zero (disabled). Fast
movement extends the forward display range by up to one viewport within
the existing item and bitmap budgets. A direction change uses the new
velocity immediately. Jumps of a viewport or more reset the estimate.
`CollectionNode` restores the configured range after 100 ms without motion.
Standalone controllers apply this timeout on the next `update` call.

Set `rasterizesSubtree` on a static group to paint it into one bitmap. Child
nodes retain hit testing and accessibility. Native overlays, unsupported
image modes and uncontained overflow fall back to separate layers. Keep
frequently changing controls outside a large rasterized group, since any
change within it schedules a new bitmap for the whole group.

## Paging and measurement

`onBatchFetch` receives a physical edge and a single-use context. Finish
every request with `complete(hasMore:)`. The collection allows one request
per edge and suppresses duplicates while the same boundary stays in range.
Call `resetBatchFetching(_:)` to retry or reset an exhausted edge.

Run the [collection benchmark](../Examples/NodeBench/CollectionBench.swift)
from the repository root.

```sh
swift run -c release --package-path Examples NodeBench --collection
swift run -c release --package-path Examples NodeBench --collection --preload-first
```

Both passes use 1,000 variable-height sections in a borderless window.
The timer covers synchronous scrolling, range updates, AppKit display and
the transaction flush. The readiness counter checks for a bitmap as a row
enters the viewport. The benchmark excludes worker time outside those
calls and measures neither GPU presentation nor real application frame rate.

## VirtualListNode

Use `VirtualListNode<ID, Item>` for a vertical list with measured row heights
inside a flipped document view. The host owns the document and its
`NSScrollView`. The node can mount either view controllers or views directly. When a range
controller already owns the reusable node views, supply its prepared hosts
through `makeItem` and set `recycleLimit` to zero to keep one reuse pool.

- Supply a distinct, stable ID for each row, including separators. Build
  `VirtualListLayout` with document width and optional top and bottom padding.
- Set `makeItem` to create an item or call `dequeue(_:make:)` with a key for
  compatible controllers. Configure current content in `bind` and release
  transient state in `unbind`. Capture the host weakly.
- Before a prepend, save a visible ID and its row origin relative to the
  clip bounds. Find that ID in the new layout and use `anchoredOrigin` to
  restore the offset. Resize the document, scroll the clip view, then call
  `update(layout:viewport:changed:reloaded:)` with the final clip bounds in
  the same transaction. Both index sets use the new row order. A changed
  row rebinds its controller. A reloaded row goes through the factory again.
- Forward subsequent clip bounds changes to `scroll(to:)`. Scrolling inside
  an unchanged visible range leaves the row views untouched. Use
  `clearRecycledItems()` to release idle controllers under memory pressure.
