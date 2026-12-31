import AppKit

public enum Length: ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral {
    case fixed(CGFloat)
    case fit
    case fill

    public init(integerLiteral value: Int) { self = .fixed(CGFloat(value)) }
    public init(floatLiteral value: Double) { self = .fixed(value) }

    fileprivate var isFit: Bool { if case .fit = self { true } else { false } }
    fileprivate func resolve(_ intrinsic: CGFloat, available: CGFloat) -> CGFloat {
        switch self {
        case .fill: available
        case .fit: min(available, max(0, intrinsic))
        case let .fixed(value): min(available, max(0, value))
        }
    }
}

public enum Alignment {
    case start, center, end

    fileprivate func offset(_ remainder: CGFloat) -> CGFloat {
        switch self {
        case .start: 0
        case .center: floor(remainder / 2)
        case .end: remainder
        }
    }
}

@resultBuilder
public enum LayoutBuilder {
    public static func buildExpression(_ element: Layout) -> [Layout] { [element] }
    public static func buildBlock(_ groups: [Layout]...) -> [Layout] { groups.flatMap { $0 } }
    public static func buildOptional(_ group: [Layout]?) -> [Layout] { group ?? [] }
    public static func buildEither(first group: [Layout]) -> [Layout] { group }
    public static func buildEither(second group: [Layout]) -> [Layout] { group }
    public static func buildArray(_ groups: [[Layout]]) -> [Layout] { groups.flatMap { $0 } }
}

/// A reusable layout plan for existing sibling views. Place it from the parent's layout().
@MainActor
public class Layout {
    fileprivate let width: Length
    fileprivate let height: Length
    fileprivate let gapAfter: CGFloat?
    fileprivate var size = CGSize.zero
    fileprivate var visible = true

    fileprivate init(_ width: Length, _ height: Length, _ gapAfter: CGFloat?) {
        self.width = width
        self.height = height
        self.gapAfter = gapAfter.map { max(0, $0) }
    }

    fileprivate func measure() {}
    fileprivate func place(_ rect: CGRect, flipped: Bool) {}

    /// The minimum requested size. Flexible dimensions contribute zero.
    public func measureSize() -> CGSize {
        measure()
        return visible ? size : .zero
    }

    public func layout(in parent: NSView, rect: CGRect? = nil) {
        measure()
        guard visible else { return }
        let box = rect ?? parent.bounds
        let w = width.resolve(size.width, available: max(0, box.size.width))
        let h = height.resolve(size.height, available: max(0, box.size.height))
        place(CGRect(x: box.origin.x + floor((box.size.width - w) / 2),
                     y: box.origin.y + floor((box.size.height - h) / 2), width: w, height: h), flipped: parent.isFlipped)
    }

    fileprivate func request(_ intrinsic: CGSize) {
        size.width = width.resolve(intrinsic.width, available: width.isFill ? 0 : .greatestFiniteMagnitude)
        size.height = height.resolve(intrinsic.height, available: height.isFill ? 0 : .greatestFiniteMagnitude)
    }
}

extension Length {
    fileprivate var isFill: Bool { if case .fill = self { true } else { false } }
}

public final class Item: Layout {
    private let view: NSView?

    public init(_ view: NSView?, width: Length = .fit, height: Length = .fit, gapAfter: CGFloat? = nil) {
        self.view = view
        super.init(width, height, gapAfter)
    }

    fileprivate override func measure() {
        guard let view, !view.isHidden else { visible = false; return }
        visible = true
        request(width.isFit || height.isFit ? view.intrinsicContentSize : .zero)
    }

    fileprivate override func place(_ rect: CGRect, flipped: Bool) {
        guard let view, view.frame != rect else { return }
        view.frame = rect
    }
}

public final class Spacer: Layout {
    public init(_ length: Length = .fill) {
        super.init(length, length, nil)
    }
}

public class Stack: Layout {
    private let children: [Layout]
    private let horizontal: Bool
    private let alignment: Alignment
    private let spacing: CGFloat
    private var fixed: CGFloat = 0
    private var fitting: CGFloat = 0
    private var gaps: CGFloat = 0
    private var flexible = 0

    fileprivate init(horizontal: Bool, width: Length, height: Length, alignment: Alignment,
                     spacing: CGFloat, gapAfter: CGFloat?, children: [Layout]) {
        self.horizontal = horizontal
        self.alignment = alignment
        self.spacing = max(0, spacing)
        self.children = children
        super.init(width, height, gapAfter)
    }

    fileprivate override func measure() {
        fixed = 0
        fitting = 0
        flexible = 0
        gaps = 0
        visible = false
        var gap: CGFloat = 0
        var cross: CGFloat = 0
        for child in children {
            child.measure()
            guard child.visible else { continue }
            gaps += gap
            gap = child.gapAfter ?? spacing
            visible = true
            switch horizontal ? child.width : child.height {
            case .fill: flexible += 1
            case .fit: fitting += horizontal ? child.size.width : child.size.height
            case .fixed(let value): fixed += max(0, value)
            }
            cross = max(cross, horizontal ? child.size.height : child.size.width)
        }
        let main = gaps + fixed + fitting
        request(horizontal ? CGSize(width: main, height: cross) : CGSize(width: cross, height: main))
    }

    fileprivate override func place(_ rect: CGRect, flipped: Bool) {
        let extent = horizontal ? rect.width : rect.height
        let cross = horizontal ? rect.height : rect.width
        let gapScale = gaps == 0 ? 1 : min(1, max(0, extent - fixed) / gaps)
        let available = max(0, extent - gaps * gapScale)
        let fixedScale = fixed == 0 ? 1 : min(1, available / fixed)
        let fitScale = fitting == 0 ? 1 : min(1, max(0, available - fixed) / fitting)
        let share = flexible == 0 ? 0 : max(0, available - fixed - fitting) / CGFloat(flexible)
        var cursor: CGFloat = 0
        for child in children where child.visible {
            let length: CGFloat = switch horizontal ? child.width : child.height {
            case .fill: share
            case .fixed(let value): max(0, value) * fixedScale
            case .fit: (horizontal ? child.size.width : child.size.height) * fitScale
            }
            let breadth = (horizontal ? child.height : child.width)
                .resolve(horizontal ? child.size.height : child.size.width, available: cross)
            let offset = alignment.offset(cross - breadth)
            let x = horizontal ? cursor : offset
            let y = horizontal ? offset : cursor
            let h = horizontal ? breadth : length
            let frame = CGRect(x: rect.minX + x, y: flipped ? rect.minY + y : rect.maxY - y - h,
                               width: horizontal ? length : breadth, height: h)
            child.place(frame, flipped: flipped)
            cursor += length + (child.gapAfter ?? spacing) * gapScale
        }
    }
}

public final class Row: Stack {
    public init(width: Length = .fill, height: Length = .fit, alignment: Alignment = .center,
                spacing: CGFloat = 0, gapAfter: CGFloat? = nil, @LayoutBuilder _ children: () -> [Layout]) {
        super.init(horizontal: true, width: width, height: height, alignment: alignment,
                   spacing: spacing, gapAfter: gapAfter, children: children())
    }
}

public final class Column: Stack {
    public init(width: Length = .fill, height: Length = .fit, alignment: Alignment = .center,
                spacing: CGFloat = 0, gapAfter: CGFloat? = nil, @LayoutBuilder _ children: () -> [Layout]) {
        super.init(horizontal: false, width: width, height: height, alignment: alignment,
                   spacing: spacing, gapAfter: gapAfter, children: children())
    }
}

/// Places siblings in the same rectangle, preserving their existing z-order.
public final class Overlay: Layout {
    private let children: [Layout]
    private let horizontal: Alignment
    private let vertical: Alignment

    public init(width: Length = .fit, height: Length = .fit, horizontal: Alignment = .center,
                vertical: Alignment = .center, gapAfter: CGFloat? = nil, @LayoutBuilder _ content: () -> [Layout]) {
        children = content()
        self.horizontal = horizontal
        self.vertical = vertical
        super.init(width, height, gapAfter)
    }

    fileprivate override func measure() {
        var bounds = CGSize.zero
        visible = false
        for child in children {
            child.measure()
            guard child.visible else { continue }
            visible = true
            bounds.width = max(bounds.width, child.size.width)
            bounds.height = max(bounds.height, child.size.height)
        }
        request(bounds)
    }

    fileprivate override func place(_ rect: CGRect, flipped: Bool) {
        for child in children where child.visible {
            let w = child.width.resolve(child.size.width, available: rect.width)
            let h = child.height.resolve(child.size.height, available: rect.height)
            let x = horizontal.offset(rect.width - w)
            let y = vertical.offset(rect.height - h)
            child.place(CGRect(x: rect.minX + x, y: flipped ? rect.minY + y : rect.maxY - y - h,
                               width: w, height: h), flipped: flipped)
        }
    }
}

/// Top-aligned wrapping layout for tags or a grid of equal-width cells.
@MainActor
public final class Flow {
    private let items: [Layout]
    private let gap: CGFloat
    private let lineGap: CGFloat
    private let columns: Int?

    public init(columns: Int? = nil, spacing: CGFloat = 0, lineSpacing: CGFloat? = nil,
                @LayoutBuilder _ content: () -> [Layout]) {
        items = content()
        self.columns = columns.map { max(1, $0) }
        gap = max(0, spacing)
        lineGap = max(0, lineSpacing ?? spacing)
    }

    public func height(for width: CGFloat) -> CGFloat {
        arrange(CGRect(x: 0, y: 0, width: width, height: 0), flipped: true, measureOnly: true)
    }

    @discardableResult
    public func layout(in parent: NSView, rect: CGRect? = nil) -> CGFloat {
        arrange(rect ?? parent.bounds, flipped: parent.isFlipped, measureOnly: false)
    }

    private func arrange(_ rect: CGRect, flipped: Bool, measureOnly: Bool) -> CGFloat {
        let available = max(0, rect.size.width)
        let space = columns.map { min(gap, available / CGFloat(max(1, $0 - 1))) } ?? gap
        let cellWidth = columns.map { max(0, available - CGFloat($0 - 1) * space) / CGFloat($0) }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var count = 0
        for item in items {
            item.measure()
            guard item.visible else { continue }
            let w = cellWidth ?? item.width.resolve(item.size.width, available: available)
            if count > 0 && (columns.map { count >= $0 } ?? (x + w > available)) {
                y += lineHeight + lineGap
                x = 0
                count = 0
                lineHeight = 0
            }
            let h = item.size.height
            if !measureOnly {
                item.place(CGRect(x: rect.minX + x, y: flipped ? rect.minY + y : rect.maxY - y - h,
                                  width: w, height: h), flipped: flipped)
            }
            x += w + space
            lineHeight = max(lineHeight, h)
            count += 1
        }
        return y + lineHeight
    }
}
