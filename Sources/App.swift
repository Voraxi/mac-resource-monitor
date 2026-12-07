import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ note: Notification) {
        applyDockPolicy()
        NotificationCenter.default.addObserver(self, selector: #selector(applyDockPolicy),
                                               name: UserDefaults.didChangeNotification, object: nil)
        Monitor.shared.start()
        Monitor.shared.startWidgetSnapshots()
        WidgetController.shared.start()
    }

    /// Clicking the Dock icon (or opening the app again from Finder/Spotlight) brings up the dashboard.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { WindowOpener.openDashboard() }
        return true
    }

    /// Closing the window keeps the menu bar item and desktop widget running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc func applyDockPolicy() {
        let wanted: NSApplication.ActivationPolicy = UserDefaults.standard.bool(forKey: "showDockIcon") ? .regular : .accessory
        if NSApp.activationPolicy() != wanted { NSApp.setActivationPolicy(wanted) }
    }
}

/// Lets AppKit code (Dock reopen, widget menu) open SwiftUI windows.
enum WindowOpener {
    static var action: OpenWindowAction?
    static func openDashboard() {
        action?(id: "dashboard")
        NSApp.activate(ignoringOtherApps: true)
    }
}

@main
struct ResourceMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var monitor = Monitor.shared

    init() { Defaults.register() }

    var body: some Scene {
        Window("Resource Monitor", id: "dashboard") {
            DashboardView()
                .environmentObject(monitor)
                .frame(minWidth: 820, minHeight: 560)
        }
        .defaultSize(width: 1120, height: 740)
        .keyboardShortcut("0", modifiers: .command)

        Settings {
            SettingsView().environmentObject(monitor)
        }

        MenuBarExtra {
            PanelView().environmentObject(monitor)
        } label: {
            MenuBarLabel().environmentObject(monitor)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarLabel: View {
    @EnvironmentObject var m: Monitor
    @Environment(\.openWindow) private var openWindow
    // Re-render when toggles change
    @AppStorage("mbCPU") var a = true
    @AppStorage("mbGPU") var b = false
    @AppStorage("mbRAM") var c = true
    @AppStorage("mbNet") var d = false
    @AppStorage("mbBattery") var e = true
    @AppStorage("mbPower") var f = false
    var body: some View {
        Text(m.menuBarText)
            .monospacedDigit()
            .onAppear { WindowOpener.action = openWindow }
    }
}
