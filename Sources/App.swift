import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ note: Notification) {
        applyDockPolicy()
        NotificationCenter.default.addObserver(self, selector: #selector(applyDockPolicy),
                                               name: UserDefaults.didChangeNotification, object: nil)
        Monitor.shared.start()
        Monitor.shared.startWidgetSnapshots()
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

/// Which dashboard page to show; set by widget links (resourcemonitor://battery etc.).
final class DashboardRouter: ObservableObject {
    static let shared = DashboardRouter()
    @Published var requested: String?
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
                // Widget clicks open resourcemonitor://<page> (HIG widgets.md: open the app at the right location).
                .onOpenURL { url in DashboardRouter.shared.requested = url.host ?? url.lastPathComponent }
        }
        .defaultSize(width: 1120, height: 740)
        .handlesExternalEvents(matching: ["resourcemonitor"])
        .keyboardShortcut("0", modifiers: .command)

        Settings {
            SettingsView().environmentObject(monitor)
        }

        MenuBarExtra {
            PanelView().environmentObject(monitor)
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)
    }
}

/// Only the menu bar string, published only when it actually changes. Observing the whole
/// Monitor here made the status item re-measure itself every tick (measurable energy cost).
final class MenuBarModel: ObservableObject {
    static let shared = MenuBarModel()
    @Published var text = "◉"
}

struct MenuBarLabel: View {
    @ObservedObject private var model = MenuBarModel.shared
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Text(model.text)
            .monospacedDigit()
            .onAppear { WindowOpener.action = openWindow }
    }
}
