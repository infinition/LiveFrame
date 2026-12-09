import Foundation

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
                // Avoid showing the same photo twice in a row across shuffle boundary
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
