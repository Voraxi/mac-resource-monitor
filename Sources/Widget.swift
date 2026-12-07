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
                    AILimitsView(compact: true)
                }
            }
        }
        .padding(16)
        .frame(width: detailed ? 340 : nil)
        .fixedSize(horizontal: !detailed, vertical: true)
        .background(
            ZStack {
                VisualEffectBackground(material: .hudWindow, cornerRadius: Metrics.widgetRadius)
                RoundedRectangle(cornerRadius: Metrics.widgetRadius, style: .continuous)
                    .fill(Color.black.opacity(0.22))
                RoundedRectangle(cornerRadius: Metrics.widgetRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: Metrics.widgetRadius, style: .continuous))
        .overlay(WidgetInteractionOverlay())
        .environment(\.colorScheme, .dark)
        .environment(\.isHUD, true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Resource Monitor widget")
    }

    // MARK: Pieces

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.1)).frame(height: 0.5)
    }

    @ViewBuilder private var header: some View {
        if detailed {
            HStack(spacing: 6) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.system(size: 12, weight: .semibold)).secondaryText()
                Text("System").font(.system(size: 12, weight: .semibold)).secondaryText()
                Spacer()
                if locked {
                    Image(systemName: "lock.fill").font(.system(size: 10)).tertiaryText()
                        .help("Position locked").accessibilityLabel("Position locked")
                }
                Text("Up \(Fmt.duration(m.uptime))")
                    .font(.rmCaption).tertiaryText().monospacedDigit()
            }
        }
    }

    private var rings: some View {
        let size: CGFloat = detailed ? 60 : 54
        let b = m.battery
        return HStack(spacing: detailed ? 0 : 16) {
            Ring(value: m.cpu.total, color: Palette.cpu, title: "CPU", text: Fmt.pct(m.cpu.total), size: size)
            if detailed { Spacer(minLength: 0) }
            Ring(value: m.gpu, color: Palette.gpu, title: "GPU", text: Fmt.pct(m.gpu), size: size)
            if detailed { Spacer(minLength: 0) }
            Ring(value: m.memory.usedFraction, color: Palette.ram, title: "Memory", text: Fmt.pct(m.memory.usedFraction), size: size, slice: m.memorySplit.aiFraction)
            if b.present {
                if detailed { Spacer(minLength: 0) }
                Ring(value: Double(b.percent) / 100,
                     color: Palette.battery(b.percent, charging: b.isCharging || b.externalConnected),
                     title: BatteryText.short(b), text: "\(b.percent)%", size: size,
                     symbol: BatteryText.symbol(b))
            }
        }
    }

    /// Fixed-width label column so every row's chart starts on the same x.
    private func labelColumn<C: View>(_ icon: String, _ title: String, _ color: Color, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
                    .frame(width: 14)
                Text(title).font(.system(size: 11, weight: .semibold)).secondaryText()
            }
            content()
        }
        .frame(width: 96, alignment: .leading)
    }

    private var cpuRow: some View {
        HStack(spacing: 10) {
            labelColumn("cpu", "CPU", Palette.cpu) {
                Text(Fmt.pct(m.cpu.total)).font(.rmHero(16)).monospacedDigit()
                Text(String(format: "Load %.2f", m.cpu.load.first ?? 0))
                    .font(.rmCaption).tertiaryText().monospacedDigit()
            }
            Sparkline(values: Monitor.recent(m.cpuHistory), color: Palette.cpu, maxValue: 1, label: "CPU usage history")
                .frame(height: 40)
        }
    }

    private var netRow: some View {
        let w = m.net.wifi
        let down = Monitor.recent(m.downHistory), up = Monitor.recent(m.upHistory)
        return HStack(spacing: 10) {
            labelColumn(w.connected ? "wifi" : "network", "Network", Palette.net) {
                rateLine("arrow.down", Palette.net, Fmt.rate(m.net.down))
                rateLine("arrow.up", Palette.up, Fmt.rate(m.net.up))
                if w.connected {
                    Text("\(w.rssi) dBm · \(w.band)")
                        .font(.rmCaption).tertiaryText().monospacedDigit().lineLimit(1)
                }
            }
            VStack(alignment: .trailing, spacing: 2) {
                DualSparkline(a: down, aColor: Palette.net, b: up, bColor: Palette.up,
                              label: "Network throughput history", aName: "download", bName: "upload")
                    .frame(height: 40)
                Text("peak \(Fmt.rate(DualSparkline.scale(down, up)))")
                    .font(.rmCaption).tertiaryText().monospacedDigit()
            }
        }
    }

    private func rateLine(_ icon: String, _ color: Color, _ value: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(color)
            Text(value).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
    }

    private var batteryRow: some View {
        let b = m.battery
        let color = Palette.battery(b.percent, charging: b.isCharging || b.externalConnected)
        let bp = b.batteryPower
        let draining = bp < -0.05
        let power = Monitor.recent(m.powerHistory)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                labelColumn(BatteryText.icon(b), "Power", color) {
                    Text(String(format: "%.1f W", b.systemLoad)).font(.rmHero(16)).monospacedDigit()
                    Label(BatteryText.short(b), systemImage: BatteryText.symbol(b) ?? "battery.75")
                        .font(.rmCaption).labelStyle(.titleAndIcon)
                        .foregroundStyle(BatteryText.draining(b) && !BatteryText.paused(b) ? Color.orange : Color.white.opacity(0.74))
                        .lineLimit(1)
                }
                VStack(alignment: .trailing, spacing: 2) {
                    Sparkline(values: power, color: color, label: "System power history",
                              format: { String(format: "%.1f watts", $0) })
                        .frame(height: 40)
                    Text(String(format: "peak %.0f W", power.max() ?? 0))
                        .font(.rmCaption).tertiaryText().monospacedDigit()
                }
            }
            HStack(spacing: 0) {
                flowItem("powerplug.fill", "Charger",
                         b.externalConnected ? String(format: "%.1fW", b.systemPowerIn) : "—", Color.white.opacity(0.74))
                Spacer(minLength: 4)
                flowItem(draining ? "arrow.down.circle.fill" : "arrow.up.circle.fill",
                         draining ? "Battery draining" : "Battery charging",
                         String(format: "%@%.1fW", bp >= 0 ? "+" : "", bp), draining ? .orange : .green)
                Spacer(minLength: 4)
                flowItem("thermometer.medium", "Temperature",
                         b.temperature > 0 ? String(format: "%.1f°", b.temperature) : "—", Color.white.opacity(0.74))
                Spacer(minLength: 4)
                flowItem("heart.fill", "Health", Fmt.pct(b.health), b.health >= 0.8 ? .pink : .orange)
                Spacer(minLength: 4)
                flowItem("arrow.triangle.2.circlepath", "Cycles", "\(b.cycleCount)", Color.white.opacity(0.74))
            }
            if let mins = b.minutesRemaining {
                Text("\(Fmt.duration(minutes: mins)) \(b.isCharging ? "until full" : "remaining")")
                    .font(.rmCaption).tertiaryText()
            }
        }
    }

    private func flowItem(_ icon: String, _ name: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 10)).foregroundStyle(color)
            Text(value).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1)
        }
        .help(name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }

    private var pressure: (String, Color) {
        switch m.memory.pressureLevel {
        case 4...: return ("Critical", .red)
        case 2...3: return ("Warning", .orange)
        default: return ("Normal", .green)
        }
    }

    private var memDiskRow: some View {
        let (pText, pColor) = pressure
        return HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "memorychip").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.ram)
                        .frame(width: 14)
                    Text("Memory").font(.system(size: 11, weight: .semibold)).secondaryText()
                    Spacer(minLength: 0)
                    HStack(spacing: 3) {
                        Circle().fill(pColor).frame(width: 6, height: 6)
                        Text(pText).font(.rmCaption).secondaryText()
                    }
                    .help("Memory pressure")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Memory pressure \(pText)")
                }
                let split = m.memorySplit
                SegmentBar(segments: [(split.ai, Palette.ai),
                                      (m.memory.used - split.ai, Palette.ram)], total: m.memory.total, height: 6)
                    .accessibilityLabel("Memory used")
                    .accessibilityValue("\(Fmt.gib(m.memory.used)), AI apps \(Fmt.gib(split.ai))")
                Text("\(Fmt.gib(m.memory.used)) of \(Fmt.gib(m.memory.total))")
                    .font(.system(size: 11, weight: .medium, design: .rounded)).monospacedDigit()
                    .secondaryText()
                HStack(spacing: 4) {
                    Circle().fill(Palette.ai).frame(width: 6, height: 6)
                    Text("AI \(Fmt.gib(split.ai))").font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(Palette.ai)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "internaldrive").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.disk)
                        .frame(width: 14)
                    Text("Storage").font(.system(size: 11, weight: .semibold)).secondaryText()
                }
                Meter(value: m.disk.usedFraction, color: Palette.disk, label: "Disk used")
                Text("\(Fmt.bytes(m.disk.free, decimals: 0)) free")
                    .font(.system(size: 11, weight: .medium, design: .rounded)).monospacedDigit()
                    .secondaryText()
            }
        }
    }
}
