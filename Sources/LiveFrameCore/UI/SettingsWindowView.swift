import SwiftUI
import AppKit

public struct SettingsWindowView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var l10n = L10n.shared

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 225, max: 270)
        } detail: {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 680, minHeight: 480)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $coordinator.selectedSidebarTab) {
                Section(l10n.t("settings.sidebar.widgets")) {
                    ForEach(coordinator.settings.widgets) { widget in
                        HStack(spacing: 8) {
                            Image(systemName: iconForSize(widget.size))
                                .foregroundStyle(widget.isVisible ? Color.accentColor : Color.secondary)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(widget.name)
                                    .lineLimit(1)
                                    .font(.system(size: 13, weight: .medium))
                                Text(l10n.t(widget.size.localizationKey))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !widget.isVisible {
                                Image(systemName: "eye.slash")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                        .tag(AppCoordinator.SettingsTab.widget(widget.id))
                    }
                }

                Section {
                    Label(l10n.t("settings.sidebar.general"), systemImage: "bolt.shield")
                        .tag(AppCoordinator.SettingsTab.general)
                }
            }
            .listStyle(.sidebar)

            Divider()

            HStack {
                Button {
                    let added = coordinator.addWidget(size: .medium)
                    coordinator.selectedSidebarTab = .widget(added.id)
                } label: {
                    Label(l10n.t("settings.sidebar.add"), systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
            .padding(10)
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch coordinator.selectedSidebarTab {
        case .general:
            GeneralEfficiencyView(coordinator: coordinator)
        case .widget(let id):
            if let widget = coordinator.settings.widgets.first(where: { $0.id == id }) {
                WidgetEditorView(coordinator: coordinator, widget: widget)
            } else {
                GeneralEfficiencyView(coordinator: coordinator)
            }
        }
    }

    private func iconForSize(_ size: WidgetSize) -> String {
        switch size {
        case .small: return "square.fill"
        case .medium: return "rectangle.fill"
        case .large: return "square.grid.2x2.fill"
        case .extraLarge: return "rectangle.grid.2x2.fill"
        case .custom: return "arrow.up.left.and.arrow.down.right"
        }
    }
}

// MARK: - Per-Widget Editor

private struct WidgetEditorView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var l10n = L10n.shared
    let widget: WidgetConfig
    @State private var showingHiddenSheet = false

    private func binding<T>(_ keyPath: WritableKeyPath<WidgetConfig, T>) -> Binding<T> {
        Binding(
            get: {
                coordinator.settings.widgets.first(where: { $0.id == widget.id })?[keyPath: keyPath] ?? widget[keyPath: keyPath]
            },
            set: { newValue in
                guard var updated = coordinator.settings.widgets.first(where: { $0.id == widget.id }) else { return }
                updated[keyPath: keyPath] = newValue
                coordinator.updateWidget(updated)
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerBar
                sizeSection
                sourceSection
                playbackSection
                navigationSection
                slideshowSection
                appearanceSection
                actionsSection
            }
            .padding(20)
        }
        .sheet(isPresented: $showingHiddenSheet) {
            HiddenPhotosSheet(coordinator: coordinator, widgetID: widget.id)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            TextField(l10n.t("settings.widget.name"), text: binding(\.name))
                .textFieldStyle(.roundedBorder)
                .font(.title3.weight(.semibold))
                .frame(maxWidth: 280)

            Spacer()

            Toggle(l10n.t("settings.widget.visible"), isOn: binding(\.isVisible))
                .toggleStyle(.switch)
        }
    }

    private var sizeSection: some View {
        SettingsCard(title: l10n.t("settings.widget.section.size"), systemImage: "aspectratio") {
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 102), spacing: 8)], spacing: 8) {
                    ForEach(WidgetSize.allCases) { sz in
                        let isSelected = (widget.size == sz)
                        Button {
                            var updated = widget
                            if sz == .custom && updated.size != .custom {
                                let current = updated.baseDimensions
                                updated.customWidth = Double(current.width)
                                updated.customHeight = Double(current.height)
                            }
                            updated.size = sz
                            coordinator.updateWidget(updated)
                        } label: {
                            VStack(spacing: 6) {
                                sizePreviewShape(sz, selected: isSelected)
                                    .frame(height: 44)
                                Text(l10n.t(sz.localizationKey))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.primary)
                                if sz == .custom {
                                    Text(l10n.t("size.custom_subtitle"))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text(l10n.t("size.dimensions", [
                                        "width": "\(Int(sz.dimensions.width))",
                                        "height": "\(Int(sz.dimensions.height))"
                                    ]))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .padding(.horizontal, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.06))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: isSelected ? 1.5 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                if widget.size == .custom {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 16) {
                            HStack(spacing: 6) {
                                Text(l10n.t("size.width"))
                                    .font(.callout)
                                Slider(
                                    value: binding(\.customWidth),
                                    in: Double(WidgetConfig.minCustomDimension)...Double(WidgetConfig.maxCustomDimension),
                                    step: 10
                                )
                                Text("\(Int(widget.customWidth.rounded())) pt")
                                    .monospacedDigit()
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 48, alignment: .trailing)
                            }
                            HStack(spacing: 6) {
                                Text(l10n.t("size.height"))
                                    .font(.callout)
                                Slider(
                                    value: binding(\.customHeight),
                                    in: Double(WidgetConfig.minCustomDimension)...Double(WidgetConfig.maxCustomDimension),
                                    step: 10
                                )
                                Text("\(Int(widget.customHeight.rounded())) pt")
                                    .monospacedDigit()
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 48, alignment: .trailing)
                            }
                        }
                        Text(l10n.t("size.custom_hint"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Toggle(l10n.t("size.show_resize_grip"), isOn: binding(\.showResizeGrip))
                            .font(.callout)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.secondary.opacity(0.06)))
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle(l10n.t("size.adapt_to_image"), isOn: binding(\.adaptToImageAspectRatio))
                        Text(l10n.t("size.adapt_to_image_hint"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if widget.adaptToImageAspectRatio {
                        HStack {
                            Text(l10n.t("size.anchor_corner"))
                                .font(.callout)
                            Spacer()
                            Picker("", selection: binding(\.adaptiveAnchorCorner)) {
                                ForEach(AdaptiveAnchorCorner.allCases) { corner in
                                    Text(l10n.t(corner.localizationKey)).tag(corner)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 220)
                        }
                        .padding(.leading, 18)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func sizePreviewShape(_ sz: WidgetSize, selected: Bool) -> some View {
        let fill = selected ? Color.accentColor : Color.secondary.opacity(0.45)
        switch sz {
        case .small:
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fill).frame(width: 26, height: 26)
        case .medium:
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fill).frame(width: 54, height: 26)
        case .large:
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(fill).frame(width: 42, height: 42)
        case .extraLarge:
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(fill).frame(width: 78, height: 39)
        case .custom:
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(fill, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                    .frame(width: 44, height: 36)
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(fill)
            }
        }
    }

    private var sourceSection: some View {
        SettingsCard(title: l10n.t("settings.widget.section.source"), systemImage: "photo.on.rectangle") {
            VStack(alignment: .leading, spacing: 12) {
                Picker(l10n.t("settings.source.type"), selection: binding(\.sourceType)) {
                    Text(l10n.t("settings.source.photos")).tag(MediaSourceType.photosAlbum)
                    Text(l10n.t("settings.source.folder")).tag(MediaSourceType.localFolder)
                }
                .pickerStyle(.segmented)

                if widget.sourceType == .photosAlbum {
                    if !coordinator.photosAuthState.canReadPhotos {
                        HStack(spacing: 12) {
                            Image(systemName: "lock.shield")
                                .font(.title2)
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(l10n.t("settings.source.photos_permission_needed"))
                                    .font(.callout)
                                HStack(spacing: 8) {
                                    Button(l10n.t("settings.source.request_permission")) {
                                        coordinator.requestPhotosAccess()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)

                                    Button(l10n.t("settings.source.open_privacy")) {
                                        coordinator.openPhotosPrivacySettings()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.10)))
                    } else {
                        HStack(spacing: 8) {
                            Picker(l10n.t("settings.source.album"), selection: albumSelectionBinding) {
                                Text(l10n.t("settings.source.album_recents")).tag(PhotoLibraryService.recentsPseudoID)

                                let smart = coordinator.albums.filter { $0.category == .smart }
                                if !smart.isEmpty {
                                    Section(l10n.t("settings.source.group.smart")) {
                                        ForEach(smart) { album in
                                            Text("\(album.title) (\(l10n.formatInteger(album.estimatedCount)))")
                                                .tag(album.id)
                                        }
                                    }
                                }

                                let user = coordinator.albums.filter { $0.category == .user }
                                if !user.isEmpty {
                                    Section(l10n.t("settings.source.group.user")) {
                                        ForEach(user) { album in
                                            Text("\(album.title) (\(l10n.formatInteger(album.estimatedCount)))")
                                                .tag(album.id)
                                        }
                                    }
                                }

                                let shared = coordinator.albums.filter { $0.category == .shared }
                                if !shared.isEmpty {
                                    Section(l10n.t("settings.source.group.shared")) {
                                        ForEach(shared) { album in
                                            Text("\(album.title) (\(l10n.formatInteger(album.estimatedCount)))")
                                                .tag(album.id)
                                        }
                                    }
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity)

                            Button {
                                coordinator.refreshAlbums()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .help(l10n.t("settings.source.refresh_albums"))
                        }
                    }
                } else {
                    HStack(spacing: 10) {
                        Text(widget.folderPath ?? l10n.t("settings.source.no_folder"))
                            .font(.callout)
                            .foregroundStyle(widget.folderPath == nil ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Button(l10n.t("settings.source.choose_folder")) {
                            chooseLocalFolder()
                        }
                        .buttonStyle(.bordered)
                    }
                }

                let count = coordinator.itemCount(for: widget.id)
                HStack(spacing: 12) {
                    Text(l10n.plural("count.items", count: count))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if !widget.hiddenItemIDs.isEmpty {
                        let hiddenCount = widget.hiddenItemIDs.count
                        let hiddenText = hiddenCount == 1
                            ? l10n.t("settings.source.hidden_count.one")
                            : l10n.t("settings.source.hidden_count.other", ["count": l10n.formatInteger(hiddenCount)])
                        Text(hiddenText)
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Button(l10n.t("settings.source.manage_hidden")) {
                            showingHiddenSheet = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        Button(l10n.t("settings.source.restore_hidden")) {
                            var updated = widget
                            updated.hiddenItemIDs = []
                            coordinator.updateWidget(updated)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                if widget.pinnedItemID != nil {
                    HStack(spacing: 8) {
                        Image(systemName: "pin.fill")
                            .foregroundStyle(.yellow)
                        Text(l10n.t("settings.source.pinned_banner"))
                            .font(.callout)
                        Spacer()
                        Button(l10n.t("settings.source.unpin")) {
                            var updated = widget
                            updated.pinnedItemID = nil
                            coordinator.updateWidget(updated)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.yellow.opacity(0.10)))
                }
            }
        }
    }

    private var albumSelectionBinding: Binding<String> {
        Binding(
            get: {
                let current = coordinator.settings.widgets.first(where: { $0.id == widget.id })?.albumIdentifier
                return current ?? PhotoLibraryService.recentsPseudoID
            },
            set: { newID in
                guard var updated = coordinator.settings.widgets.first(where: { $0.id == widget.id }) else { return }
                if newID == PhotoLibraryService.recentsPseudoID {
                    updated.albumIdentifier = nil
                    updated.albumTitle = nil
                } else {
                    updated.albumIdentifier = newID
                    updated.albumTitle = coordinator.albums.first(where: { $0.id == newID })?.title
                }
                coordinator.updateWidget(updated)
            }
        )
    }

    private func chooseLocalFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            var updated = widget
            updated.folderPath = url.path
            coordinator.updateWidget(updated)
        }
    }

    private var playbackSection: some View {
        SettingsCard(title: l10n.t("settings.widget.section.playback"), systemImage: "livephoto.play") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(l10n.t("settings.playback.live_on_hover"), isOn: binding(\.playLivePhotosOnHover))
                Toggle(l10n.t("settings.playback.include_videos"), isOn: binding(\.includeVideos))

                if widget.includeVideos {
                    Toggle(l10n.t("settings.playback.play_video_on_hover"), isOn: binding(\.playVideosOnHover))
                        .padding(.leading, 18)
                    Toggle(l10n.t("settings.playback.loop_video"), isOn: binding(\.loopVideosOnHover))
                        .padding(.leading, 18)
                        .disabled(!widget.playVideosOnHover)
                }

                Toggle(l10n.t("settings.playback.play_audio"), isOn: binding(\.playAudioOnHover))

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(l10n.t("settings.playback.hover_delay"))
                        Spacer()
                        Text(l10n.t("settings.playback.hover_delay_value", ["ms": "\(widget.hoverActivationDelayMs)"]))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(widget.hoverActivationDelayMs) },
                            set: { val in
                                var updated = widget
                                updated.hoverActivationDelayMs = Int(val.rounded())
                                coordinator.updateWidget(updated)
                            }
                        ),
                        in: 0...500,
                        step: 20
                    )
                    Text(l10n.t("settings.playback.hover_delay_hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var navigationSection: some View {
        SettingsCard(title: l10n.t("settings.widget.section.navigation"), systemImage: "hand.draw") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(l10n.t("settings.nav.two_finger_swipe"), isOn: binding(\.enableTwoFingerSwipe))
                if widget.enableTwoFingerSwipe {
                    Toggle(l10n.t("settings.nav.invert_swipe"), isOn: binding(\.invertSwipeDirection))
                        .padding(.leading, 18)
                }
                Toggle(l10n.t("settings.nav.show_arrows"), isOn: binding(\.showHoverArrows))
            }
        }
    }

    private var slideshowSection: some View {
        SettingsCard(title: l10n.t("settings.widget.section.slideshow"), systemImage: "clock.arrow.2.circlepath") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(l10n.t("settings.slideshow.interval"))
                    Spacer()
                    Picker("", selection: binding(\.rotationPreset)) {
                        ForEach(RotationIntervalPreset.allCases) { preset in
                            Text(l10n.t(preset.localizationKey)).tag(preset)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }

                if widget.rotationPreset == .custom {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(l10n.t("settings.slideshow.custom_minutes"))
                            Spacer()
                            Stepper(
                                value: binding(\.customIntervalMinutes),
                                in: 1...1440
                            ) {
                                Text(l10n.plural("count.minutes", count: widget.customIntervalMinutes))
                                    .monospacedDigit()
                            }
                            .frame(width: 170, alignment: .trailing)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(min(widget.customIntervalMinutes, 240)) },
                                set: { val in
                                    var updated = widget
                                    updated.customIntervalMinutes = max(1, Int(val.rounded()))
                                    coordinator.updateWidget(updated)
                                }
                            ),
                            in: 1...240,
                            step: 1
                        )
                    }
                } else {
                    let stops = RotationIntervalPreset.sliderStops
                    let currentStopIdx = stops.firstIndex(of: widget.rotationPreset) ?? (stops.count - 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Slider(
                            value: Binding(
                                get: { Double(currentStopIdx) },
                                set: { val in
                                    let idx = min(max(Int(val.rounded()), 0), stops.count - 1)
                                    var updated = widget
                                    updated.rotationPreset = stops[idx]
                                    coordinator.updateWidget(updated)
                                }
                            ),
                            in: 0...Double(stops.count - 1),
                            step: 1
                        )
                        HStack {
                            Text(l10n.t("interval.10s"))
                            Spacer()
                            Text(l10n.t("interval.manual"))
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                }

                HStack {
                    Text(l10n.t("settings.slideshow.order"))
                    Spacer()
                    Picker("", selection: binding(\.playbackOrder)) {
                        ForEach(PlaybackOrder.allCases) { ord in
                            Text(l10n.t(ord.localizationKey)).tag(ord)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }

                HStack {
                    Text(l10n.t("settings.slideshow.transition"))
                    Spacer()
                    Picker("", selection: binding(\.transitionStyle)) {
                        ForEach(TransitionStyle.allCases) { tr in
                            Text(l10n.t(tr.localizationKey)).tag(tr)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }
            }
        }
    }

    private var appearanceSection: some View {
        SettingsCard(title: l10n.t("settings.widget.section.appearance"), systemImage: "macwindow") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(l10n.t("settings.appearance.fill_mode"))
                    Spacer()
                    Picker("", selection: binding(\.fillMode)) {
                        ForEach(ContentFillMode.allCases) { mode in
                            Text(l10n.t(mode.localizationKey)).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }

                HStack {
                    Text(l10n.t("settings.appearance.tint_mode"))
                    Spacer()
                    Picker("", selection: binding(\.desktopTintMode)) {
                        ForEach(DesktopTintMode.allCases) { mode in
                            Text(l10n.t(mode.localizationKey)).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }

                HStack {
                    Text(l10n.t("settings.appearance.badge"))
                    Spacer()
                    Picker("", selection: binding(\.badgeVisibility)) {
                        ForEach(OverlayVisibility.allCases) { vis in
                            Text(l10n.t(vis.localizationKey)).tag(vis)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }

                HStack {
                    Text(l10n.t("settings.appearance.date_overlay"))
                    Spacer()
                    Picker("", selection: binding(\.dateOverlayVisibility)) {
                        ForEach(OverlayVisibility.allCases) { vis in
                            Text(l10n.t(vis.localizationKey)).tag(vis)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }

                Divider()

                HStack {
                    Text(l10n.t("settings.appearance.display_scope"))
                    Spacer()
                    Picker("", selection: binding(\.displayScope)) {
                        ForEach(DisplayScope.allCases) { scope in
                            Text(l10n.t(scope.localizationKey)).tag(scope)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 245)
                }

                if widget.displayScope == .singleDisplay {
                    let connected = DesktopWidgetWindow.connectedDisplays()
                    HStack {
                        Text(l10n.t("settings.appearance.display"))
                        Spacer()
                        Picker("", selection: displaySelectionBinding) {
                            Text(l10n.t("settings.appearance.display_auto")).tag(UInt32(0))
                            ForEach(connected, id: \.id) { entry in
                                Text(entry.name).tag(entry.id)
                            }
                            if let assignedID = widget.displayID,
                               !connected.contains(where: { $0.id == assignedID }) {
                                Text(l10n.t("settings.appearance.display_disconnected", ["id": "\(assignedID)"]))
                                    .tag(assignedID)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 245)
                    }
                    .padding(.leading, 18)

                    if widget.displayID != nil {
                        Toggle(l10n.t("settings.appearance.hide_when_disconnected"), isOn: binding(\.hideWhenDisplayDisconnected))
                            .padding(.leading, 18)
                    }
                }

                HStack {
                    Text(l10n.t("settings.appearance.space_behavior"))
                    Spacer()
                    Picker("", selection: binding(\.spaceBehavior)) {
                        ForEach(SpaceBehavior.allCases) { behavior in
                            Text(l10n.t(behavior.localizationKey)).tag(behavior)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 245)
                }

                Divider()

                Toggle(l10n.t("settings.appearance.lock_position"), isOn: binding(\.isPositionLocked))
                Toggle(l10n.t("settings.appearance.snap_grid"), isOn: binding(\.snapToGrid))
            }
        }
    }

    private var displaySelectionBinding: Binding<UInt32> {
        Binding(
            get: {
                coordinator.settings.widgets.first(where: { $0.id == widget.id })?.displayID ?? 0
            },
            set: { newID in
                guard var updated = coordinator.settings.widgets.first(where: { $0.id == widget.id }) else { return }
                updated.displayID = (newID == 0) ? nil : newID
                coordinator.updateWidget(updated)
            }
        )
    }

    private var actionsSection: some View {
        SettingsCard(title: l10n.t("settings.widget.section.actions"), systemImage: "slider.horizontal.3") {
            HStack(spacing: 8) {
                Button {
                    coordinator.previousPhoto(for: widget.id)
                } label: {
                    Label(l10n.t("settings.actions.previous"), systemImage: "chevron.left")
                }

                Button {
                    coordinator.nextPhoto(for: widget.id)
                } label: {
                    Label(l10n.t("settings.actions.next"), systemImage: "chevron.right")
                }

                Button {
                    coordinator.resetWidgetPosition(for: widget.id)
                } label: {
                    Label(l10n.t("settings.actions.center"), systemImage: "arrow.up.left.and.down.right.magnifyingglass")
                }

                Button {
                    coordinator.duplicateWidget(id: widget.id)
                } label: {
                    Label(l10n.t("settings.actions.duplicate"), systemImage: "plus.square.on.square")
                }

                Spacer()

                Button(role: .destructive) {
                    coordinator.removeWidget(id: widget.id)
                } label: {
                    Label(l10n.t("settings.actions.delete"), systemImage: "trash")
                }
            }
            .buttonStyle(.bordered)
        }
    }
}

// MARK: - General & Efficiency View

private struct GeneralEfficiencyView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var l10n = L10n.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SettingsCard(title: l10n.t("settings.general.section.startup"), systemImage: "gearshape") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(l10n.t("settings.general.launch_at_login"), isOn: Binding(
                            get: { coordinator.settings.launchAtLogin },
                            set: { coordinator.setLaunchAtLogin($0) }
                        ))

                        HStack {
                            Text(l10n.t("settings.general.language"))
                            Spacer()
                            Picker("", selection: Binding(
                                get: { coordinator.settings.language },
                                set: { coordinator.setLanguage($0) }
                            )) {
                                Text(l10n.t("menu.language.system")).tag(AppLanguage.system)
                                Text(l10n.t("menu.language.en")).tag(AppLanguage.en)
                                Text(l10n.t("menu.language.fr")).tag(AppLanguage.fr)
                            }
                            .labelsHidden()
                            .frame(width: 180)
                        }
                    }
                }

                SettingsCard(title: l10n.t("settings.general.section.efficiency"), systemImage: "leaf") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(l10n.t("settings.general.pause_occluded"), isOn: Binding(
                            get: { coordinator.settings.pauseWhenOccluded },
                            set: { coordinator.updateEfficiencySettings(pauseWhenOccluded: $0) }
                        ))

                        Toggle(l10n.t("settings.general.pause_low_power"), isOn: Binding(
                            get: { coordinator.settings.respectLowPowerMode },
                            set: { coordinator.updateEfficiencySettings(respectLowPowerMode: $0) }
                        ))

                        Toggle(l10n.t("settings.general.pause_on_battery_video"), isOn: Binding(
                            get: { coordinator.settings.disableHoverVideoOnBattery },
                            set: { coordinator.updateEfficiencySettings(disableHoverVideoOnBattery: $0) }
                        ))
                    }
                }

                SettingsCard(title: l10n.t("settings.general.section.photos"), systemImage: "photo.badge.checkmark") {
                    HStack {
                        Text(l10n.t("settings.general.photos_status"))
                        Spacer()
                        Text(l10n.t(coordinator.photosAuthState.localizationKey))
                            .fontWeight(.medium)
                            .foregroundStyle(coordinator.photosAuthState.canReadPhotos ? .green : .orange)
                    }
                    HStack(spacing: 8) {
                        if !coordinator.photosAuthState.canReadPhotos {
                            Button(l10n.t("settings.source.request_permission")) {
                                coordinator.requestPhotosAccess()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        Button(l10n.t("settings.source.open_privacy")) {
                            coordinator.openPhotosPrivacySettings()
                        }
                        .buttonStyle(.bordered)
                    }
                }

                SettingsCard(title: l10n.t("settings.general.section.telemetry"), systemImage: "gauge.with.dots.needle.33percent") {
                    VStack(alignment: .leading, spacing: 10) {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                            statTile(
                                title: l10n.t("settings.general.stat.widgets"),
                                value: l10n.formatInteger(coordinator.settings.widgets.filter(\.isVisible).count)
                            )
                            statTile(
                                title: l10n.t("settings.general.stat.players"),
                                value: l10n.formatInteger(coordinator.activeVideoDecoderCount)
                            )
                            statTile(
                                title: l10n.t("settings.general.stat.cache"),
                                value: l10n.formatInteger(coordinator.cachedThumbnailCount)
                            )
                            statTile(
                                title: l10n.t("settings.general.stat.disk_cache"),
                                value: l10n.formatByteCount(coordinator.diskCacheBytes)
                            )
                        }

                        Text(l10n.t("settings.general.efficiency_note"))
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack {
                            Button(l10n.t("settings.general.clear_cache")) {
                                coordinator.clearTempCache()
                            }
                            .buttonStyle(.bordered)
                            Spacer()
                        }
                    }
                }
            }
            .padding(20)
        }
        .onAppear {
            coordinator.refreshTelemetry()
        }
    }

    private func statTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.secondary.opacity(0.08)))
    }
}

// MARK: - Hidden Photos Management Sheet

private struct HiddenPhotosSheet: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var l10n = L10n.shared
    @Environment(\.dismiss) private var dismiss
    let widgetID: UUID

    private var currentWidget: WidgetConfig? {
        coordinator.settings.widgets.first(where: { $0.id == widgetID })
    }

    private var hiddenIDs: [String] {
        currentWidget?.hiddenItemIDs ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t("settings.hidden.title"))
                        .font(.headline)
                    Text(l10n.t("settings.hidden.subtitle"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !hiddenIDs.isEmpty {
                    Button(l10n.t("settings.source.restore_hidden")) {
                        restoreAll()
                    }
                    .buttonStyle(.bordered)
                }
                Button(l10n.t("settings.hidden.done")) {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(16)

            Divider()

            if hiddenIDs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "eye")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text(l10n.t("settings.hidden.empty"))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 12)], spacing: 12) {
                        ForEach(hiddenIDs, id: \.self) { itemID in
                            HiddenPhotoTile(
                                itemID: itemID,
                                sourceType: currentWidget?.sourceType ?? .photosAlbum,
                                tooltip: l10n.t("settings.hidden.unhide_tooltip"),
                                onRestore: { unhide(itemID: itemID) }
                            )
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(minWidth: 520, idealWidth: 580, minHeight: 380, idealHeight: 440)
    }

    private func unhide(itemID: String) {
        guard var updated = currentWidget else { return }
        updated.hiddenItemIDs.removeAll { $0 == itemID }
        coordinator.updateWidget(updated)
    }

    private func restoreAll() {
        guard var updated = currentWidget else { return }
        updated.hiddenItemIDs = []
        coordinator.updateWidget(updated)
        dismiss()
    }
}

private struct HiddenPhotoTile: View {
    let itemID: String
    let sourceType: MediaSourceType
    let tooltip: String
    let onRestore: () -> Void

    @State private var thumbnail: NSImage?
    @State private var isHovering: Bool = false

    var body: some View {
        Button(action: onRestore) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.secondary.opacity(0.14))

                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 112, height: 112)
                        .clipped()
                } else {
                    Image(systemName: "photo")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }

                if isHovering {
                    Color.black.opacity(0.45)
                    Image(systemName: "eye.fill")
                        .font(.title2)
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 112, height: 112)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isHovering ? Color.accentColor : Color.secondary.opacity(0.22), lineWidth: isHovering ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .help(tooltip)
        .onHover { hovering in
            isHovering = hovering
        }
        .task(id: itemID) {
            await loadThumbnail()
        }
    }

    private func loadThumbnail() async {
        let pixelSize = CGSize(width: 224, height: 224)
        let cgImage: CGImage?
        switch sourceType {
        case .photosAlbum:
            cgImage = await PhotoLibraryService.shared.requestThumbnail(
                assetID: itemID,
                targetPixelSize: pixelSize,
                contentMode: .aspectFill
            )
        case .localFolder:
            let url = URL(fileURLWithPath: itemID)
            let isVideo = ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased())
            let item = MediaItem(
                id: itemID,
                kind: isVideo ? .video : .photo,
                sourceType: .localFolder,
                fileURL: url
            )
            cgImage = await FolderMediaService.shared.loadThumbnail(for: item, maxPixelDimension: 224)
        }

        if let cgImage {
            self.thumbnail = NSImage(cgImage: cgImage, size: NSSize(width: 112, height: 112))
        }
    }
}

// MARK: - Reusable Card

private struct SettingsCard<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage)
                .font(.headline)
            VStack(alignment: .leading, spacing: 8) {
                content()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
            )
        }
    }
}
