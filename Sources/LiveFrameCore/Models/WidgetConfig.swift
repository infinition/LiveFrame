import Foundation
import CoreGraphics

public enum WidgetSize: String, Codable, CaseIterable, Sendable, Identifiable {
    case small
    case medium
    case large
    case extraLarge
    case custom

    public var id: String { rawValue }

    /// Exact Apple macOS desktop WidgetKit dimensions in points (with default for custom).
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
        case .custom:
            return CGSize(width: 320, height: 320)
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
        case .custom: return "size.custom"
        }
    }
}

public enum MediaSourceType: String, Codable, CaseIterable, Sendable {
    case photosAlbum
    case localFolder
}

public enum RotationIntervalPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case manual
    case tenSeconds
    case thirtySeconds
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

    /// Ordered stops for the interactive interval slider.
    public static let sliderStops: [RotationIntervalPreset] = [
        .tenSeconds,
        .thirtySeconds,
        .oneMinute,
        .fiveMinutes,
        .fifteenMinutes,
        .thirtyMinutes,
        .oneHour,
        .threeHours,
        .sixHours,
        .twelveHours,
        .twentyFourHours,
        .manual
    ]

    public var seconds: TimeInterval? {
        switch self {
        case .manual: return nil
        case .tenSeconds: return 10
        case .thirtySeconds: return 30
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
        case .tenSeconds: return "interval.10s"
        case .thirtySeconds: return "interval.30s"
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

public enum DisplayScope: String, Codable, CaseIterable, Sendable, Identifiable {
    case singleDisplay
    case allDisplays

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .singleDisplay: return "display_scope.single"
        case .allDisplays: return "display_scope.all"
        }
    }
}

public enum SpaceBehavior: String, Codable, CaseIterable, Sendable, Identifiable {
    case allSpaces
    case assignedSpaceOnly

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .allSpaces: return "space.all"
        case .assignedSpaceOnly: return "space.assigned_only"
        }
    }
}

public enum AdaptiveAnchorCorner: String, Codable, CaseIterable, Sendable, Identifiable {
    case bottomLeft
    case bottomRight

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .bottomLeft: return "size.anchor.bottom_left"
        case .bottomRight: return "size.anchor.bottom_right"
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
    public var customWidth: Double
    public var customHeight: Double
    public var adaptToImageAspectRatio: Bool
    public var adaptiveAnchorCorner: AdaptiveAnchorCorner
    public var showResizeGrip: Bool
    public var position: WidgetPosition?
    public var displayScope: DisplayScope
    public var displayID: UInt32?
    public var relativePosition: WidgetPosition?
    public var hideWhenDisplayDisconnected: Bool
    public var spaceBehavior: SpaceBehavior

    // Pin & per-widget local hide list
    public var pinnedItemID: String?
    public var pinnedZoomScale: Double?
    public var pinnedZoomOffsetX: Double?
    public var pinnedZoomOffsetY: Double?
    public var hiddenItemIDs: [String]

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
        customWidth: Double = 320,
        customHeight: Double = 320,
        adaptToImageAspectRatio: Bool = false,
        adaptiveAnchorCorner: AdaptiveAnchorCorner = .bottomRight,
        showResizeGrip: Bool = true,
        position: WidgetPosition? = nil,
        displayScope: DisplayScope = .singleDisplay,
        displayID: UInt32? = nil,
        relativePosition: WidgetPosition? = nil,
        hideWhenDisplayDisconnected: Bool = false,
        spaceBehavior: SpaceBehavior = .allSpaces,
        pinnedItemID: String? = nil,
        pinnedZoomScale: Double? = nil,
        pinnedZoomOffsetX: Double? = nil,
        pinnedZoomOffsetY: Double? = nil,
        hiddenItemIDs: [String] = [],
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
        self.customWidth = customWidth
        self.customHeight = customHeight
        self.adaptToImageAspectRatio = adaptToImageAspectRatio
        self.adaptiveAnchorCorner = adaptiveAnchorCorner
        self.showResizeGrip = showResizeGrip
        self.position = position
        self.displayScope = displayScope
        self.displayID = displayID
        self.relativePosition = relativePosition
        self.hideWhenDisplayDisconnected = hideWhenDisplayDisconnected
        self.spaceBehavior = spaceBehavior
        self.pinnedItemID = pinnedItemID
        self.pinnedZoomScale = pinnedZoomScale
        self.pinnedZoomOffsetX = pinnedZoomOffsetX
        self.pinnedZoomOffsetY = pinnedZoomOffsetY
        self.hiddenItemIDs = hiddenItemIDs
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

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        isVisible = try c.decode(Bool.self, forKey: .isVisible)
        size = try c.decode(WidgetSize.self, forKey: .size)
        customWidth = try c.decodeIfPresent(Double.self, forKey: .customWidth) ?? 320
        customHeight = try c.decodeIfPresent(Double.self, forKey: .customHeight) ?? 320
        adaptToImageAspectRatio = try c.decodeIfPresent(Bool.self, forKey: .adaptToImageAspectRatio) ?? false
        adaptiveAnchorCorner = try c.decodeIfPresent(AdaptiveAnchorCorner.self, forKey: .adaptiveAnchorCorner) ?? .bottomRight
        showResizeGrip = try c.decodeIfPresent(Bool.self, forKey: .showResizeGrip) ?? true
        position = try c.decodeIfPresent(WidgetPosition.self, forKey: .position)
        displayScope = try c.decodeIfPresent(DisplayScope.self, forKey: .displayScope) ?? .singleDisplay
        displayID = try c.decodeIfPresent(UInt32.self, forKey: .displayID)
        relativePosition = try c.decodeIfPresent(WidgetPosition.self, forKey: .relativePosition)
        hideWhenDisplayDisconnected = try c.decodeIfPresent(Bool.self, forKey: .hideWhenDisplayDisconnected) ?? false
        spaceBehavior = try c.decodeIfPresent(SpaceBehavior.self, forKey: .spaceBehavior) ?? .allSpaces
        pinnedItemID = try c.decodeIfPresent(String.self, forKey: .pinnedItemID)
        pinnedZoomScale = try c.decodeIfPresent(Double.self, forKey: .pinnedZoomScale)
        pinnedZoomOffsetX = try c.decodeIfPresent(Double.self, forKey: .pinnedZoomOffsetX)
        pinnedZoomOffsetY = try c.decodeIfPresent(Double.self, forKey: .pinnedZoomOffsetY)
        hiddenItemIDs = try c.decodeIfPresent([String].self, forKey: .hiddenItemIDs) ?? []
        sourceType = try c.decode(MediaSourceType.self, forKey: .sourceType)
        albumIdentifier = try c.decodeIfPresent(String.self, forKey: .albumIdentifier)
        albumTitle = try c.decodeIfPresent(String.self, forKey: .albumTitle)
        folderPath = try c.decodeIfPresent(String.self, forKey: .folderPath)
        playLivePhotosOnHover = try c.decode(Bool.self, forKey: .playLivePhotosOnHover)
        includeVideos = try c.decode(Bool.self, forKey: .includeVideos)
        playVideosOnHover = try c.decode(Bool.self, forKey: .playVideosOnHover)
        loopVideosOnHover = try c.decode(Bool.self, forKey: .loopVideosOnHover)
        playAudioOnHover = try c.decode(Bool.self, forKey: .playAudioOnHover)
        hoverActivationDelayMs = try c.decode(Int.self, forKey: .hoverActivationDelayMs)
        enableTwoFingerSwipe = try c.decode(Bool.self, forKey: .enableTwoFingerSwipe)
        invertSwipeDirection = try c.decode(Bool.self, forKey: .invertSwipeDirection)
        showHoverArrows = try c.decode(Bool.self, forKey: .showHoverArrows)
        rotationPreset = try c.decode(RotationIntervalPreset.self, forKey: .rotationPreset)
        customIntervalMinutes = try c.decode(Int.self, forKey: .customIntervalMinutes)
        playbackOrder = try c.decode(PlaybackOrder.self, forKey: .playbackOrder)
        transitionStyle = try c.decode(TransitionStyle.self, forKey: .transitionStyle)
        fillMode = try c.decode(ContentFillMode.self, forKey: .fillMode)
        desktopTintMode = try c.decode(DesktopTintMode.self, forKey: .desktopTintMode)
        badgeVisibility = try c.decode(OverlayVisibility.self, forKey: .badgeVisibility)
        dateOverlayVisibility = try c.decode(OverlayVisibility.self, forKey: .dateOverlayVisibility)
        isPositionLocked = try c.decode(Bool.self, forKey: .isPositionLocked)
        snapToGrid = try c.decode(Bool.self, forKey: .snapToGrid)
    }

    public static let minCustomDimension: CGFloat = 120
    public static let maxCustomDimension: CGFloat = 1200

    /// Base frame size in points from preset or custom dimensions.
    public var baseDimensions: CGSize {
        if size == .custom {
            let w = min(max(CGFloat(customWidth), Self.minCustomDimension), Self.maxCustomDimension)
            let h = min(max(CGFloat(customHeight), Self.minCustomDimension), Self.maxCustomDimension)
            return CGSize(width: w.rounded(), height: h.rounded())
        }
        return size.dimensions
    }

    /// Computes the target widget size in points, optionally adapting to the displayed image's aspect ratio
    /// while preserving the visual area of `baseDimensions`.
    public func resolvedDimensions(forImagePixelSize imageSize: CGSize?) -> CGSize {
        let base = baseDimensions
        guard adaptToImageAspectRatio,
              let img = imageSize,
              img.width > 0,
              img.height > 0 else {
            return base
        }

        let rawRatio = img.width / img.height
        let ratio = min(max(rawRatio, 0.45), 2.2)
        let area = base.width * base.height

        var w = sqrt(area * ratio)
        var h = sqrt(area / ratio)

        let maxDim: CGFloat = max(900, max(base.width, base.height))
        let minDim: CGFloat = Self.minCustomDimension

        if w > maxDim {
            w = maxDim
            h = w / ratio
        }
        if h > maxDim {
            h = maxDim
            w = h * ratio
        }
        if w < minDim {
            w = minDim
            h = min(maxDim, w / ratio)
        }
        if h < minDim {
            h = minDim
            w = min(maxDim, h * ratio)
        }

        return CGSize(width: w.rounded(), height: h.rounded())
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
