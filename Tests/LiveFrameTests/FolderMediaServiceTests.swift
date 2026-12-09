import XCTest
@testable import LiveFrameCore

final class FolderMediaServiceTests: XCTestCase {
    func testFolderScanDetectsPairedLivePhotoAndVideoToggle() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LiveFrameFolderTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Create a plain photo, a paired Live Photo (HEIC + MOV), and a standalone MP4 video
        try Data([0x01]).write(to: tempDir.appendingPathComponent("cat_01.jpg"))
        try Data([0x02]).write(to: tempDir.appendingPathComponent("cat_live.heic"))
        try Data([0x03]).write(to: tempDir.appendingPathComponent("cat_live.mov"))
        try Data([0x04]).write(to: tempDir.appendingPathComponent("cat_clip.mp4"))

        let service = FolderMediaService()

        let withoutVideos = service.scanFolder(at: tempDir.path, includeVideos: false)
        XCTAssertEqual(withoutVideos.count, 2)
        XCTAssertEqual(withoutVideos.filter { $0.kind == .photo }.count, 1)
        let liveItems = withoutVideos.filter { $0.kind == .livePhoto }
        XCTAssertEqual(liveItems.count, 1)
        XCTAssertEqual(liveItems.first?.pairedVideoURL?.lastPathComponent, "cat_live.mov")

        let withVideos = service.scanFolder(at: tempDir.path, includeVideos: true)
        XCTAssertEqual(withVideos.count, 3)
        XCTAssertEqual(withVideos.filter { $0.kind == .video }.count, 1)
        XCTAssertEqual(withVideos.first(where: { $0.kind == .video })?.fileURL?.lastPathComponent, "cat_clip.mp4")
    }
}
