import Foundation
import AppKit
import Combine
import IOKit.ps

@MainActor
public final class PowerMonitor: ObservableObject {
    public static let shared = PowerMonitor()

    @Published public private(set) var isSystemAsleep: Bool = false
    @Published public private(set) var isScreenLocked: Bool = false
    @Published public private(set) var isLowPowerMode: Bool = false
    @Published public private(set) var isOnBatteryPower: Bool = false
    @Published public private(set) var isDesktopActive: Bool = true

    public var isSuspended: Bool {
        isSystemAsleep || isScreenLocked
    }

    private var workspaceObservers: [NSObjectProtocol] = []
    private var defaultObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    private init() {
        isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        isOnBatteryPower = Self.queryIsOnBatteryPower()
        isDesktopActive = Self.queryIsDesktopActive()
        installObservers()
    }

    private func installObservers() {
        let ws = NSWorkspace.shared.notificationCenter

        workspaceObservers.append(ws.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.isSystemAsleep = true }
        })

        workspaceObservers.append(ws.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isSystemAsleep = false
                self?.refreshPowerState()
            }
        })

        workspaceObservers.append(ws.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.isSystemAsleep = true }
        })

        workspaceObservers.append(ws.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isSystemAsleep = false
                self?.refreshPowerState()
            }
        })

        workspaceObservers.append(ws.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isDesktopActive = Self.queryIsDesktopActive()
                self?.isOnBatteryPower = Self.queryIsOnBatteryPower()
            }
        })

        defaultObservers.append(NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshPowerState() }
        })

        let dnc = DistributedNotificationCenter.default()
        distributedObservers.append(dnc.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.isScreenLocked = true }
        })

        distributedObservers.append(dnc.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isScreenLocked = false
                self?.refreshPowerState()
            }
        })
    }

    public func refreshPowerState() {
        isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        isOnBatteryPower = Self.queryIsOnBatteryPower()
    }

    private static func queryIsDesktopActive() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return true }
        return front.bundleIdentifier == "com.apple.finder"
    }

    private static func queryIsOnBatteryPower() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeRetainedValue() as String? else {
            return false
        }
        return type == kIOPSBatteryPowerValue
    }
}
