import Foundation

/// Memory-efficient index playlist for lazy-backed collections (such as large PHFetchResult albums).
/// Never forces CoreData faulting of the full library; stores only integer indices.
public struct LazyIndexPlaylist: Sendable {
    private var indices: [Int] = []
    private var totalCount: Int = 0
    private var cursor: Int = 0
    private var shuffled: Bool = true
    private let maxCycleWindow: Int

    public init(maxCycleWindow: Int = 2000) {
        self.maxCycleWindow = maxCycleWindow
    }

    public var count: Int { totalCount }
    public var isEmpty: Bool { totalCount == 0 }

    public var currentSourceIndex: Int? {
        guard !indices.isEmpty, indices.indices.contains(cursor) else { return nil }
        return indices[cursor]
    }

    public var nextSourceIndex: Int? {
        guard indices.count > 1 else { return nil }
        return indices[(cursor + 1) % indices.count]
    }

    public var previousSourceIndex: Int? {
        guard indices.count > 1 else { return nil }
        return indices[(cursor - 1 + indices.count) % indices.count]
    }

    public mutating func configure(count: Int, shuffled: Bool, preserveSourceIndex: Int? = nil) {
        self.totalCount = max(0, count)
        self.shuffled = shuffled
        self.cursor = 0

        guard totalCount > 0 else {
            self.indices = []
            return
        }

        if !shuffled {
            // Sequential: store cursor directly without allocating a huge array if huge
            if totalCount <= maxCycleWindow {
                self.indices = Array(0..<totalCount)
            } else {
                // Keep a sliding window only when needed; for sequential we can just store indices up to totalCount
                // Even 100k Ints is 800KB, or even simpler: cap sequential array? No, keep exact 0..<totalCount only if needed,
                // wait: for sequential we can just compute directly! Let's build window around preserveSourceIndex.
                let start = preserveSourceIndex.map { max(0, min($0, totalCount - 1)) } ?? 0
                var seq: [Int] = []
                seq.reserveCapacity(min(totalCount, maxCycleWindow))
                for offset in 0..<min(totalCount, maxCycleWindow) {
                    seq.append((start + offset) % totalCount)
                }
                self.indices = seq
                self.cursor = 0
                return
            }
            if let preserved = preserveSourceIndex, preserved >= 0, preserved < totalCount {
                self.cursor = preserved
            }
            return
        }

        buildShuffledCycle(avoidFirst: nil, includeAndPinFirst: preserveSourceIndex)
    }

    @discardableResult
    public mutating func advance() -> Int? {
        guard !indices.isEmpty else { return nil }
        guard indices.count > 1 else { return indices[0] }

        if cursor + 1 < indices.count {
            cursor += 1
        } else {
            let lastIdx = indices[cursor]
            if shuffled {
                buildShuffledCycle(avoidFirst: lastIdx, includeAndPinFirst: nil)
            } else if totalCount > maxCycleWindow {
                let nextStart = (lastIdx + 1) % totalCount
                var seq: [Int] = []
                seq.reserveCapacity(maxCycleWindow)
                for offset in 0..<maxCycleWindow {
                    seq.append((nextStart + offset) % totalCount)
                }
                self.indices = seq
                self.cursor = 0
            } else {
                cursor = 0
            }
        }
        return indices[cursor]
    }

    @discardableResult
    public mutating func retreat() -> Int? {
        guard !indices.isEmpty else { return nil }
        guard indices.count > 1 else { return indices[0] }
        cursor = (cursor - 1 + indices.count) % indices.count
        return indices[cursor]
    }

    private mutating func buildShuffledCycle(avoidFirst: Int?, includeAndPinFirst: Int?) {
        if totalCount <= maxCycleWindow {
            var perm = Array(0..<totalCount)
            perm.shuffle()
            if let pin = includeAndPinFirst, let pos = perm.firstIndex(of: pin) {
                perm.swapAt(0, pos)
            } else if let avoid = avoidFirst, perm.count > 1, perm[0] == avoid {
                perm.swapAt(0, perm.count - 1)
            }
            self.indices = perm
            self.cursor = 0
        } else {
            // Sample maxCycleWindow distinct indices uniformly in O(maxCycleWindow) without touching totalCount elements
            var picked = Set<Int>()
            picked.reserveCapacity(maxCycleWindow)
            var list: [Int] = []
            list.reserveCapacity(maxCycleWindow)

            if let pin = includeAndPinFirst, pin >= 0, pin < totalCount {
                picked.insert(pin)
                list.append(pin)
            }

            while list.count < maxCycleWindow {
                let candidate = Int.random(in: 0..<totalCount)
                if picked.insert(candidate).inserted {
                    list.append(candidate)
                }
            }

            if includeAndPinFirst == nil, let avoid = avoidFirst, list.count > 1, list[0] == avoid {
                list.swapAt(0, list.count - 1)
            }
            self.indices = list
            self.cursor = 0
        }
    }
}

public struct MediaPlaylist: Sendable {
    private var orderedItems: [MediaItem] = []
    private var currentIndex: Int = 0
    private var order: PlaybackOrder = .shuffle

    public init() {}

    public var count: Int { orderedItems.count }
    public var isEmpty: Bool { orderedItems.isEmpty }
    public var index: Int { currentIndex }

    public var currentItem: MediaItem? {
        guard !orderedItems.isEmpty, orderedItems.indices.contains(currentIndex) else {
            return nil
        }
        return orderedItems[currentIndex]
    }

    public var nextPreviewItem: MediaItem? {
        guard orderedItems.count > 1 else { return nil }
        let nextIdx = (currentIndex + 1) % orderedItems.count
        return orderedItems[nextIdx]
    }

    public var previousPreviewItem: MediaItem? {
        guard orderedItems.count > 1 else { return nil }
        let prevIdx = (currentIndex - 1 + orderedItems.count) % orderedItems.count
        return orderedItems[prevIdx]
    }

    public mutating func update(items: [MediaItem], order: PlaybackOrder, preserveCurrentID: String? = nil) {
        self.order = order
        guard !items.isEmpty else {
            self.orderedItems = []
            self.currentIndex = 0
            return
        }

        let arranged: [MediaItem]
        switch order {
        case .albumOrder:
            arranged = items
        case .newestFirst:
            arranged = items.sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
        case .oldestFirst:
            arranged = items.sorted { ($0.creationDate ?? .distantFuture) < ($1.creationDate ?? .distantFuture) }
        case .shuffle:
            arranged = items.shuffled()
        }

        self.orderedItems = arranged

        if let targetID = preserveCurrentID,
           let foundIdx = arranged.firstIndex(where: { $0.id == targetID }) {
            self.currentIndex = foundIdx
        } else {
            self.currentIndex = 0
        }
    }

    @discardableResult
    public mutating func advance() -> MediaItem? {
        guard !orderedItems.isEmpty else { return nil }
        guard orderedItems.count > 1 else { return orderedItems[0] }

        if currentIndex + 1 < orderedItems.count {
            currentIndex += 1
        } else {
            if order == .shuffle {
                let lastID = orderedItems[currentIndex].id
                orderedItems.shuffle()
                if orderedItems.count > 1, orderedItems[0].id == lastID {
                    orderedItems.swapAt(0, orderedItems.count - 1)
                }
            }
            currentIndex = 0
        }
        return orderedItems[currentIndex]
    }

    @discardableResult
    public mutating func retreat() -> MediaItem? {
        guard !orderedItems.isEmpty else { return nil }
        guard orderedItems.count > 1 else { return orderedItems[0] }

        currentIndex = (currentIndex - 1 + orderedItems.count) % orderedItems.count
        return orderedItems[currentIndex]
    }

    public func allOrderedItems() -> [MediaItem] {
        orderedItems
    }
}
