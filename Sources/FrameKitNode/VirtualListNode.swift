import AppKit

/// Manages visible row views or controllers in a flipped document. The caller owns the
/// document, sets its size and supplies viewports in document coordinates.
@MainActor
public final class VirtualListNode<ID: Hashable & Sendable, Item: AnyObject> {
    public var makeItem: ((Int) -> Item)?
    public var bind: ((Item, Int) -> Void)?
    public var unbind: ((Item) -> Void)? {
        get { storage.unbind }
        set { storage.unbind = newValue }
    }

    private struct Mount {
        let id: ID
        let item: Item
        let view: NSView
        let key: String?
        var needsBind: Bool
    }

    // Keep teardown on the main actor even if the last reference to the node
    // is released by a background task.
    @MainActor
    private final class Storage {
        var mounted: [Int: Mount] = [:]
        var recycled: [(key: String, item: Item)] = []
        var unbind: ((Item) -> Void)?

        func detach(_ mount: Mount) {
            unbind?(mount.item)
            mount.view.removeFromSuperview()
        }

        func clear() {
            let old = mounted
            mounted.removeAll()
            recycled.removeAll()
            for mount in old.values { detach(mount) }
        }
    }

    private struct Request {
        let layout: VirtualListLayout<ID>?
        var viewport: CGRect
        var changed: IndexSet = []
        var reloaded: IndexSet = []
    }

    private weak var documentView: NSView?
    private let viewForItem: (Item) -> NSView
    private let recycleLimit: Int
    private let storage = Storage()
    private var layout: VirtualListLayout<ID>?
    private var range = 0..<0
    private var dequeued: (id: ObjectIdentifier, key: String)?
    private var applying = false
    private var pending: [Request] = []

    public convenience init(documentView: NSView, recycleLimit: Int = 24) where Item: NSViewController {
        self.init(documentView: documentView, recycleLimit: recycleLimit) { $0.view }
    }

    public convenience init(documentView: NSView, recycleLimit: Int = 24) where Item: NSView {
        self.init(documentView: documentView, recycleLimit: recycleLimit) { $0 }
    }

    private init(documentView: NSView, recycleLimit: Int, viewForItem: @escaping (Item) -> NSView) {
        self.documentView = documentView
        self.recycleLimit = max(0, recycleLimit)
        self.viewForItem = viewForItem
    }

    deinit {
        let storage = storage
        if Thread.isMainThread {
            MainActor.assumeIsolated { storage.clear() }
        } else {
            DispatchQueue.main.async { storage.clear() }
        }
    }

    public var mountedIndices: IndexSet {
        documentView == nil ? [] : IndexSet(storage.mounted.keys)
    }

    public func item(at index: Int) -> Item? {
        documentView == nil ? nil : storage.mounted[index]?.item
    }

    /// Return this controller from makeItem to opt into reuse. The caller
    /// resets controller-specific state in unbind. The limit spans all keys.
    public func dequeue(_ key: String, make: () -> Item) -> Item {
        let item: Item
        if let index = storage.recycled.lastIndex(where: { $0.key == key }) {
            item = storage.recycled.remove(at: index).item
        } else {
            item = make()
        }
        dequeued = (ObjectIdentifier(item), key)
        return item
    }

    public func clearRecycledItems() {
        storage.recycled.removeAll()
    }

    /// Both index sets refer to the incoming layout. A reload asks the factory
    /// for a controller again, even when the ID survived the update.
    public func update(layout: VirtualListLayout<ID>, viewport: CGRect,
                       changed: IndexSet = [], reloaded: IndexSet = []) {
        submit(Request(layout: layout, viewport: viewport, changed: changed, reloaded: reloaded))
    }

    public func scroll(to viewport: CGRect) {
        submit(Request(layout: nil, viewport: viewport))
    }

    private func submit(_ request: Request) {
        if applying {
            // A frame change can synchronously move the clip view. Merge its
            // latest bounds, but keep every layout's invalidations in order.
            if request.layout == nil, !pending.isEmpty {
                pending[pending.count - 1].viewport = request.viewport
            } else {
                pending.append(request)
            }
            return
        }
        applying = true
        defer { applying = false }
        apply(request)
        while !pending.isEmpty { apply(pending.removeFirst()) }
    }

    private func apply(_ request: Request) {
        guard let documentView else {
            layout = nil
            range = 0..<0
            storage.clear()
            return
        }
        guard let next = request.layout ?? layout else { return }
        let visible = next.visibleRange(in: request.viewport)
        let previous = range
        if request.layout == nil, previous == visible { return }
        range = visible
        if request.layout != nil {
            layout = next
            var retained: [Int: Mount] = [:]
            var removed: [Mount] = []
            for var mount in storage.mounted.values {
                guard let index = next.index(for: mount.id), visible.contains(index),
                      next.rows[index].height > 0, !request.reloaded.contains(index) else {
                    removed.append(mount)
                    continue
                }
                mount.needsBind = mount.needsBind || request.changed.contains(index)
                retained[index] = mount
            }
            storage.mounted = retained
            for mount in removed { recycle(mount) }
            for index in visible {
                display(index, in: documentView, layout: next)
            }
        } else {
            // Iterate only the two disjoint edges, including non-overlapping jumps.
            forEachIndex(in: previous, excluding: visible) { index in
                if let mount = storage.mounted.removeValue(forKey: index) { recycle(mount) }
            }
            forEachIndex(in: visible, excluding: previous) { index in
                display(index, in: documentView, layout: next)
            }
        }
    }

    private func forEachIndex(in range: Range<Int>, excluding other: Range<Int>, _ visit: (Int) -> Void) {
        let kept = other.clamped(to: range)
        for index in range.lowerBound..<kept.lowerBound { visit(index) }
        for index in kept.upperBound..<range.upperBound { visit(index) }
    }

    private func display(_ index: Int, in document: NSView, layout: VirtualListLayout<ID>) {
        // A nested update may already have replaced the caller's data source.
        // Leave unfinished bindings dirty for the next reconciliation by ID.
        guard pending.last?.layout == nil, layout.rows[index].height > 0 else { return }
        let mount: Mount
        if let existing = storage.mounted[index] {
            mount = existing
        } else {
            dequeued = nil
            guard let item = makeItem?(index), pending.last?.layout == nil else { return }
            let key = dequeued?.id == ObjectIdentifier(item) ? dequeued?.key : nil
            mount = Mount(id: layout.rows[index].id, item: item, view: viewForItem(item), key: key, needsBind: true)
            storage.mounted[index] = mount
        }
        let view = mount.view
        let frame = layout.frame(at: index)
        if view.frame != frame { view.frame = frame }
        if view.superview !== document { document.addSubview(view, positioned: .below, relativeTo: nil) }
        if mount.needsBind, pending.last?.layout == nil {
            storage.mounted[index]?.needsBind = false
            bind?(mount.item, index)
        }
    }

    private func recycle(_ mount: Mount) {
        storage.detach(mount)
        guard let key = mount.key, recycleLimit > 0 else { return }
        if storage.recycled.count == recycleLimit { storage.recycled.removeFirst() }
        storage.recycled.append((key, mount.item))
    }
}
