import AppKit
import CoreText
import FrameKit
import FrameKitNode
import FrameKitYoga
import Testing
import os

@MainActor
@Suite(.serialized)
struct NodeTests {
    private let size = CGSize(width: 320, height: 64)
    private let unconstrained = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)

    init() { _ = NSApplication.shared }

    private final class Probe: Node {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        var width: CGFloat = 20 { didSet { setNeedsLayout() } }

        override func makeMeasure() -> NodeLayoutInput.Measure? {
            { [width, calls] _ in
                calls.withLock { $0 += 1 }
                return CGSize(width: width, height: 14)
            }
        }
    }

    @Test func imperativeAndBuilderProduceEquivalentLayouts() {
        let row = CellNode()
        row.flex.direction(.row).gap(8).alignItems(.center).padding(12).define { flex in
            flex.addItem().size(36)
            flex.addItem().grow(1).shrink(1).gap(2).define { group in
                group.addItem(TextNode("Project"))
                group.addItem(TextNode("Latest update"))
            }
            flex.addItem(BadgeNode(count: 8))
        }
        let built = Node.row(spacing: 8) {
            Node().flex.size(36)
            Node.column(spacing: 2) {
                for text in ["Project", "Latest update"] { TextNode(text) }
            }.flex.grow(1).shrink(1)
            if !row.subnodes.isEmpty { BadgeNode(count: 8) }
        }
        built.flex.alignItems(.center).padding(12)
        func frames(_ root: Node) -> [CGRect] {
            let result = YogaLayout().layout(root.layoutInput(), size: size, scale: 2)
            func collect(_ node: Node) -> [CGRect] {
                [result.frames[node.id]!] + node.subnodes.flatMap { collect($0) }
            }
            return collect(root)
        }
        #expect(frames(row) == frames(built))
        #expect(frames(row).allSatisfy { !$0.isEmpty })
    }

    @Test func changingOneLeafKeepsUnrelatedMeasurementsAndSnapshots() {
        let a = Probe(), b = Probe()
        let row = Node.row { a; b }
        let engine = YogaLayout()
        let before = row.layoutInput()
        let first = engine.layout(before, size: unconstrained, scale: 2)
        let calls = b.calls.withLock { $0 }
        #expect(calls > 0)
        a.backgroundColor = .red
        #expect(row.layoutInput() === before)
        a.width *= 2
        let after = row.layoutInput()
        #expect(after !== before)
        #expect(after.children[1] === before.children[1])
        let next = engine.layout(after, size: unconstrained, scale: 2)
        #expect(next.size.width > first.size.width)
        #expect(next.frames[b.id]!.minX == next.frames[a.id]!.maxX)
        #expect(b.calls.withLock { $0 } == calls)
        #expect(engine.layout(before, size: unconstrained, scale: 2).size == first.size)
    }

    @Test func structuralChangesRestoreIntrinsicSizing() {
        let a = Probe(), b = Probe()
        let engine = YogaLayout()
        func measure() -> NodeLayout { engine.layout(a.layoutInput(), size: unconstrained, scale: 2) }
        let original = measure()
        b.width *= 3
        a.addSubnode(b)
        #expect(measure().size.width > original.size.width)
        b.isHidden = true
        #expect(measure().frames[b.id] == nil)
        b.isHidden = false
        #expect(measure().frames[b.id] != nil)
        b.removeFromSupernode()
        #expect(measure().size == original.size)
        a.flex.width(100)
        #expect(measure().size.width > original.size.width)
        a.flex.width(nil)
        #expect(measure().size == original.size)
    }

    @Test func textReflowsOnWidthChangeButColorOnlyRepaints() {
        let text = TextNode("Short")
        let engine = YogaLayout()
        let first = text.layoutInput()
        text.textColor = .systemRed
        #expect(first === text.layoutInput())
        text.text = String(repeating: "Wide paragraph 示例 ", count: 12)
        #expect(first !== text.layoutInput())
        func height(_ width: CGFloat) -> CGFloat {
            engine.layout(text.layoutInput(), size: CGSize(width: width, height: CGFloat.infinity), scale: 2).size.height
        }
        let single = height(90)
        text.numberOfLines = 2
        #expect(height(90) > single)
        text.numberOfLines = 0
        #expect(height(90) > height(200))
    }

    @Test(arguments: ["12:34", "办公室 👩🏽‍💻", "עברית office fi", "Cafe\u{301} 🏳️‍🌈"])
    func singleLineMatchesTypesetterAfterRebinding(_ text: String) throws {
        let node = TextNode(text, font: .systemFont(ofSize: 14, weight: .medium))
        node.alignment = .right
        node.textColor = .systemBlue
        node.insets = Insets(horizontal: 3, vertical: 2)
        let measure = try #require(node.makeMeasure())
        let draw = try #require(node.makeDrawing())
        let ink = node.textColor.cgColor
        let font = node.font as CTFont
        let insets = node.insets
        // A pending draw must not observe the next model or its font and theme.
        node.text = "Another row"
        node.textColor = .systemOrange
        node.font = .systemFont(ofSize: 18)

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ]
        let source = NSAttributedString(string: text, attributes: attributes)
        let typesetter = CTTypesetterCreateWithAttributedString(source)
        let full = CTTypesetterCreateLine(typesetter, CFRange(location: 0, length: source.length))
        let natural = CGFloat(CTLineGetTypographicBounds(full, nil, nil, nil))
        let lineHeight = ceil(CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font))
        let height = lineHeight + insets.top + insets.bottom
        for width in [ceil(natural) + 12, ceil(natural / 2) + 6, 12] {
            let bounds = CGRect(x: 0, y: 0, width: width, height: height + 4)
            let available = width - insets.left - insets.right
            let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
            let expected = natural > available ? CTLineCreateTruncatedLine(full, available, .end, token) ?? token : full
            let extent = CGSize(width: min(width, ceil(natural) + insets.left + insets.right), height: height)
            #expect(measure(bounds.size) == extent)
            func bitmap(_ paint: (CGContext) -> Void) throws -> Data {
                let context = try #require(CGContext(data: nil, width: Int(width * 2), height: Int(bounds.height * 2),
                                                    bitsPerComponent: 8, bytesPerRow: Int(width * 8),
                                                    space: CGColorSpaceCreateDeviceRGB(),
                                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.translateBy(x: 0, y: bounds.height * 2)
                context.scaleBy(x: 2, y: -2)
                context.clear(bounds)
                paint(context)
                return Data(bytes: try #require(context.data), count: context.bytesPerRow * context.height)
            }
            let reference = try bitmap { context in
                context.setFillColor(ink)
                context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                let x = insets.left + CTLineGetPenOffsetForFlush(expected, 1, available)
                let baseline = (lineHeight + CTFontGetAscent(font) - CTFontGetDescent(font)) * 0.5
                context.textPosition = CGPoint(x: x, y: insets.top + 2 + baseline)
                CTLineDraw(expected, context)
            }
            let actual = try bitmap { draw($0, bounds, { false }) }
            #expect(actual == reference)
        }
    }

    @Test func manualLayoutMountsNativeViewsOnlyWhenVisibleAndCleansUp() {
        final class Row: Node {
            let overlay = ViewNode { NSButton() }
            override func layout() { overlay.frame = bounds.insetBy(dx: 5, dy: 5) }
        }
        let root = Node()
        let row = Row()
        root.addSubnode(row)
        row.frame = CGRect(origin: CGPoint(x: 10, y: 7), size: size)
        row.addSubnode(row.overlay)
        row.isHidden = true
        let view = NodeView(root: root)
        view.setFrameSize(size)
        view.layoutNow()
        #expect(row.overlay.view == nil)
        row.isHidden = false
        view.layoutNow()
        #expect(row.overlay.view?.superview === view)
        #expect(row.overlay.view?.frame == row.frame.insetBy(dx: 5, dy: 5))
        row.isHidden = true
        #expect(row.overlay.view?.isHidden == true)
        row.removeFromSupernode()
        #expect(row.overlay.view == nil)
        #expect(view.subviews.isEmpty)
        #expect(row.host == nil)
    }

    @Test func accessibilityActionStopsAfterReuse() throws {
        let title = TextNode("Open document")
        var presses = 0
        title.onPress = { presses += 1 }
        let host = NodeView(root: title)
        host.setFrameSize(size)
        host.layoutNow()
        let action = try #require(host.accessibilityChildren()?.first as? NSAccessibilityElement)
        #expect(action.accessibilityLabel() == title.text)
        #expect(action.accessibilityPerformPress())
        host.prepareForReuse()
        #expect(!action.accessibilityPerformPress())
        #expect(presses == 1)
    }

    @Test func movingANodeBetweenParentsPreservesIdentityAndRemovesOldLayout() {
        let item = TextNode("Draft")
        let first = Node.row { item }
        let second = Node.row {}
        let root = Node.column { first; second }
        let view = NodeView(root: root, engine: YogaLayout())
        view.setFrameSize(size)
        view.layoutNow()
        let previous = item.layer
        let input = item.layoutInput()
        second.addSubnode(item)
        view.layoutNow()
        #expect(item.layoutInput() === input)
        #expect(first.subnodes.isEmpty)
        #expect(item.supernode === second)
        #expect(previous?.superlayer == nil)
        #expect(item.layer?.superlayer === second.layer)
        #expect(!item.frame.isEmpty)
    }

    @Test func concurrentMeasurementsCannotMixRootSnapshots() {
        let engine = YogaLayout()
        let first = Node.row { Node().flex.size(20) }.layoutInput()
        let second = Node.column { Node().flex.size(40) }.layoutInput()
        let errors = OSAllocatedUnfairLock(initialState: 0)
        let constraint = unconstrained
        DispatchQueue.concurrentPerform(iterations: 100) { i in
            let input = i.isMultiple(of: 2) ? first : second
            let result = engine.layout(input, size: constraint, scale: i.isMultiple(of: 3) ? 2 : 1)
            if result.frames[input.id]?.width != input.children[0].style.width {
                errors.withLock { $0 += 1 }
            }
        }
        #expect(errors.withLock { $0 } == 0)
    }
}
