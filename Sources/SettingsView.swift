import SwiftUI
import AppKit
import ServiceManagement

/// Standard macOS Settings window (opened with ⌘, from the app menu).
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            MenuBarSettings()
                .tabItem { Label("Menu Bar", systemImage: "menubar.rectangle") }
            WidgetSettings()
                .tabItem { Label("Widgets", systemImage: "square.grid.2x2") }
            AISettings()
                .tabItem { Label("AI", systemImage: "sparkle") }
        }
        .frame(width: 460)
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject var m: Monitor
    @AppStorage("refreshInterval") private var refreshInterval = 2.0
    @AppStorage("showDockIcon") private var showDockIcon = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(
                    get: { launchAtLogin },
                    set: { on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = "Couldn’t change this setting: \(error.localizedDescription)"
                        }
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }))
                if let loginError {
                    Text(loginError).font(.callout).foregroundStyle(.secondary)
                }
                Toggle("Show icon in Dock", isOn: $showDockIcon)
            } footer: {
                Text("With the Dock icon off, Resource Monitor lives in the menu bar and on the desktop.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section {
                Picker("Update every", selection: $refreshInterval) {
                    Text("1 second").tag(1.0)
                    Text("2 seconds").tag(2.0)
                    Text("5 seconds").tag(5.0)
                }
                .onChange(of: refreshInterval) { _, _ in m.reschedule() }
            } footer: {
                Text("Faster updates use slightly more energy.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 290)
    }
}

private struct MenuBarSettings: View {
    @EnvironmentObject var m: Monitor
    @AppStorage("mbCPU") private var mbCPU = true
    @AppStorage("mbGPU") private var mbGPU = false
    @AppStorage("mbRAM") private var mbRAM = true
    @AppStorage("mbNet") private var mbNet = false
    @AppStorage("mbBattery") private var mbBattery = true
    @AppStorage("mbPower") private var mbPower = false
    @AppStorage("mbExam") private var mbExam = true

    var body: some View {
        Form {
            Section("Show in the menu bar") {
                Toggle("CPU usage", isOn: $mbCPU)
                Toggle("GPU usage", isOn: $mbGPU)
                Toggle("Memory usage", isOn: $mbRAM)
                Toggle("Network speed", isOn: $mbNet)
                Toggle("Battery charge", isOn: $mbBattery)
                Toggle("System power (watts)", isOn: $mbPower)
                Toggle("Next exam countdown", isOn: $mbExam)
            }
            Section {
                LabeledContent("Exam list") {
                    Button("Edit exams…") { m.editExams() }
                }
            } footer: {
                Text("Exams are stored in exams.json. Times are ISO 8601 with an offset and are shown in UK time. Saved changes are picked up automatically.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Preview") {
                // Reading the toggles here keeps the preview in sync with each change.
                let _ = (mbCPU, mbGPU, mbRAM, mbNet, mbBattery, mbPower, mbExam)
                Text(m.menuBarText)
                    .font(.system(.body, design: .default).monospacedDigit())
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .formStyle(.grouped)
        .frame(height: 480)
    }
}

/// The app's widgets are real macOS widgets now, so there's nothing to configure here —
/// this tab explains where to find them.
private struct WidgetSettings: View {
    var body: some View {
        Form {
            Section {
                LabeledContent("System", value: "CPU, GPU, memory, battery")
                LabeledContent("Memory & AI apps", value: "RAM and what AI apps use")
                LabeledContent("Battery", value: "Charge, power flow, health")
                LabeledContent("AI usage", value: "Model, effort, limits left")
            } header: {
                Text("Available widgets")
            } footer: {
                Text("To add one, right-click your desktop and choose Edit Widgets…, or open Notification Center and click Edit Widgets. Search for Resource Monitor. Right-click a placed widget and choose Edit to pick what it shows, such as Claude only. Widgets refresh about every 5 minutes while this app is running.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 330)
    }
}

private struct AISettings: View {
    @EnvironmentObject var m: Monitor
    @AppStorage("claudeLimitsEnabled") private var claudeLimitsEnabled = false

    var body: some View {
        Form {
            Section {
                Toggle("Show Claude plan limits", isOn: $claudeLimitsEnabled)
                    .onChange(of: claudeLimitsEnabled) { _, on in if on { m.connectClaudeLimits() } else { m.refreshClaudeLimits() } }
                if claudeLimitsEnabled, let status = m.claudeLimits.status {
                    LabeledContent("Status", value: status)
                }
            } header: {
                Text("Claude")
            } footer: {
                Text("Reads Claude Code's sign-in from your Keychain (macOS asks once — choose Always Allow; the app never asks again unless you click Connect) to fetch your 5-hour and 7-day usage from Anthropic. The sign-in is never changed or sent anywhere else.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                LabeledContent("Source", value: "Codex logs on this Mac")
            } header: {
                Text("ChatGPT")
            } footer: {
                Text("ChatGPT limits are checked through Codex (bundled with the ChatGPT app) every 5 minutes, or when you click ↻.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 330)
    }
}
