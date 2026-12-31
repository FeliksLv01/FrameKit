import Foundation

/// Row removals use old offsets. Insertions and updates use final offsets.
/// Both snapshots must have unique IDs. Build off the main actor for large data sets.
public struct ListTransition<Model: Identifiable & Equatable> {
    let source: [Model]
    public let models: [Model]
    public let removed: IndexSet
    public let inserted: IndexSet
    public let updated: IndexSet

    public init(from old: [Model], to new: [Model]) {
        assert(Set(old.lazy.map(\.id)).count == old.count && Set(new.lazy.map(\.id)).count == new.count,
               "ListView requires unique model IDs in each snapshot")
        source = old
        models = new
        var removals = IndexSet()
        var insertions = IndexSet()
        var updates = IndexSet()

        // A page at either end or a single splice needs no identity dictionary.
        let limit = min(old.count, new.count)
        var left = 0
        while left < limit, old[left].id == new[left].id {
            if old[left] != new[left] { updates.insert(left) }
            left += 1
        }
        var a = old.count
        var b = new.count
        while a > left, b > left, old[a - 1].id == new[b - 1].id {
            a -= 1
            b -= 1
            if old[a] != new[b] { updates.insert(b) }
        }
        if left == a || left == b {
            removals = IndexSet(integersIn: left..<a)
            insertions = IndexSet(integersIn: left..<b)
        } else {
            // Keep a longest increasing subsequence of old offsets. A moved row
            // becomes one removal and one insertion, even on a complete reversal.
            var offsets = [Model.ID: Int](minimumCapacity: a - left)
            for i in left..<a { offsets[old[i].id] = i }
            var tails: [Int] = []
            var previous = Array(repeating: -1, count: b - left)
            var matches: [(old: Int, new: Int)] = []
            for i in left..<b {
                guard let j = offsets[new[i].id] else { continue }
                var lo = 0, hi = tails.count
                while lo < hi {
                    let mid = (lo + hi) / 2
                    if matches[tails[mid]].old < j { lo = mid + 1 } else { hi = mid }
                }
                if lo > 0 { previous[matches.count] = tails[lo - 1] }
                if lo == tails.count { tails.append(matches.count) } else { tails[lo] = matches.count }
                matches.append((j, i))
            }
            var cursor = tails.last ?? -1
            var kept: [(old: Int, new: Int)] = []
            while cursor >= 0 {
                kept.append(matches[cursor])
                cursor = previous[cursor]
            }
            var x = left, y = left
            for (j, i) in kept.reversed() {
                removals.insert(integersIn: x..<j)
                insertions.insert(integersIn: y..<i)
                if old[j] != new[i] { updates.insert(i) }
                x = j + 1
                y = i + 1
            }
            removals.insert(integersIn: x..<a)
            insertions.insert(integersIn: y..<b)
        }
        removed = removals
        inserted = insertions
        updated = updates
    }
}

extension ListTransition: Sendable where Model: Sendable {}

public enum ListEdge: Sendable { case top, bottom }
public enum ListScrollPosition: Sendable { case top, center, bottom, nearest }

/// The reference point to keep stable across a mutation.
public enum ListScrollAnchor<ID: Hashable> {
    case top, bottom, item(ID), none
    /// Follow new entries only when already near the bottom. Otherwise keep the top row stable.
    case bottomIfAtEnd(tolerance: CGFloat = 1)
}

extension ListScrollAnchor: Sendable where ID: Sendable {}
