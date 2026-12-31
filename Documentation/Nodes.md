# Nodes in FrameKit 0.2.0

The node modules are in development. Use a local checkout to try them.
See [CollectionNode](CollectionNode.md) for sectioned collections, background
measurement, pre-rendering and stable scrolling during updates.
A row can have one AppKit host, persistent Swift objects for its content and
a layer for each mounted node. Native controls can join the row as overlays.

<img src="NodeRow.png" alt="A conversation row with a symbol, two lines of text, time and unread count" width="360">

## Choose the products

Add `.package(path: "../FrameKit")` to your SwiftPM dependencies. Link the
products you import in your target.

| Product | Use |
| --- | --- |
| `FrameKit` | AppKit controls, frame layout, lists and canvas drawing |
| `FrameKitNode` | Nodes, manual layout, background drawing, native overlays and list integration |
| `FrameKitYoga` | Flexbox layout, incremental measurement and snapping to the display scale |

SwiftPM can resolve the Yoga package for the workspace. Only the
`FrameKitYoga` product links Yoga. The core and node products work with
manual frames and have no Yoga imports.

## Build once and update individual nodes

Use the main actor to create and update nodes. A parent owns its children.
Keep references to the parts that change.

```swift
import AppKit
import FrameKit
import FrameKitNode
import FrameKitYoga

struct Conversation: Identifiable, Equatable {
    let id: Int
    var title: String
    var summary: String
    var unread: Int
}

final class ConversationRow: CellNode {
    private lazy var avatar = ImageNode(symbol: "person.circle", tint: .systemBlue)
    private lazy var title = TextNode(font: .systemFont(ofSize: 15, weight: .semibold))
    private lazy var summary = TextNode()
    private lazy var badge = BadgeNode()

    override init() {
        super.init()
        avatar.symbolConfiguration = .init(pointSize: 36, weight: .regular)
        summary.textColor = .secondaryLabelColor
        flex.direction(.row).padding(12).gap(10).alignItems(.center).define { row in
            row.addItem(avatar).size(40)
            row.addItem().grow(1).shrink(1).gap(3).define { column in
                column.addItem(title)
                column.addItem(summary)
            }
            row.addItem(badge)
        }
    }

    func bind(_ model: Conversation) {
        title.text = model.title
        summary.text = model.summary
        badge.count = model.unread
    }
}

@MainActor
func makeList() -> ListView<Conversation, NodeView> {
    ListView(rowHeight: 68, engine: { YogaLayout() }, makeNode: { ConversationRow() }) {
        row, model in row.bind(model)
    }
}
```

A standalone row uses `NodeView(root: ConversationRow(), engine: YogaLayout())`.
Give the host a frame and attach it like any other AppKit view. Ordinary layout
schedules the engine on a shared worker. `layoutNow()` runs geometry synchronously
for initial placement or a snapshot. Drawing can still be pending when it returns.
`onLayout` reports the applied size.

### Optional builder

The builder adds the same persistent objects to a tree. It supports conditionals
and loops at construction time. Keep the original nodes for later updates.

```swift
@MainActor
func makeHeader(title: TextNode, badge: BadgeNode) -> Node {
    let row = Node.row(spacing: 8) {
        title.flex.grow(1).shrink(1)
        badge
    }
    row.flex.alignItems(.center).padding(12)
    return row
}
```

Changing a node's parent removes it from the previous parent. A host root must
be detached with `setRoot(nil)` before moving to a different host. Setting
`isHidden` removes a child from the layout input. Set `alpha` to zero to retain
its space.

### Manual frames

Omit the engine to call `layout()` on the main actor from the root down. Frames
are relative to the parent, with the origin at its top left.

```swift
final class ManualRow: CellNode {
    private lazy var title = TextNode("Inbox")

    override init() {
        super.init()
        addSubnode(title)
    }

    override func layout() {
        title.frame = bounds.insetBy(dx: 12, dy: 4)
    }
}
```

## Measurement and drawing

- `TextNode` uses Core Text for plain text. It defaults to a single line with
  tail truncation. Set `numberOfLines = 0` for unrestricted wrapping or use a
  positive limit. Use `insets` for space around the text.
- `ImageNode` displays a static image or a symbol. Supply decoded artwork and
  configure a symbol size that fits the intended frame. Image loading and
  animation belong to the caller.
- `BadgeNode` hides a nonpositive count and caps the displayed count at 99+.
- `DisplayNode` accepts custom drawing. Make a snapshot in `makeDrawing()` and
  return a closure that uses its context and checks cancellation during long
  work. Workers share the existing bounded canvas queues.
- `ViewNode { NSButton() }` mounts a native view on demand. Native overlays sit
  above the layer tree and inherit position, visibility and alpha. Give them
  explicit dimensions. Ancestor layer masks do not clip native overlays.
- `onPress` handles pointer activation. Text supplies its own accessibility
  label. Set `accessibilityLabel` on actionable images and custom nodes.
  Use native controls for keyboard focus and text editing.

A text or font change invalidates the leaf measurement and its ancestors.
A color change only requests display. Moving a node reuses its existing pixels.
For custom content, call `setNeedsLayout()` when measurement changes and
`setNeedsDisplay()` when pixels change. Call both if necessary.

```swift
final class Dot: DisplayNode {
    var color: NSColor = .systemGreen {
        didSet { setNeedsDisplay() }
    }

    override func makeMeasure() -> NodeLayoutInput.Measure? {
        { _ in CGSize(width: 8, height: 8) }
    }

    override func makeDrawing() -> Drawing? {
        let ink = color.cgColor
        return { context, bounds, cancelled in
            guard !cancelled() else { return }
            context.setFillColor(ink)
            context.fillEllipse(in: bounds)
        }
    }
}
```

Custom leaf measurements and drawing closures must capture immutable values.
Keep nodes, AppKit views and mutable models on the main actor. Create a
`layoutInput()` snapshot on the main actor before measuring off-main. Pass
`CGFloat.infinity` for an unconstrained dimension. Each `YogaLayout` retains
one idle tree and its last result. Use one engine per host. A concurrent layout
can use its own tree if the cache is busy. Native calculation and user measure
closures run outside the cache critical section.

## Reuse

The list initializer creates one root and one engine per reusable host.
For variable heights, use the `height:` overload with precomputed heights.
The height callback runs synchronously. The list still uses AppKit's
existing table reuse and selection behavior.

The host cancels obsolete layout submissions and drawing jobs. Reuse hides
old layers and overlays, clears their pixels and calls each node's
`prepareForReuse()`. Cancel application requests there. Before assigning a late
image, check both the bound model ID and the cell's `reuseGeneration`.
If you manage host reuse yourself, call `finishBinding()` after updating
the model. The list adapter does this automatically.

## Verify locally

```sh
swift test
swift test -c release
swift run --package-path Examples -c release NodeBench
swift run --package-path Examples -c release NodeBench --preview /tmp/FrameKitRow.png
swift run --package-path Examples -c release NodeBench --merged-preview /tmp/FrameKitMerged.png
```

[NodeBench](../Examples/NodeBench/main.swift) compares changing a summary while
rebuilding the Yoga tree, changing it on a retained tree, and reading an
unchanged result. Each case discards 100 warm-up samples and collects 1,000
samples. Cache hits are timed in batches of 100. Times cover the synchronous
snapshot and layout path. They exclude queue latency, bitmap rendering, layer
commits and scrolling. The preview command exercises the drawing path separately.
