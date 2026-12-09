import Foundation
import AppKit

@MainActor
public final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private weak var coordinator: AppCoordinator?

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "photo.on.rectangle.angled", accessibilityDescription: "LiveFrame")
            img?.isTemplate = true
            button.image = img
            button.toolTip = L10n.shared.t("app.name")
        }

        rebuildMenu()
    }

    public func rebuildMenu() {
        guard let coordinator else { return }
        let l10n = L10n.shared
        let menu = NSMenu()

        // Active widgets section
        if !coordinator.settings.widgets.isEmpty {
            let header = NSMenuItem(title: l10n.t("menu.widgets"), action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            for widget in coordinator.settings.widgets {
                let sizeName = l10n.t(widget.size.localizationKey)
                let title = "\(widget.name) (\(sizeName))"
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.state = widget.isVisible ? .on : .off

                let sub = NSMenu()
                let nextItem = NSMenuItem(title: l10n.t("context.next_photo"), action: #selector(handleWidgetNext(_:)), keyEquivalent: "")
                nextItem.target = self
                nextItem.representedObject = widget.id
                sub.addItem(nextItem)

                let prevItem = NSMenuItem(title: l10n.t("context.previous_photo"), action: #selector(handleWidgetPrev(_:)), keyEquivalent: "")
                prevItem.target = self
                prevItem.representedObject = widget.id
                sub.addItem(prevItem)

                sub.addItem(.separator())

                let editItem = NSMenuItem(title: l10n.t("context.edit_widget"), action: #selector(handleWidgetEdit(_:)), keyEquivalent: "")
                editItem.target = self
                editItem.representedObject = widget.id
                sub.addItem(editItem)

                let toggleVisItem = NSMenuItem(
                    title: l10n.t("settings.widget.visible"),
                    action: #selector(handleWidgetToggleVisible(_:)),
                    keyEquivalent: ""
                )
                toggleVisItem.target = self
                toggleVisItem.representedObject = widget.id
                toggleVisItem.state = widget.isVisible ? .on : .off
                sub.addItem(toggleVisItem)

                item.submenu = sub
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        // Add Widget submenu
        let addMenu = NSMenuItem(title: l10n.t("menu.add_widget"), action: nil, keyEquivalent: "")
        let addSub = NSMenu()
        for sz in WidgetSize.allCases {
            let label: String
            if sz == .custom {
                label = "\(l10n.t(sz.localizationKey)) (\(l10n.t("size.custom_subtitle")))"
            } else {
                let dims = sz.dimensions
                label = "\(l10n.t(sz.localizationKey)) (\(Int(dims.width))x\(Int(dims.height)))"
            }
            let szItem = NSMenuItem(title: label, action: #selector(handleAddWidget(_:)), keyEquivalent: "")
            szItem.target = self
            szItem.representedObject = sz.rawValue
            addSub.addItem(szItem)
        }
        addMenu.submenu = addSub
        menu.addItem(addMenu)

        let showAll = NSMenuItem(title: l10n.t("menu.show_all"), action: #selector(handleShowAll), keyEquivalent: "")
        showAll.target = self
        menu.addItem(showAll)

        let hideAll = NSMenuItem(title: l10n.t("menu.hide_all"), action: #selector(handleHideAll), keyEquivalent: "")
        hideAll.target = self
        menu.addItem(hideAll)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: l10n.t("menu.open_settings"), action: #selector(handleOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let loginItem = NSMenuItem(title: l10n.t("menu.launch_at_login"), action: #selector(handleToggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = coordinator.settings.launchAtLogin ? .on : .off
        menu.addItem(loginItem)

        // Language submenu
        let langMenu = NSMenuItem(title: l10n.t("menu.language"), action: nil, keyEquivalent: "")
        let langSub = NSMenu()
        for lang in AppLanguage.allCases {
            let key: String
            switch lang {
            case .system: key = "menu.language.system"
            case .en: key = "menu.language.en"
            case .fr: key = "menu.language.fr"
            }
            let langItem = NSMenuItem(title: l10n.t(key), action: #selector(handleSelectLanguage(_:)), keyEquivalent: "")
            langItem.target = self
            langItem.representedObject = lang.rawValue
            langItem.state = (coordinator.settings.language == lang) ? .on : .off
            langSub.addItem(langItem)
        }
        langMenu.submenu = langSub
        menu.addItem(langMenu)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: l10n.t("menu.quit"), action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func handleWidgetNext(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        coordinator?.nextPhoto(for: id)
    }

    @objc private func handleWidgetPrev(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        coordinator?.previousPhoto(for: id)
    }

    @objc private func handleWidgetEdit(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        coordinator?.openSettingsWindow(selecting: .widget(id))
    }

    @objc private func handleWidgetToggleVisible(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              var cfg = coordinator?.settings.widgets.first(where: { $0.id == id }) else { return }
        cfg.isVisible.toggle()
        coordinator?.updateWidget(cfg)
    }

    @objc private func handleAddWidget(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let sz = WidgetSize(rawValue: raw) else { return }
        if let added = coordinator?.addWidget(size: sz) {
            coordinator?.openSettingsWindow(selecting: .widget(added.id))
        }
    }

    @objc private func handleShowAll() {
        coordinator?.setAllWidgetsVisible(true)
    }

    @objc private func handleHideAll() {
        coordinator?.setAllWidgetsVisible(false)
    }

    @objc private func handleOpenSettings() {
        coordinator?.openSettingsWindow()
    }

    @objc private func handleToggleLaunchAtLogin() {
        guard let coordinator else { return }
        coordinator.setLaunchAtLogin(!coordinator.settings.launchAtLogin)
    }

    @objc private func handleSelectLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let lang = AppLanguage(rawValue: raw) else { return }
        coordinator?.setLanguage(lang)
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }
}
