import Foundation
import AppKit
import SwiftUI
import Combine
import ServiceManagement

@MainActor
public final class AppCoordinator: ObservableObject, WidgetControllerDelegate {
    public static let shared = AppCoordinator()

    @Published public var settings: AppSettings
    @Published public private(set) var albums: [AlbumSummary] = []
    @Published public private(set) var photosAuthState: PhotosAuthState = .notDetermined
    @Published public var selectedSidebarTab: SettingsTab = .general

    // Resource footprint telemetry (updated event-driven, never polled)
    @Published public private(set) var activeVideoDecoderCount: Int = 0
    @Published public private(set) var cachedThumbnailCount: Int = 0
    @Published public private(set) var diskCacheBytes: Int64 = 0

    private let store: SettingsStore
    private var controllers: [UUID: WidgetController] = [:]
    private var menuBar: MenuBarController?
    private var settingsWindow: NSWindow?
    private var photoObserverID: UUID?
    private var photoChangeDebounceTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    public enum SettingsTab: Hashable {
        case widget(UUID)
        case general
    }

    public static func makeDemoCoordinator() -> AppCoordinator {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("liveframe-demo-\(UUID().uuidString).json")
        let coord = AppCoordinator(store: SettingsStore(fileURL: tempURL))
        let w1 = WidgetConfig(
            name: "Milo (Desktop)",
            isVisible: true,
            size: .medium,
            sourceType: .photosAlbum,
            albumIdentifier: "demo-cat",
            albumTitle: "Milo",
            playLivePhotosOnHover: true,
            includeVideos: true,
            playVideosOnHover: true,
            loopVideosOnHover: true,
            playAudioOnHover: false,
            hoverActivationDelayMs: 180,
            enableTwoFingerSwipe: true,
            invertSwipeDirection: false,
            showHoverArrows: true,
            rotationPreset: .thirtyMinutes,
            playbackOrder: .shuffle,
            transitionStyle: .crossfade,
            fillMode: .fill,
            desktopTintMode: .alwaysColor,
            badgeVisibility: .onHover,
            dateOverlayVisibility: .onHover
        )
        let w2 = WidgetConfig(
            name: "Favorites",
            isVisible: true,
            size: .small,
            sourceType: .photosAlbum,
            albumIdentifier: "demo-fav",
            albumTitle: "Favorites",
            playLivePhotosOnHover: true,
            includeVideos: false,
            rotationPreset: .oneHour
        )
        coord.settings = AppSettings(
            language: .en,
            launchAtLogin: true,
            pauseWhenOccluded: true,
            respectLowPowerMode: true,
            disableHoverVideoOnBattery: false,
            widgets: [w1, w2]
        )
        coord.photosAuthState = .authorized
        coord.albums = [
            AlbumSummary(id: "demo-fav", title: "Favorites", category: .smart, estimatedCount: 142),
            AlbumSummary(id: "demo-live", title: "Live Photos", category: .smart, estimatedCount: 386),
            AlbumSummary(id: "demo-cat", title: "Milo", category: .user, estimatedCount: 218),
            AlbumSummary(id: "demo-travel", title: "Japan 2025", category: .user, estimatedCount: 94)
        ]
        coord.selectedSidebarTab = .widget(w1.id)
        coord.activeVideoDecoderCount = 0
        coord.cachedThumbnailCount = 4
        coord.diskCacheBytes = 6_420_000
        return coord
    }

    private init(store: SettingsStore = SettingsStore()) {
        self.store = store
        self.settings = store.load()
        L10n.shared.setLanguage(settings.language)
        self.photosAuthState = PhotoLibraryService.shared.currentAuthState()
    }

    public func start() {
        // Ensure at least one widget exists on first launch
        if settings.widgets.isEmpty {
            let first = WidgetConfig(
                name: L10n.shared.t("widget.default_name", ["index": "1"]),
                size: .medium,
                sourceType: .photosAlbum
            )
            settings.widgets.append(first)
            persistSettings()
        }

        // Sync Launch at Login actual system state
        settings.launchAtLogin = (SMAppService.mainApp.status == .enabled)

        // Build desktop widget controllers
        rebuildAllWidgets()

        // Menu bar controller
        menuBar = MenuBarController(coordinator: self)

        // Observe Photos library changes
        if photosAuthState.canReadPhotos {
            installPhotoObserver()
        }

        // Observe PowerMonitor events
        PowerMonitor.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.broadcastPowerChange()
                }
            }
            .store(in: &cancellables)

        refreshTelemetry()

        // Open Settings automatically on first launch or if Photos access is not yet granted
        if !photosAuthState.canReadPhotos && settings.widgets.allSatisfy({ $0.sourceType == .photosAlbum }) {
            if let firstID = settings.widgets.first?.id {
                selectedSidebarTab = .widget(firstID)
            }
            openSettingsWindow()
        }
    }

    public func shutdown() {
        photoChangeDebounceTask?.cancel()
        if let id = photoObserverID {
            PhotoLibraryService.shared.removeChangeObserver(id)
        }
        for ctrl in controllers.values {
            ctrl.tearDown()
        }
        controllers.removeAll()
        ThumbnailCache.shared.clearDiskCache()
    }

    // MARK: - Photos Authorization & Albums

    public func requestPhotosAccess() {
        Task { @MainActor [weak self] in
            let state = await PhotoLibraryService.shared.requestAuthorization()
            guard let self else { return }
            self.photosAuthState = state
            if state.canReadPhotos {
                self.installPhotoObserver()
                self.refreshAlbums()
                for ctrl in self.controllers.values {
                    ctrl.reloadMedia(preserveCurrent: false)
                }
            }
            self.menuBar?.rebuildMenu()
        }
    }

    public func openPhotosPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
            NSWorkspace.shared.open(url)
        }
    }

    public func refreshAlbums() {
        photosAuthState = PhotoLibraryService.shared.currentAuthState()
        guard photosAuthState.canReadPhotos else {
            albums = []
            return
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            let fetched = PhotoLibraryService.shared.fetchAlbums()
            await MainActor.run { [weak self] in
                self?.albums = fetched
            }
        }
    }

    private func installPhotoObserver() {
        guard photoObserverID == nil else { return }
        photoObserverID = PhotoLibraryService.shared.addChangeObserver { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Coalesce frequent background iCloud Photos / photoanalysisd change ticks
                // so LiveFrame stays completely quiet and battery-friendly.
                self.photoChangeDebounceTask?.cancel()
                self.photoChangeDebounceTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                    guard !Task.isCancelled, let self else { return }
                    if self.settingsWindow?.isVisible == true {
                        self.refreshAlbums()
                    }
                    for ctrl in self.controllers.values where ctrl.config.sourceType == .photosAlbum {
                        ctrl.reloadMedia(preserveCurrent: true)
                    }
                }
            }
        }
    }

    // MARK: - Widget CRUD

    @discardableResult
    public func addWidget(size: WidgetSize = .medium) -> WidgetConfig {
        let nextNum = settings.widgets.count + 1
        let config = WidgetConfig(
            name: L10n.shared.t("widget.default_name", ["index": "\(nextNum)"]),
            size: size
        )
        settings.widgets.append(config)
        let ctrl = WidgetController(config: config, index: settings.widgets.count - 1, appSettings: settings)
        ctrl.delegate = self
        controllers[config.id] = ctrl
        persistSettings()
        selectedSidebarTab = .widget(config.id)
        menuBar?.rebuildMenu()
        refreshTelemetry()
        return config
    }

    public func duplicateWidget(id: UUID) {
        guard var copy = settings.widgets.first(where: { $0.id == id }) else { return }
        copy.id = UUID()
        copy.name = "\(copy.name) (2)"
        if let pos = copy.position {
            copy.position = WidgetPosition(x: pos.x - 24, y: pos.y - 24)
        }
        settings.widgets.append(copy)
        let ctrl = WidgetController(config: copy, index: settings.widgets.count - 1, appSettings: settings)
        ctrl.delegate = self
        controllers[copy.id] = ctrl
        persistSettings()
        selectedSidebarTab = .widget(copy.id)
        menuBar?.rebuildMenu()
        refreshTelemetry()
    }

    public func removeWidget(id: UUID) {
        if let ctrl = controllers.removeValue(forKey: id) {
            ctrl.tearDown()
        }
        settings.widgets.removeAll { $0.id == id }
        persistSettings()
        if case .widget(let sel) = selectedSidebarTab, sel == id {
            if let first = settings.widgets.first?.id {
                selectedSidebarTab = .widget(first)
            } else {
                selectedSidebarTab = .general
            }
        }
        menuBar?.rebuildMenu()
        refreshTelemetry()
    }

    public func updateWidget(_ config: WidgetConfig) {
        guard let idx = settings.widgets.firstIndex(where: { $0.id == config.id }) else { return }
        settings.widgets[idx] = config
        controllers[config.id]?.updateConfig(config)
        persistSettings()
        menuBar?.rebuildMenu()
        refreshTelemetry()
    }

    public func nextPhoto(for id: UUID) {
        controllers[id]?.advancePhoto(viaSwipe: true)
        refreshTelemetry()
    }

    public func previousPhoto(for id: UUID) {
        controllers[id]?.previousPhoto(viaSwipe: true)
        refreshTelemetry()
    }

    public func resetWidgetPosition(for id: UUID) {
        let index = settings.widgets.firstIndex(where: { $0.id == id }) ?? 0
        controllers[id]?.resetPosition(index: index)
    }

    public func setAllWidgetsVisible(_ visible: Bool) {
        for i in settings.widgets.indices {
            settings.widgets[i].isVisible = visible
            controllers[settings.widgets[i].id]?.updateConfig(settings.widgets[i])
        }
        persistSettings()
        menuBar?.rebuildMenu()
    }

    public func itemCount(for id: UUID) -> Int {
        if let ctrl = controllers[id] {
            return ctrl.itemCount
        }
        if let cfg = settings.widgets.first(where: { $0.id == id }),
           let albumID = cfg.albumIdentifier,
           let album = albums.first(where: { $0.id == albumID }) {
            return album.estimatedCount
        }
        return 0
    }

    // MARK: - General Settings

    public func setLanguage(_ lang: AppLanguage) {
        settings.language = lang
        L10n.shared.setLanguage(lang)
        persistSettings()
        for ctrl in controllers.values {
            ctrl.refreshLocalization()
        }
        menuBar?.rebuildMenu()
        settingsWindow?.title = L10n.shared.t("settings.title")
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            settings.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            settings.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
        persistSettings()
        menuBar?.rebuildMenu()
    }

    public func updateEfficiencySettings(
        pauseWhenOccluded: Bool? = nil,
        respectLowPowerMode: Bool? = nil,
        disableHoverVideoOnBattery: Bool? = nil
    ) {
        if let v = pauseWhenOccluded { settings.pauseWhenOccluded = v }
        if let v = respectLowPowerMode { settings.respectLowPowerMode = v }
        if let v = disableHoverVideoOnBattery { settings.disableHoverVideoOnBattery = v }
        persistSettings()
        for ctrl in controllers.values {
            ctrl.updateAppSettings(settings)
        }
    }

    public func clearTempCache() {
        ThumbnailCache.shared.removeAllImages()
        ThumbnailCache.shared.clearDiskCache()
        refreshTelemetry()
    }

    public func refreshTelemetry() {
        activeVideoDecoderCount = controllers.values.filter { $0.hasActiveVideoPlayer }.count
        cachedThumbnailCount = ThumbnailCache.shared.approxImageCount
        diskCacheBytes = ThumbnailCache.shared.diskCacheByteSize()
    }

    // MARK: - Settings Window

    public func openSettingsWindow(selecting tab: SettingsTab? = nil) {
        if let tab {
            selectedSidebarTab = tab
        } else if case .general = selectedSidebarTab, let first = settings.widgets.first?.id {
            selectedSidebarTab = .widget(first)
        }

        refreshTelemetry()
        if photosAuthState.canReadPhotos && albums.isEmpty {
            refreshAlbums()
        }

        if let existing = settingsWindow {
            existing.title = L10n.shared.t("settings.title")
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let rootView = SettingsWindowView(coordinator: self)
        let hosting = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: hosting)
        window.title = L10n.shared.t("settings.title")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 820, height: 600))
        window.minSize = NSSize(width: 680, height: 480)
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.settingsWindow = window
    }

    // MARK: - Internal Helpers

    private func rebuildAllWidgets() {
        for ctrl in controllers.values {
            ctrl.tearDown()
        }
        controllers.removeAll()
        for (idx, cfg) in settings.widgets.enumerated() {
            let ctrl = WidgetController(config: cfg, index: idx, appSettings: settings)
            ctrl.delegate = self
            controllers[cfg.id] = ctrl
        }
    }

    private func broadcastPowerChange() {
        for ctrl in controllers.values {
            ctrl.handlePowerOrDesktopStateChange()
        }
    }

    private func persistSettings() {
        store.save(settings)
    }

    // MARK: - WidgetControllerDelegate

    public func widgetController(_ controller: WidgetController, didUpdateConfig config: WidgetConfig) {
        guard let idx = settings.widgets.firstIndex(where: { $0.id == config.id }) else { return }
        settings.widgets[idx] = config
        persistSettings()
        menuBar?.rebuildMenu()
    }

    public func widgetControllerDidRequestEdit(_ controller: WidgetController) {
        openSettingsWindow(selecting: .widget(controller.config.id))
    }

    public func widgetControllerDidRequestAddWidget(_ controller: WidgetController) {
        let added = addWidget(size: .medium)
        openSettingsWindow(selecting: .widget(added.id))
    }

    public func widgetControllerDidRequestRemove(_ controller: WidgetController) {
        removeWidget(id: controller.config.id)
    }

    public func widgetControllerDidRequestPhotosPermission(_ controller: WidgetController) {
        requestPhotosAccess()
    }

    public func widgetControllerResourceStateDidChange(_ controller: WidgetController) {
        refreshTelemetry()
    }
}
