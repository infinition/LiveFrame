import XCTest
@testable import LiveFrameCore

final class MediaPlaylistTests: XCTestCase {
    private func makeItems(count: Int) -> [MediaItem] {
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        return (0..<count).map { i in
            MediaItem(
                id: "item-\(i)",
                kind: i % 3 == 0 ? .livePhoto : .photo,
                creationDate: baseDate.addingTimeInterval(Double(i * 3600)),
                sourceType: .photosAlbum
            )
        }
    }

    func testAlbumOrderAndAdvanceRetreatWrapAround() {
        var playlist = MediaPlaylist()
        let items = makeItems(count: 3)
        playlist.update(items: items, order: .albumOrder)

        XCTAssertEqual(playlist.count, 3)
        XCTAssertEqual(playlist.currentItem?.id, "item-0")
        XCTAssertEqual(playlist.advance()?.id, "item-1")
        XCTAssertEqual(playlist.advance()?.id, "item-2")
        XCTAssertEqual(playlist.advance()?.id, "item-0")
        XCTAssertEqual(playlist.retreat()?.id, "item-2")
    }

    func testNewestAndOldestFirstOrdering() {
        var playlist = MediaPlaylist()
        let items = makeItems(count: 4)

        playlist.update(items: items, order: .newestFirst)
        XCTAssertEqual(playlist.allOrderedItems().map(\.id), ["item-3", "item-2", "item-1", "item-0"])

        playlist.update(items: items, order: .oldestFirst)
        XCTAssertEqual(playlist.allOrderedItems().map(\.id), ["item-0", "item-1", "item-2", "item-3"])
    }

    func testPreserveCurrentItemOnUpdate() {
        var playlist = MediaPlaylist()
        let items = makeItems(count: 5)
        playlist.update(items: items, order: .albumOrder, preserveCurrentID: "item-3")
        XCTAssertEqual(playlist.currentItem?.id, "item-3")
    }

    func testShuffleCycleAvoidsBoundaryRepeat() {
        var playlist = MediaPlaylist()
        let items = makeItems(count: 5)
        playlist.update(items: items, order: .shuffle)

        var seenInCycle: Set<String> = []
        if let first = playlist.currentItem?.id {
            seenInCycle.insert(first)
        }
        var lastID = playlist.currentItem?.id
        for _ in 0..<4 {
            let next = playlist.advance()
            XCTAssertNotNil(next)
            seenInCycle.insert(next!.id)
            lastID = next?.id
        }
        // Full coverage of all 5 items in one cycle
        XCTAssertEqual(seenInCycle.count, 5)

        // Crossing into the next shuffle cycle must not immediately repeat lastID
        let nextCycleFirst = playlist.advance()
        XCTAssertNotEqual(nextCycleFirst?.id, lastID)
    }

    func testLazyIndexPlaylistLargeLibraryWindowAndAntiRepeat() {
        var lazy = LazyIndexPlaylist(maxCycleWindow: 50)
        lazy.configure(count: 100_000, shuffled: true)
        XCTAssertEqual(lazy.count, 100_000)

        var seen: Set<Int> = []
        if let first = lazy.currentSourceIndex {
            seen.insert(first)
        }
        var last = lazy.currentSourceIndex
        for _ in 0..<49 {
            let next = lazy.advance()
            XCTAssertNotNil(next)
            seen.insert(next!)
            last = next
        }
        XCTAssertEqual(seen.count, 50)

        // Next cycle must not repeat last element immediately
        let nextCycleFirst = lazy.advance()
        XCTAssertNotEqual(nextCycleFirst, last)
    }

    func testLazyIndexPlaylistSequentialPreservesIndex() {
        var lazy = LazyIndexPlaylist(maxCycleWindow: 100)
        lazy.configure(count: 10, shuffled: false, preserveSourceIndex: 4)
        XCTAssertEqual(lazy.currentSourceIndex, 4)
        XCTAssertEqual(lazy.advance(), 5)
        XCTAssertEqual(lazy.retreat(), 4)
    }
}
