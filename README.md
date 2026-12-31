# FrameKit

Small, programmatic AppKit controls and frame layout for macOS 13+ and Swift 6.
The core controls use system frameworks. The optional
[node modules](Documentation/Nodes.md) add asynchronous drawing, reusable
layer trees, [CollectionNode](Documentation/CollectionNode.md) and a Yoga layout
adapter in the 0.2.0 development version.

<img src="Documentation/Gallery.png" alt="A document list with filtering, favorites and progress controls" width="480">

## Installation

Add FrameKit to your package dependencies and link the library to your app target.

```swift
.package(url: "https://github.com/FeliksLv01/FrameKit.git", from: "0.1.2")
```

```swift
.product(name: "FrameKit", package: "FrameKit")
```

## Try it

Run these commands from this directory on a Mac.

```sh
swift test
swift run --package-path Examples Gallery
swift run --package-path Examples -c release ScrollBench
swift run --package-path Examples -c release ListBench
swift run --package-path Examples -c release NodeBench
```

For a local SwiftPM dependency, add `.package(path: "../FrameKit")` to the package
and `"FrameKit"` to the target dependencies. Use `import FrameKit` in AppKit code.
Qualify names such as `FrameKit.Label` if the file also imports SwiftUI.

## A reusable row

```swift
import AppKit
import FrameKit

final class FileRow: View {
    private lazy var icon = ImageView(symbol: "doc", tint: .secondaryLabelColor)
    private lazy var title = Label(size: 14, weight: .medium)
    private lazy var count = Badge()
    private lazy var plan = Row(spacing: 8) {
        Item(icon, width: 18, height: 18)
        Item(title, width: .fill)
        Item(count)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(icon)
        addSubview(title)
        addSubview(count)
    }

    func bind(name: String, unread: Int) {
        title.stringValue = name
        count.isHidden = unread == 0
        count.stringValue = String(unread)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        plan.layout(in: self, rect: bounds.insetBy(dx: 10, dy: 0))
    }
}
```

The plan holds its child views and never changes their parent. Build it once per
set of siblings. A builder conditional runs when the plan is created. For dynamic
visibility, set `isHidden` and mark the parent for layout. Rebuild the plan when
adding or replacing a child.

## Layout rules

- `Row` and `Column` nest without extra views. Numeric lengths are fixed in
  points. `.fit` uses intrinsic size and `.fill` shares the remaining space.
  Provide an explicit size for native views without an intrinsic dimension.
- Hidden items and empty groups contribute no gap. `gapAfter` overrides spacing.
  Under pressure, flexible space goes first, then fitted sizes, gaps and fixed sizes.
  The stack scales items in each category proportionally.
- `alignment` controls the cross axis. Columns run top to bottom in either
  AppKit coordinate system. A root plan is centered in the supplied rectangle.
  Flexible dimensions contribute zero to `measureSize()`.
- `Overlay` aligns siblings in a shared rectangle. Existing z-order is preserved.
  `Flow` wraps content at its proposed width. Set `columns` for a uniform grid.
  Supply a fixed or fitting item height and use `height(for:)` for scroll content.

## Controls

| Area | API |
| --- | --- |
| Surfaces and display | `View`, `Label`, `ImageView`, `Badge`, `ProgressView` (bar and ring) |
| Actions | `Button` with normal, hover, pressed and disabled styles, native target/action and shortcuts |
| Fields | `TextField`, `SecureField`, `SearchField`, `TokenField`, `TextView` |
| Selection | `CheckBox`, `RadioButton`, `ToggleButton`, `Switch`, `SegmentedControl`, `PopUpButton`, `Slider`, `DatePicker`, `ColorWell` |
| Containers and utilities | `ScrollView`, `ListView`, `SplitView`, `Separator`, `Spinner`, `Popover`, `Menu` |

Subclass `Surface` for a container that manages its own layers, or `Canvas` for custom
drawing. `Control` and `ActionButton` leave pointer tracking to the caller. Choose
`StackView` for Auto Layout and `ProgressBar` when the duration of a task can be unknown.

Each input and selection control exposes its native AppKit API directly.

```swift
let search = SearchField(placeholder: "Filter documents")
search.sendsSearchStringImmediately = true
let favorites = CheckBox("Favorites", selected: true)
let zoom = Slider(0.5...2, value: 1, steps: 4)
```

`Label` is single-line static text. It caches one shaped Core Text line per label
and supports head, middle and tail truncation or clipping. Use a native field or text view
for selection, input methods and multiline content. `ImageView` accepts static images
and symbols. The caller owns loading, cancellation and accessible descriptions.

## Asynchronous drawing

Use `AsyncCanvas` for expensive, mostly static artwork. Build a snapshot on the
main actor and draw it in the supplied graphics context. Capture immutable values
only. The context uses the view's bounds, orientation and drawing appearance.

```swift
final class Plot: AsyncCanvas {
    var samples: [CGPoint] = [] {
        didSet { invalidateDrawing() }
    }

    override func makeDrawing() -> Drawing? {
        guard !samples.isEmpty else { return nil }
        return { [samples] context, _, cancelled in
            for point in samples {
                if cancelled() { return }
                context.fillEllipse(in: CGRect(origin: point, size: CGSize(width: 3, height: 3)))
            }
        }
    }
}
```

Call `invalidateDrawing()` after a content change. It cancels pending work and
clears the previous image. The current bitmap is reused across display passes
until the content, bounds, screen properties or appearance change. Large images
use a reduced scale to bound memory. Use `Canvas` when the result must appear
in the current display pass.

### Reusing and prefetching bitmaps

Keep a strong reference to a `CanvasCache` for the lifetime of a list or document.
Canvases hold it weakly. Override `drawingKey` with a renderer-specific hashable
value covering every input to the drawing, including custom colors. FrameKit adds
bounds, orientation, backing scale, color space and system appearance to that key.
Return `nil` to opt out of sharing.

```swift
// The list owns this cache and assigns it to each bound canvas.
let bitmaps = CanvasCache()
canvas.drawingCache = bitmaps

// Send the current neighbors on each visible range change.
bitmaps.prefetch(in: list) { batch in
    for row in neighbors {
        if batch.isFull { break }
        batch.add(key: row.key, size: row.size, flipped: true) {
            RowCanvas.drawing(for: row)
        }
    }
}
```

Use the same key, size, `isFlipped` value and drawing factory as the visible
canvas. Prefetch assumes a zero bounds origin. Each batch replaces the previous
range, keeping overlapping work. Visible requests take priority and can adopt
pending draws. Two persistent workers share the queue, with at most one worker
drawing speculative content. The defaults are 12 prefetch keys per batch and
an `NSCache` with limits of 128 images and 8 MiB. Call `cancelPrefetch()` to
stop speculative work or `removeAll()` to also discard saved images and prevent
late results from refilling the cache. Invalidate visible views separately when
their content changes.

## Lists

`ListView` reuses cells or full-width rows. It supports mixed row types, measured heights,
animated batches, bidirectional paging and scroll anchors. See the [list guide](Documentation/Lists.md)
for examples and update costs.

```swift
struct Document: Identifiable, Equatable {
    let id: Int
    let name: String
}

let list = ListView<Document, Label>(rowHeight: 32, make: { Label() }) { label, document in
    label.stringValue = document.name
}
list.apply([Document(id: 1, name: "Notes")])
```

## Measurement

`ScrollBench` alternates a native label and a FrameKit label in identical offscreen
scroll views. It reuses 18 rows of three labels, rebinds a row every six steps,
and flushes Core Animation after each of 630 steps. It reports median total time and
median per-run p95 over eleven runs after warm-up. Run on an idle Mac. The benchmark
does not measure display refresh, application data loading or GPU presentation.

`ListBench` uses an offscreen table with 10,000 records. It measures 240 scroll steps,
24 prepends of 40 records and 24 visible edits. It checks the visible anchor and reports
median results across nine runs after warm-up, including view creation and binding counts.

## License

MIT. Copyright 2026 FrameKit contributors.
