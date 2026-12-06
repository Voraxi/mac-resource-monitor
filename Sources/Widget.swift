import SwiftUI
import AppKit

// MARK: - Window controller

final class WidgetPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class WidgetController: NSObject {
    static let shared = WidgetController()
    private var panel: WidgetPanel?
    private static let autosaveName = "ResourceMonitorDesktopWidget"

    private var desktopLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    }

    func start() {
        NotificationCenter.default.addObserver(self, selector: #selector(defaultsChanged),
                                               name: UserDefaults.didChangeNotification, object: nil)
        apply()
    }

    @objc private func defaultsChanged() {
        DispatchQueue.main.async { [weak self] in self?.apply() }
    }

    private func makePanel() -> WidgetPanel {
        let p = WidgetPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 300),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.isExcludedFromWindowsMenu = true
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let host = NSHostingController(rootView: DesktopWidgetView().environmentObject(Monitor.shared))
        host.sizingOptions = [.preferredContentSize]
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = .clear
        p.contentViewController = host

        if !p.setFrameUsingName(Self.autosaveName) {
            // First run: near the top-right of the main screen
            if let vf = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
                let size = host.view.fittingSize
                p.setFrameOrigin(NSPoint(x: vf.maxX - max(size.width, 340) - 24,
                                         y: vf.maxY - max(size.height, 200) - 24))
            }
        }
        p.setFrameAutosaveName(Self.autosaveName)
        return p
    }

    func apply() {
        let d = UserDefaults.standard
        let show = d.bool(forKey: "showWidget")
        if !show {
            panel?.orderOut(nil)
            return
        }
        let p = panel ?? makePanel()
        panel = p
        let level = d.bool(forKey: "widgetOnTop") ? NSWindow.Level.floating : desktopLevel
        if p.level != level { p.level = level }
        if !p.isVisible { p.orderFrontRegardless() }
    }
}

// MARK: - Drag + context menu overlay

struct WidgetInteractionOverlay: NSViewRepresentable {
    func makeNSView(context: Context) -> WidgetInteractionView { WidgetInteractionView() }
    func updateNSView(_ nsView: WidgetInteractionView, context: Context) {}
}

final class WidgetInteractionView: NSView {
    private var d: UserDefaults { .standard }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard !d.bool(forKey: "widgetLocked") else { return }
        window?.performDrag(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        NSMenu.popUpContextMenu(buildMenu(), with: event, for: self)
    }

    override func menu(for event: NSEvent) -> NSMenu? { buildMenu() }

    private func item(_ title: String, _ action: Selector, checked: Bool = false, rep: Any? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        i.state = checked ? .on : .off
        i.representedObject = rep
        return i
    }

    private func buildMenu() -> NSMenu {
        let m = NSMenu()
        let style = d.string(forKey: "widgetStyle") ?? "detailed"
        m.addItem(item("Lock Position", #selector(toggleLock), checked: d.bool(forKey: "widgetLocked")))
        m.addItem(item("Always on Top", #selector(toggleOnTop), checked: d.bool(forKey: "widgetOnTop")))
        m.addItem(.separator())
        let styleHeader = NSMenuItem(title: "Style", action: nil, keyEquivalent: "")
        styleHeader.isEnabled = false
        m.addItem(styleHeader)
        m.addItem(item("Compact", #selector(setStyle(_:)), checked: style == "compact", rep: "compact"))
        m.addItem(item("Detailed", #selector(setStyle(_:)), checked: style == "detailed", rep: "detailed"))
        m.addItem(.separator())
        m.addItem(item("Show AI Usage", #selector(toggleAI), checked: d.bool(forKey: "widgetShowAI")))
        m.addItem(.separator())
        m.addItem(item("Hide Widget", #selector(hideWidget)))
        return m
    }

    @objc private func toggleLock() { d.set(!d.bool(forKey: "widgetLocked"), forKey: "widgetLocked") }
    @objc private func toggleOnTop() { d.set(!d.bool(forKey: "widgetOnTop"), forKey: "widgetOnTop") }
    @objc private func toggleAI() { d.set(!d.bool(forKey: "widgetShowAI"), forKey: "widgetShowAI") }
    @objc private func hideWidget() { d.set(false, forKey: "showWidget") }
    @objc private func setStyle(_ sender: NSMenuItem) {
        if let s = sender.representedObject as? String { d.set(s, forKey: "widgetStyle") }
    }
}

// MARK: - Widget view

struct DesktopWidgetView: View {
    @EnvironmentObject var m: Monitor
    @AppStorage("widgetStyle") private var style = "detailed"
    @AppStorage("widgetShowAI") private var showAI = true
    @AppStorage("widgetLocked") private var locked = false

    private var detailed: Bool { style != "compact" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            rings
            if detailed {
                divider
                cpuRow
                netRow
                if m.battery.present { batteryRow }
                memDiskRow
                if showAI {
                    divider
                    AIWidgetRow()
                }
            }
        }
        .padding(16)
        .frame(width: detailed ? 340 : nil)
        .fixedSize(horizontal: !detailed, vertical: true)
        .background(
            ZStack {
                VisualEffectBackground(material: .hudWindow, cornerRadius: 22)
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.black.opacity(0.18))
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(WidgetInteractionOverlay())
        .environment(\.colorScheme, .dark)
    }

    // MARK: Pieces

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
    }

    @ViewBuilder private var header: some View {
        if detailed {
            HStack(spacing: 6) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Text("System").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if locked {
                    Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(.tertiary)
                }
                Text("up \(Fmt.duration(m.uptime))")
                    .font(.system(size: 10)).foregroundStyle(.tertiary).monospacedDigit()
            }
        }
    }

    private var rings: some View {
        let size: CGFloat = detailed ? 60 : 54
        let b = m.battery
        return HStack(spacing: detailed ? 0 : 14) {
            Ring(value: m.cpu.total, color: Palette.cpu, title: "CPU", text: Fmt.pct(m.cpu.total), size: size)
            if detailed { Spacer(minLength: 0) }
            Ring(value: m.gpu, color: Palette.gpu, title: "GPU", text: Fmt.pct(m.gpu), size: size)
            if detailed { Spacer(minLength: 0) }
            Ring(value: m.memory.usedFraction, color: Palette.ram, title: "RAM", text: Fmt.pct(m.memory.usedFraction), size: size)
            if b.present {
                if detailed { Spacer(minLength: 0) }
                Ring(value: Double(b.percent) / 100,
                     color: Palette.battery(b.percent, charging: b.isCharging || b.externalConnected),
                     title: b.isCharging ? "⚡ Battery" : "Battery",
                     text: "\(b.percent)%", size: size)
            }
        }
    }

    private func rowLabel(_ icon: String, _ title: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(color)
                .frame(width: 13)
            Text(title).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
        }
    }

    private var cpuRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                rowLabel("cpu", "CPU", Palette.cpu)
                Text(Fmt.pct(m.cpu.total))
                    .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(String(format: "load %.2f", m.cpu.load.first ?? 0))
                    .font(.system(size: 9.5)).foregroundStyle(.tertiary).monospacedDigit()
            }
            .frame(width: 84, alignment: .leading)
            Sparkline(values: m.cpuHistory, color: Palette.cpu, maxValue: 1)
                .frame(height: 34)
        }
    }

    private var netRow: some View {
        let w = m.net.wifi
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                rowLabel(w.connected ? "wifi" : "network", "Network", Palette.net)
                HStack(spacing: 3) {
                    Text("↓").foregroundStyle(Palette.net)
                    Text(Fmt.rate(m.net.down)).monospacedDigit()
                }.font(.system(size: 11, weight: .semibold, design: .rounded))
                HStack(spacing: 3) {
                    Text("↑").foregroundStyle(Palette.up)
                    Text(Fmt.rate(m.net.up)).monospacedDigit()
                }.font(.system(size: 11, weight: .semibold, design: .rounded))
                if w.connected {
                    Text("\(w.rssi) dBm · \(w.band)")
                        .font(.system(size: 9.5)).foregroundStyle(.tertiary).monospacedDigit().lineLimit(1)
                }
            }
            .frame(width: 84, alignment: .leading)
            DualSparkline(a: m.downHistory, aColor: Palette.net, b: m.upHistory, bColor: Palette.up)
                .frame(height: 40)
        }
    }

    private var batteryRow: some View {
        let b = m.battery
        let color = Palette.battery(b.percent, charging: b.isCharging || b.externalConnected)
        let bp = b.batteryPower
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    rowLabel(b.isCharging ? "battery.100.bolt" : "battery.75", "Power", color)
                    Text(String(format: "%.1f W", b.systemLoad))
                        .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(b.stateText).font(.system(size: 9.5)).foregroundStyle(.tertiary).lineLimit(1)
                }
                .frame(width: 84, alignment: .leading)
                Sparkline(values: m.powerHistory, color: color)
                    .frame(height: 34)
            }
            HStack(spacing: 0) {
                flowItem("powerplug.fill", b.externalConnected ? String(format: "%.1fW", b.systemPowerIn) : "—", .secondary)
                Spacer(minLength: 4)
                flowItem(bp >= 0 ? "arrow.up.circle.fill" : "arrow.down.circle.fill",
                         String(format: "%@%.1fW", bp >= 0 ? "+" : "", bp), bp >= 0 ? .green : .orange)
                Spacer(minLength: 4)
                flowItem("thermometer.medium", String(format: "%.1f°", b.temperature), .secondary)
                Spacer(minLength: 4)
                flowItem("heart.fill", Fmt.pct(b.health), b.health >= 0.8 ? .pink : .orange)
                Spacer(minLength: 4)
                flowItem("arrow.triangle.2.circlepath", "\(b.cycleCount)", .secondary)
            }
            if let mins = b.minutesRemaining {
                Text("\(Fmt.duration(minutes: mins)) \(b.isCharging ? "until full" : "remaining")")
                    .font(.system(size: 9.5)).foregroundStyle(.tertiary)
            }
        }
    }

    private func flowItem(_ icon: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 9)).foregroundStyle(color)
            Text(value).font(.system(size: 10.5, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1)
        }
    }

    private var pressureColor: Color {
        switch m.memory.pressureLevel {
        case 4...: return .red
        case 2...3: return .yellow
        default: return .green
        }
    }

    private var memDiskRow: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    rowLabel("memorychip", "Memory", Palette.ram)
                    Spacer(minLength: 0)
                    Circle().fill(pressureColor).frame(width: 6, height: 6)
                }
                Meter(value: m.memory.usedFraction, color: Palette.ram)
                Text("\(Fmt.gib(m.memory.used)) / \(Fmt.gib(m.memory.total))")
                    .font(.system(size: 10, weight: .medium, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 5) {
                rowLabel("internaldrive", "Disk", Palette.disk)
                Meter(value: m.disk.usedFraction, color: Palette.disk)
                Text("\(Fmt.bytes(m.disk.free, decimals: 0)) free")
                    .font(.system(size: 10, weight: .medium, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}
