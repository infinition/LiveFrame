import AppKit
import SwiftUI
import Foundation
import LiveFrameCore

@MainActor
final class LiveFrameAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let idx = CommandLine.arguments.firstIndex(of: "--render-screenshots"),
           idx + 1 < CommandLine.arguments.count {
            let outDir = URL(fileURLWithPath: CommandLine.arguments[idx + 1], isDirectory: true)
            renderScreenshots(to: outDir)
            NSApp.terminate(nil)
            return
        }

        // Prevent duplicate instances if launched twice
        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            if running.count > 1 {
                for app in running where app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                    app.activate()
                }
                NSApp.terminate(nil)
                return
            }
        }

        AppCoordinator.shared.start()
        if CommandLine.arguments.contains("--open-ui") {
            AppCoordinator.shared.openSettingsWindow()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppCoordinator.shared.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func renderScreenshots(to outDir: URL) {
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        NSApp.appearance = NSAppearance(named: .darkAqua)

        let coord = AppCoordinator.makeDemoCoordinator()
        L10n.shared.setLanguage(.en)
        guard let firstID = coord.settings.widgets.first?.id else { return }

        let captures: [(String, AppCoordinator.SettingsTab, CGFloat)] = [
            ("settings_widget.png", .widget(firstID), 780),
            ("settings_efficiency.png", .general, 640)
        ]

        for (filename, tab, height) in captures {
            coord.selectedSidebarTab = tab
            let width: CGFloat = 860
            let root = SettingsWindowView(coordinator: coord)
                .frame(width: width, height: height)
                .background(Color(red: 0.12, green: 0.12, blue: 0.14))
                .environment(\.colorScheme, .dark)

            let hosting = NSHostingView(rootView: root)
            hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
            hosting.wantsLayer = true

            let win = NSWindow(
                contentRect: NSRect(x: -2400, y: -2400, width: width, height: height),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "LiveFrame Settings"
            win.appearance = NSAppearance(named: .darkAqua)
            win.backgroundColor = NSColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1.0)
            win.contentView = hosting
            win.orderFront(nil)

            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            hosting.layoutSubtreeIfNeeded()

            let scale: CGFloat = 2.0
            let pw = Int(hosting.bounds.width * scale)
            let ph = Int(hosting.bounds.height * scale)
            if let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pw,
                pixelsHigh: ph,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) {
                rep.size = hosting.bounds.size
                hosting.cacheDisplay(in: hosting.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: outDir.appendingPathComponent(filename))
                }
            }
            win.orderOut(nil)
            win.close()
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = LiveFrameAppDelegate()
app.delegate = delegate
app.run()
