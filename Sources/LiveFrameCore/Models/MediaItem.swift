import Foundation
import CoreGraphics

public enum MediaKind: String, Codable, Equatable, Sendable {
    case photo
    case livePhoto
    case video
}

public struct MediaItem: Identifiable, Hashable, Sendable {
    /// Stable identifier: PHAsset.localIdentifier or file URL path
    public let id: String
    public let kind: MediaKind
    public let creationDate: Date?
    public let duration: TimeInterval
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let sourceType: MediaSourceType
    /// Non-nil for local folder items
    public let fileURL: URL?
    /// Paired .mov URL for local folder Live Photos, if any
    public let pairedVideoURL: URL?

    public var pixelSize: CGSize? {
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        return CGSize(width: pixelWidth, height: pixelHeight)
    }

    public init(
        id: String,
        kind: MediaKind,
        creationDate: Date? = nil,
        duration: TimeInterval = 0,
        pixelWidth: Int = 0,
        pixelHeight: Int = 0,
        sourceType: MediaSourceType,
        fileURL: URL? = nil,
        pairedVideoURL: URL? = nil
    ) {
        self.id = id
        self.kind = kind
        self.creationDate = creationDate
        self.duration = duration
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.sourceType = sourceType
        self.fileURL = fileURL
        self.pairedVideoURL = pairedVideoURL
    }
}

public enum AlbumCategory: String, Sendable, CaseIterable {
    case smart
    case user
    case shared
}

public struct AlbumSummary: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let category: AlbumCategory
    public let estimatedCount: Int

    public init(id: String, title: String, category: AlbumCategory, estimatedCount: Int) {
        self.id = id
        self.title = title
        self.category = category
        self.estimatedCount = estimatedCount
    }
}

public enum PhotosAuthState: String, Sendable {
    case notDetermined
    case restricted
    case denied
    case authorized
    case limited

    public var canReadPhotos: Bool {
        self == .authorized || self == .limited
    }

    public var localizationKey: String {
        switch self {
        case .notDetermined: return "settings.general.status.not_determined"
        case .restricted: return "settings.general.status.restricted"
        case .denied: return "settings.general.status.denied"
        case .authorized: return "settings.general.status.authorized"
        case .limited: return "settings.general.status.limited"
        }
    }
}
