import XCTest
import CoreGraphics
@testable import LiveFrameCore

final class ThumbnailCacheTests: XCTestCase {
    private func makeTinyCGImage(width: Int = 16, height: Int = 16) -> CGImage {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return ctx.makeImage()!
    }

    func testMemoryCacheInsertAndClear() {
        let cache = ThumbnailCache(countLimit: 4, totalCostLimit: 1024 * 1024)
        let key = ThumbnailCache.makeKey(itemID: "asset-1", pixelSize: CGSize(width: 340, height: 340))
        XCTAssertEqual(key, "asset-1|340x340")

        let img = makeTinyCGImage()
        cache.insert(img, forKey: key)
        XCTAssertNotNil(cache.image(forKey: key))
        XCTAssertGreaterThanOrEqual(cache.approxImageCount, 1)

        cache.removeAllImages()
        XCTAssertNil(cache.image(forKey: key))
        XCTAssertEqual(cache.approxImageCount, 0)
    }

    func testDiskCachePrunesOldestEntriesWhenOverCap() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LiveFrameCacheTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = ThumbnailCache(maxDiskCacheBytes: 2500, customDiskDirectory: tempDir)
        let payload = Data(repeating: 0xAB, count: 1000)

        let f1 = cache.cachedVideoURL(forAssetID: "a1")
        let f2 = cache.cachedVideoURL(forAssetID: "a2")
        let f3 = cache.cachedVideoURL(forAssetID: "a3")

        try payload.write(to: f1)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -300)], ofItemAtPath: f1.path)
        try payload.write(to: f2)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -200)], ofItemAtPath: f2.path)
        try payload.write(to: f3)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -100)], ofItemAtPath: f3.path)

        XCTAssertEqual(cache.diskCacheByteSize(), 3000)
        cache.pruneDiskCacheIfNeeded()

        XCTAssertLessThanOrEqual(cache.diskCacheByteSize(), 2500)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f1.path), "Oldest file should be evicted first")
        XCTAssertTrue(FileManager.default.fileExists(atPath: f3.path), "Newest file should remain")
    }
}
