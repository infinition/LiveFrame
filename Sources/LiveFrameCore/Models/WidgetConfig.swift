import Foundation
import CoreGraphics

public enum WidgetSize: String, Codable, CaseIterable, Sendable, Identifiable {
    case small
    case medium
    case large
    case extraLarge

    public var id: String { rawValue }

    /// Exact Apple macOS desktop WidgetKit dimensions in points.
    public var dimensions: CGSize {
        switch self {
        case .small:
            return CGSize(width: 170, height: 170)
        case .medium:
            return CGSize(width: 364, height: 170)
        case .large:
            return CGSize(width: 364, height: 376)
        case .extraLarge:
            return CGSize(width: 752, height: 376)
        }
    }

    public var cornerRadius: CGFloat {
        22.0
    }

    public var localizationKey: String {
        switch self {
        case .small: return "size.small"
        case .medium: return "size.medium"
        case .large: return "size.large"
        case .extraLarge: return "size.extra_large"
        }
    }
}

public enum MediaSourceType: String, Codable, CaseIterable, Sendable {
    case photosAlbum
    case localFolder
}

public enum RotationIntervalPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case manual
    case oneMinute
    case fiveMinutes
    case fifteenMinutes
    case thirtyMinutes
    case oneHour
    case threeHours
    case sixHours
    case twelveHours
    case twentyFourHours
    case custom

    public var id: String { rawValue }

    public var seconds: TimeInterval? {
        switch self {
        case .manual: return nil
        case .oneMinute: return 60
        case .fiveMinutes: return 300
        case .fifteenMinutes: return 900
        case .thirtyMinutes: return 1800
        case .oneHour: return 3600
        case .threeHours: return 10800
        case .sixHours: return 21600
        case .twelveHours: return 43200
        case .twentyFourHours: return 86400
        case .custom: return nil
        }
    }

    public var localizationKey: String {
        switch self {
        case .manual: return "interval.manual"
        case .oneMinute: return "interval.1m"
        case .fiveMinutes: return "interval.5m"
        case .fifteenMinutes: return "interval.15m"
        case .thirtyMinutes: return "interval.30m"
        case .oneHour: return "interval.1h"
        case .threeHours: return "interval.3h"
        case .sixHours: return "interval.6h"
        case .twelveHours: return "interval.12h"
        case .twentyFourHours: return "interval.24h"
        case .custom: return "interval.custom"
        }
    }
}

public enum PlaybackOrder: String, Codable, CaseIterable, Sendable, Identifiable {
    case shuffle
    case newestFirst
    case oldestFirst
    case albumOrder

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .shuffle: return "order.shuffle"
        case .newestFirst: return "order.newest_first"
        case .oldestFirst: return "order.oldest_first"
        case .albumOrder: return "order.album_order"
        }
    }
}

public enum TransitionStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case crossfade
    case slide
    case instant

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .crossfade: return "transition.crossfade"
        case .slide: return "transition.slide"
        case .instant: return "transition.instant"
        }
    }
}

public enum ContentFillMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case fill
    case fit

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .fill: return "fill.fill"
        case .fit: return "fill.fit"
        }
    }
}

public enum DesktopTintMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case alwaysColor
    case subtleDim
    case monochromeWhenInactive

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .alwaysColor: return "tint.always_color"
        case .subtleDim: return "tint.subtle_dim"
        case .monochromeWhenInactive: return "tint.monochrome"
        }
    }
}

public enum OverlayVisibility: String, Codable, CaseIterable, Sendable, Identifiable {
    case never
    case onHover
    case always

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .never: return "visibility.never"
        case .onHover: return "visibility.on_hover"
        case .always: return "visibility.always"
        }
    }
}

public struct WidgetPosition: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

public struct WidgetConfig: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var isVisible: Bool
    public var size: WidgetSize
    public var position: WidgetPosition?

    // Media source
    public var sourceType: MediaSourceType
    /// PHAssetCollection.localIdentifier, or nil for Recents
    public var albumIdentifier: String?
    public var albumTitle: String?
    public var folderPath: String?

    // Hover playback
    public var playLivePhotosOnHover: Bool
    public var includeVideos: Bool
    public var playVideosOnHover: Bool
    public var loopVideosOnHover: Bool
    public var playAudioOnHover: Bool
    /// Delay in milliseconds before decoding video on hover (prevents accidental cursor sweeps)
    public var hoverActivationDelayMs: Int

    // Navigation & gestures
    public var enableTwoFingerSwipe: Bool
    public var invertSwipeDirection: Bool
    public var showHoverArrows: Bool

    // Slideshow & rotation
    public var rotationPreset: RotationIntervalPreset
    public var customIntervalMinutes: Int
    public var playbackOrder: PlaybackOrder
    public var transitionStyle: TransitionStyle

    // Appearance & desktop
    public var fillMode: ContentFillMode
    public var desktopTintMode: DesktopTintMode
    public var badgeVisibility: OverlayVisibility
    public var dateOverlayVisibility: OverlayVisibility
    public var isPositionLocked: Bool
    public var snapToGrid: Bool

    public init(
        id: UUID = UUID(),
        name: String = "Widget 1",
        isVisible: Bool = true,
        size: WidgetSize = .medium,
        position: WidgetPosition? = nil,
        sourceType: MediaSourceType = .photosAlbum,
        albumIdentifier: String? = nil,
        albumTitle: String? = nil,
        folderPath: String? = nil,
        playLivePhotosOnHover: Bool = true,
        includeVideos: Bool = false,
        playVideosOnHover: Bool = true,
        loopVideosOnHover: Bool = true,
        playAudioOnHover: Bool = false,
        hoverActivationDelayMs: Int = 180,
        enableTwoFingerSwipe: Bool = true,
        invertSwipeDirection: Bool = false,
        showHoverArrows: Bool = true,
        rotationPreset: RotationIntervalPreset = .oneHour,
        customIntervalMinutes: Int = 10,
        playbackOrder: PlaybackOrder = .shuffle,
        transitionStyle: TransitionStyle = .crossfade,
        fillMode: ContentFillMode = .fill,
        desktopTintMode: DesktopTintMode = .alwaysColor,
        badgeVisibility: OverlayVisibility = .onHover,
        dateOverlayVisibility: OverlayVisibility = .never,
        isPositionLocked: Bool = false,
        snapToGrid: Bool = true
    ) {
        self.id = id
        self.name = name
        self.isVisible = isVisible
        self.size = size
        self.position = position
        self.sourceType = sourceType
        self.albumIdentifier = albumIdentifier
        self.albumTitle = albumTitle
        self.folderPath = folderPath
        self.playLivePhotosOnHover = playLivePhotosOnHover
        self.includeVideos = includeVideos
        self.playVideosOnHover = playVideosOnHover
        self.loopVideosOnHover = loopVideosOnHover
        self.playAudioOnHover = playAudioOnHover
        self.hoverActivationDelayMs = hoverActivationDelayMs
        self.enableTwoFingerSwipe = enableTwoFingerSwipe
        self.invertSwipeDirection = invertSwipeDirection
        self.showHoverArrows = showHoverArrows
        self.rotationPreset = rotationPreset
        self.customIntervalMinutes = customIntervalMinutes
        self.playbackOrder = playbackOrder
        self.transitionStyle = transitionStyle
        self.fillMode = fillMode
        self.desktopTintMode = desktopTintMode
        self.badgeVisibility = badgeVisibility
        self.dateOverlayVisibility = dateOverlayVisibility
        self.isPositionLocked = isPositionLocked
        self.snapToGrid = snapToGrid
    }

    /// Effective auto-rotation interval in seconds, or nil if manual-only.
    public var effectiveRotationInterval: TimeInterval? {
        switch rotationPreset {
        case .manual:
            return nil
        case .custom:
            let clamped = max(1, min(customIntervalMinutes, 10_080))
            return TimeInterval(clamped * 60)
        default:
            return rotationPreset.seconds
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var language: AppLanguage
    public var launchAtLogin: Bool
    public var pauseWhenOccluded: Bool
    public var respectLowPowerMode: Bool
    public var disableHoverVideoOnBattery: Bool
    public var widgets: [WidgetConfig]

    public init(
        language: AppLanguage = .system,
        launchAtLogin: Bool = false,
        pauseWhenOccluded: Bool = true,
        respectLowPowerMode: Bool = true,
        disableHoverVideoOnBattery: Bool = false,
        widgets: [WidgetConfig] = []
    ) {
        self.language = language
        self.launchAtLogin = launchAtLogin
        self.pauseWhenOccluded = pauseWhenOccluded
        self.respectLowPowerMode = respectLowPowerMode
        self.disableHoverVideoOnBattery = disableHoverVideoOnBattery
        self.widgets = widgets
    }
}
