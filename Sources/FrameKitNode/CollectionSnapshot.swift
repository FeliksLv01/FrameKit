import AppKit
import FrameKit

public struct CollectionSection<Model: Identifiable & Equatable & Sendable>: Identifiable, Equatable, Sendable {
    public let id: String
    public var items: [Model]

    public init(id: String, items: [Model]) {
        self.id = id
        self.items = items
    }
}

public enum CollectionAxis: Sendable { case vertical, horizontal }

struct CollectionGeometry: Sendable {
    var frames: [IndexPath: CGRect] = [:]
    var order: [IndexPath] = []
    var size: CGSize = .zero
}

/// Single-axis layout with a binary search over precomputed extents.
final class LinearNodeLayout: NSCollectionViewLayout {
    var geometry = CollectionGeometry()
    var horizontal = false
    var target: CGPoint?

    override var collectionViewContentSize: CGSize { geometry.size }

    override func targetContentOffset(forProposedContentOffset proposedContentOffset: NSPoint) -> NSPoint {
        target ?? proposedContentOffset
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard let frame = geometry.frames[indexPath] else { return nil }
        let attributes = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
        attributes.frame = frame
        return attributes
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        guard let collectionView, !rect.isEmpty else { return [] }
        let order = geometry.order
        var low = 0, high = order.count
        while low < high {
            let middle = (low + high) / 2
            let frame = geometry.frames[order[middle]]!
            if horizontal ? frame.maxX <= rect.minX : frame.maxY <= rect.minY { low = middle + 1 }
            else { high = middle }
        }
        var result: [NSCollectionViewLayoutAttributes] = []
        while low < order.count {
            let path = order[low]
            let frame = geometry.frames[path]!
            if horizontal ? frame.minX >= rect.maxX : frame.minY >= rect.maxY { break }
            if path.section < collectionView.numberOfSections,
               path.item < collectionView.numberOfItems(inSection: path.section),
               let attributes = layoutAttributesForItem(at: path) { result.append(attributes) }
            low += 1
        }
        return result
    }
}

struct CollectionChanges: Sendable {
    var removeSections = IndexSet()
    var insertSections = IndexSet()
    var removeItems: Set<IndexPath> = []
    var insertItems: Set<IndexPath> = []
    var structural: Bool {
        !removeSections.isEmpty || !insertSections.isEmpty || !removeItems.isEmpty || !insertItems.isEmpty
    }
    var resized = false
}

struct CollectionSnapshot<Model: Identifiable & Equatable & Sendable>: Sendable where Model.ID: Sendable {
    typealias Section = CollectionSection<Model>
    typealias Factory = @Sendable (Model, CGSize, CGFloat) -> CollectionCell
    var sections: [Section] = []
    var paths: [Model.ID: IndexPath] = [:]
    var cells: [Model.ID: CollectionCell] = [:]
    var geometry = CollectionGeometry()
    var viewport = CGSize.zero
    var scale: CGFloat = 0

    func model(at path: IndexPath) -> Model? {
        guard sections.indices.contains(path.section), sections[path.section].items.indices.contains(path.item) else { return nil }
        return sections[path.section].items[path.item]
    }

    func preparing(_ next: [Section], viewport: CGSize, scale: CGFloat, horizontal: Bool, inverted: Bool,
                   invalidated: Set<Model.ID>, factory: Factory, cancelled: () -> Bool) -> (Self, CollectionChanges)? {
        var result = Self()
        result.sections = next
        result.viewport = viewport
        result.scale = scale
        var changes = CollectionChanges()
        changes.resized = self.viewport != viewport
        precondition(Set(next.map(\.id)).count == next.count, "Duplicate section ID")
        let transition = ListTransition(from: sections, to: next)
        changes.removeSections = transition.removed
        changes.insertSections = transition.inserted
        let oldIndices = Dictionary(uniqueKeysWithValues: sections.enumerated().map { ($1.id, $0) })
        var offset: CGFloat = 0
        for (section, group) in next.enumerated() {
            if cancelled() { return nil }
            if !transition.inserted.contains(section), let old = oldIndices[group.id], transition.updated.contains(section) {
                let items = ListTransition(from: sections[old].items, to: group.items)
                for index in items.removed { changes.removeItems.insert(IndexPath(item: index, section: old)) }
                for index in items.inserted { changes.insertItems.insert(IndexPath(item: index, section: section)) }
            }
            for (item, model) in group.items.enumerated() {
                if cancelled() { return nil }
                let path = IndexPath(item: item, section: section)
                let id = model.id
                precondition(result.paths.updateValue(path, forKey: id) == nil, "Duplicate item ID")
                let cell: CollectionCell
                if self.viewport == viewport, self.scale == scale, !invalidated.contains(id), let old = paths[id],
                   self.model(at: old) == model, let existing = cells[id] {
                    cell = existing
                } else {
                    cell = factory(model, viewport, scale)
                    if cells[id]?.size != cell.size { changes.resized = true }
                }
                result.cells[id] = cell
                let size = cell.size
                let rect = horizontal
                    ? CGRect(x: offset, y: 0, width: size.width, height: viewport.height)
                    : CGRect(x: 0, y: offset, width: viewport.width, height: size.height)
                result.geometry.frames[path] = rect
                result.geometry.order.append(path)
                offset += horizontal ? size.width : size.height
            }
        }
        result.geometry.size = horizontal
            ? CGSize(width: max(viewport.width, offset), height: viewport.height)
            : CGSize(width: viewport.width, height: max(viewport.height, offset))
        if inverted {
            result.geometry.order.reverse()
            for path in result.geometry.order {
                var frame = result.geometry.frames[path]!
                if horizontal { frame.origin.x = result.geometry.size.width - frame.maxX }
                else { frame.origin.y = result.geometry.size.height - frame.maxY }
                result.geometry.frames[path] = frame
            }
        }
        return (result, changes)
    }
}
