import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.accessory) // menu bar only, no Dock icon
        Monitor.shared.start()
        WidgetController.shared.start()
    }
}

@main
struct ResourceMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var monitor = Monitor.shared

    init() { Defaults.register() }

    var body: some Scene {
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
    // Re-render when toggles change
    @AppStorage("mbCPU") var a = true
    @AppStorage("mbGPU") var b = false
    @AppStorage("mbRAM") var c = true
    @AppStorage("mbNet") var d = false
    @AppStorage("mbBattery") var e = true
    @AppStorage("mbPower") var f = false
    var body: some View {
        Text(m.menuBarText).monospacedDigit()
    }
}
