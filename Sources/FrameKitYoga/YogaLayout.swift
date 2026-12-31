import Foundation
import FrameKitNode
import yoga
import os

/// Each calculation has exclusive ownership of its tree, even during a measure callback.
public final class YogaLayout: NodeLayoutEngine {
    private let cache = OSAllocatedUnfairLock(uncheckedState: Optional<LayoutTree>.none)

    public init() {}

    public func layout(_ input: NodeLayoutInput, size: CGSize, scale: CGFloat) -> NodeLayout {
        // Never wait for another layout. Only swap the idle reference under the try-lock.
        var idle: LayoutTree?
        cache.withLockIfAvailableUnchecked { swap(&$0, &idle) }
        let tree = idle ?? LayoutTree()
        let result = tree.layout(input, size: size, scale: scale)
        cache.withLockIfAvailableUnchecked { slot in
            if slot == nil { slot = tree }
        }
        return result
    }
}

private final class LayoutTree {
    private let config = YGConfigNew()!
    private var root: Entry?
    private var lastScale: CGFloat = 0
    private var lastSize: CGSize?
    private var lastLayout: NodeLayout?

    deinit {
        root = nil
        YGConfigFree(config)
    }

    func layout(_ input: NodeLayoutInput, size: CGSize, scale: CGFloat) -> NodeLayout {
        let scale = scale.isFinite && scale > 0 ? scale : 1
        if lastScale != scale || root?.input.id != input.id {
            root = nil
            YGConfigSetPointScaleFactor(config, Float(scale))
            lastScale = scale
        }
        if root?.input === input, lastSize == size, let lastLayout { return lastLayout }
        let tree = root ?? Entry(config)
        root = tree
        tree.sync(input, config: config)
        YGNodeCalculateLayout(tree.ref, constraint(size.width), constraint(size.height), .LTR)
        var frames: [UInt64: CGRect] = [:]
        frames.reserveCapacity(lastLayout?.frames.count ?? 0)
        tree.collect(into: &frames)
        let result = NodeLayout(size: frames[input.id]!.size, frames: frames)
        lastSize = size
        lastLayout = result
        return result
    }
}

private func constraint(_ value: CGFloat?) -> Float {
    guard let value, value.isFinite else { return .nan }
    return Float(max(0, value))
}

private final class Entry {
    let ref: YGNodeRef
    private(set) var input: NodeLayoutInput!
    private var children: [Entry] = []

    init(_ config: YGConfigRef) {
        ref = YGNodeNewWithConfig(config)!
    }

    deinit { YGNodeFree(ref) }

    func sync(_ next: NodeLayoutInput, config: YGConfigRef) {
        guard input !== next else { return }
        let previous = input
        input = next
        if previous?.style != next.style { apply(next.style) }
        let changed = !children.elementsEqual(next.children, by: { $0.input.id == $1.id })
        if changed { YGNodeRemoveAllChildren(ref) }
        // Yoga forbids a measured node from also owning children.
        if next.measure != nil {
            if previous?.measure == nil {
                YGNodeSetContext(ref, Unmanaged.passUnretained(self).toOpaque())
                YGNodeSetMeasureFunc(ref) { node, width, wm, height, hm in
                    let entry = Unmanaged<Entry>.fromOpaque(YGNodeGetContext(node)!).takeUnretainedValue()
                    let size = entry.input.measure!(CGSize(
                        width: wm == .undefined ? .infinity : CGFloat(width),
                        height: hm == .undefined ? .infinity : CGFloat(height)))
                    return YGSize(width: measured(size.width, width, wm), height: measured(size.height, height, hm))
                }
            }
            if previous?.measure == nil || previous?.measurementRevision != next.measurementRevision {
                YGNodeMarkDirty(ref)
            }
        } else if previous?.measure != nil {
            YGNodeMarkDirty(ref)
            YGNodeSetMeasureFunc(ref, nil)
            YGNodeSetContext(ref, nil)
        }
        if changed {
            let old = Dictionary(uniqueKeysWithValues: children.map { ($0.input.id, $0) })
            children = next.children.enumerated().map { index, child in
                let entry = old[child.id] ?? Entry(config)
                entry.sync(child, config: config)
                YGNodeInsertChild(ref, entry.ref, index)
                return entry
            }
        } else {
            for (entry, child) in zip(children, next.children) { entry.sync(child, config: config) }
        }
    }

    func collect(into frames: inout [UInt64: CGRect]) {
        frames[input.id] = CGRect(x: CGFloat(YGNodeLayoutGetLeft(ref)), y: CGFloat(YGNodeLayoutGetTop(ref)),
                                  width: CGFloat(YGNodeLayoutGetWidth(ref)), height: CGFloat(YGNodeLayoutGetHeight(ref)))
        for child in children { child.collect(into: &frames) }
    }

    private func apply(_ style: FlexStyle) {
        YGNodeStyleSetFlexDirection(ref, style.direction == .row ? .row : .column)
        YGNodeStyleSetAlignItems(ref, style.alignItems.yoga)
        YGNodeStyleSetAlignSelf(ref, style.alignSelf?.yoga ?? .auto)
        YGNodeStyleSetJustifyContent(ref, style.justifyContent.yoga)
        YGNodeStyleSetFlexWrap(ref, style.wrap ? .wrap : .noWrap)
        YGNodeStyleSetGap(ref, .all, constraint(style.gap))
        YGNodeStyleSetFlexGrow(ref, constraint(style.grow))
        YGNodeStyleSetFlexShrink(ref, constraint(style.shrink))
        if let basis = style.basis { YGNodeStyleSetFlexBasis(ref, constraint(basis)) }
        else { YGNodeStyleSetFlexBasisAuto(ref) }
        if let width = style.width { YGNodeStyleSetWidth(ref, constraint(width)) }
        else { YGNodeStyleSetWidthAuto(ref) }
        if let height = style.height { YGNodeStyleSetHeight(ref, constraint(height)) }
        else { YGNodeStyleSetHeightAuto(ref) }
        YGNodeStyleSetMinWidth(ref, constraint(style.minWidth))
        YGNodeStyleSetMinHeight(ref, constraint(style.minHeight))
        YGNodeStyleSetMaxWidth(ref, constraint(style.maxWidth))
        YGNodeStyleSetMaxHeight(ref, constraint(style.maxHeight))
        YGNodeStyleSetAspectRatio(ref, constraint(style.aspectRatio))
        for (edge, key) in [(YGEdge.left, \Insets.left), (.right, \.right), (.top, \.top), (.bottom, \.bottom)] {
            YGNodeStyleSetPadding(ref, edge, constraint(style.padding[keyPath: key]))
            YGNodeStyleSetMargin(ref, edge, Float(style.margin[keyPath: key]))
        }
    }
}

private func measured(_ value: CGFloat, _ limit: Float, _ mode: YGMeasureMode) -> Float {
    if mode == .exactly { return limit }
    let result = value.isFinite ? Float(max(0, value)) : 0
    return mode == .atMost ? min(result, limit) : result
}

private extension FlexAlignment {
    var yoga: YGAlign {
        switch self {
        case .start: .flexStart
        case .center: .center
        case .end: .flexEnd
        case .stretch: .stretch
        }
    }
}

private extension FlexJustification {
    var yoga: YGJustify {
        switch self {
        case .start: .flexStart
        case .center: .center
        case .end: .flexEnd
        case .spaceBetween: .spaceBetween
        case .spaceAround: .spaceAround
        case .spaceEvenly: .spaceEvenly
        }
    }
}
