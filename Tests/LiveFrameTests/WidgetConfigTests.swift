import XCTest
@testable import LiveFrameCore

final class WidgetConfigTests: XCTestCase {
    func testExactMacOSWidgetKitDimensions() {
        XCTAssertEqual(WidgetSize.small.dimensions, CGSize(width: 170, height: 170))
        XCTAssertEqual(WidgetSize.medium.dimensions, CGSize(width: 364, height: 170))
        XCTAssertEqual(WidgetSize.large.dimensions, CGSize(width: 364, height: 376))
        XCTAssertEqual(WidgetSize.extraLarge.dimensions, CGSize(width: 752, height: 376))
        for sz in WidgetSize.allCases {
            XCTAssertEqual(sz.cornerRadius, 22.0)
        }
    }

    func testRotationIntervals() {
        var cfg = WidgetConfig(rotationPreset: .manual)
        XCTAssertNil(cfg.effectiveRotationInterval)

        cfg.rotationPreset = .tenSeconds
        XCTAssertEqual(cfg.effectiveRotationInterval, 10)

        cfg.rotationPreset = .thirtySeconds
        XCTAssertEqual(cfg.effectiveRotationInterval, 30)

        cfg.rotationPreset = .fifteenMinutes
        XCTAssertEqual(cfg.effectiveRotationInterval, 900)

        cfg.rotationPreset = .custom
        cfg.customIntervalMinutes = 7
        XCTAssertEqual(cfg.effectiveRotationInterval, 420)

        // Clamping lower bound
        cfg.customIntervalMinutes = 0
        XCTAssertEqual(cfg.effectiveRotationInterval, 60)

        XCTAssertEqual(RotationIntervalPreset.sliderStops.first, .tenSeconds)
        XCTAssertEqual(RotationIntervalPreset.sliderStops.last, .manual)
    }

    func testAdaptiveAspectRatioAndCustomSizeClamping() {
        var cfg = WidgetConfig(size: .medium, adaptToImageAspectRatio: false)
        XCTAssertEqual(cfg.resolvedDimensions(forImagePixelSize: CGSize(width: 1000, height: 2000)), CGSize(width: 364, height: 170))

        // Adaptive portrait photo preserves visual area while becoming vertical
        cfg.adaptToImageAspectRatio = true
        let portrait = cfg.resolvedDimensions(forImagePixelSize: CGSize(width: 3000, height: 4000))
        XCTAssertLessThan(portrait.width, portrait.height)
        XCTAssertEqual(portrait.width / portrait.height, 0.75, accuracy: 0.03)

        // Adaptive landscape photo becomes horizontal
        let landscape = cfg.resolvedDimensions(forImagePixelSize: CGSize(width: 4000, height: 3000))
        XCTAssertGreaterThan(landscape.width, landscape.height)
        XCTAssertEqual(landscape.width / landscape.height, 4.0 / 3.0, accuracy: 0.03)

        // Custom size clamping
        let customTiny = WidgetConfig(size: .custom, customWidth: 40, customHeight: 5000)
        XCTAssertEqual(customTiny.baseDimensions, CGSize(width: 120, height: 1200))
    }

    @MainActor
    func testLightboxCardSizeFillsScreenHeightWhilePreservingAspectRatio() {
        let screen = CGSize(width: 1512, height: 944)
        // Portrait 3:4 photo fills available screen height (944 - 24 = 920)
        let portrait = LightboxPreviewController.computeCardSize(aspectRatio: 0.75, containerSize: screen)
        XCTAssertEqual(portrait.height, 920)
        XCTAssertEqual(portrait.width, 690)

        // Ultra-wide 21:9 photo clamps cleanly to screen width (1512 - 36 = 1476)
        let ultraWide = LightboxPreviewController.computeCardSize(aspectRatio: 21.0 / 9.0, containerSize: screen)
        XCTAssertEqual(ultraWide.width, 1476)
        XCTAssertLessThan(ultraWide.height, 920)
    }

    @MainActor
    func testAdaptiveBottomCornerAnchoringPreservesBottomAndChosenCorner() {
        let initial = NSRect(x: 1000, y: 80, width: 360, height: 240)

        // Bottom-Right anchor keeps minY (80) and maxX (1360) invariant across portrait/landscape
        let portraitBR = DesktopWidgetWindow.anchoredFrame(
            from: initial,
            newSize: CGSize(width: 220, height: 320),
            anchor: .bottomRight,
            screen: nil
        )
        XCTAssertEqual(portraitBR.minY, 80)
        XCTAssertEqual(portraitBR.maxX, 1360)
        XCTAssertEqual(portraitBR.minX, 1140)

        let backToLandscapeBR = DesktopWidgetWindow.anchoredFrame(
            from: portraitBR,
            newSize: CGSize(width: 360, height: 240),
            anchor: .bottomRight,
            screen: nil
        )
        XCTAssertEqual(backToLandscapeBR, initial)

        // Bottom-Left anchor keeps minY (80) and minX (1000) invariant
        let portraitBL = DesktopWidgetWindow.anchoredFrame(
            from: initial,
            newSize: CGSize(width: 220, height: 320),
            anchor: .bottomLeft,
            screen: nil
        )
        XCTAssertEqual(portraitBL.minY, 80)
        XCTAssertEqual(portraitBL.minX, 1000)
        XCTAssertEqual(portraitBL.maxX, 1220)
    }

    func testPinHideMultiMonitorAndResizeGripPersistence() throws {
        let original = WidgetConfig(
            name: "External Display",
            size: .custom,
            customWidth: 400,
            customHeight: 300,
            adaptToImageAspectRatio: true,
            adaptiveAnchorCorner: .bottomLeft,
            showResizeGrip: false,
            displayScope: .allDisplays,
            displayID: 42,
            relativePosition: WidgetPosition(x: 120, y: 80),
            hideWhenDisplayDisconnected: true,
            spaceBehavior: .assignedSpaceOnly,
            pinnedItemID: "ASSET-PINNED-1",
            hiddenItemIDs: ["ASSET-HIDE-1", "ASSET-HIDE-2"]
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(WidgetConfig.self, from: data)
        XCTAssertEqual(decoded.showResizeGrip, false)
        XCTAssertEqual(decoded.displayScope, .allDisplays)
        XCTAssertEqual(decoded.displayID, 42)
        XCTAssertEqual(decoded.relativePosition, WidgetPosition(x: 120, y: 80))
        XCTAssertEqual(decoded.hideWhenDisplayDisconnected, true)
        XCTAssertEqual(decoded.spaceBehavior, .assignedSpaceOnly)
        XCTAssertEqual(decoded.pinnedItemID, "ASSET-PINNED-1")
        XCTAssertEqual(decoded.hiddenItemIDs, ["ASSET-HIDE-1", "ASSET-HIDE-2"])
    }

    func testSettingsCodableRoundTrip() throws {
        let w = WidgetConfig(
            name: "Milo",
            size: .large,
            position: WidgetPosition(x: 120, y: 240),
            sourceType: .photosAlbum,
            albumIdentifier: "ALBUM-123",
            albumTitle: "Milo",
            playLivePhotosOnHover: true,
            includeVideos: true,
            hoverActivationDelayMs: 200,
            rotationPreset: .thirtyMinutes
        )
        let original = AppSettings(
            language: .fr,
            launchAtLogin: true,
            pauseWhenOccluded: true,
            respectLowPowerMode: true,
            disableHoverVideoOnBattery: true,
            widgets: [w]
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(original, decoded)
    }

    @MainActor
    func testLocalizationParityBetweenEnglishAndFrench() {
        let l10n = L10n()
        let enKeys = l10n.allKeys(for: "en")
        let frKeys = l10n.allKeys(for: "fr")
        XCTAssertFalse(enKeys.isEmpty)
        XCTAssertEqual(enKeys, frKeys, "en.json and fr.json must define identical translation keys")

        // Verify no em dash exists in any localized string
        for lang in [AppLanguage.en, AppLanguage.fr] {
            l10n.setLanguage(lang)
            for key in enKeys {
                let value = l10n.t(key)
                XCTAssertFalse(value.contains("\u{2014}"), "Em dash found in \(lang.rawValue) key \(key)")
            }
        }
    }
}
