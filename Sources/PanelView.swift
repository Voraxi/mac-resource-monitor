import SwiftUI
import AppKit

/// Popover shown from the menu bar item. Settings live in the app's Settings window (⌘,).
struct PanelView: View {
    @EnvironmentObject var m: Monitor
    @Environment(\.openWindow) private var openWindow

    /// The menu bar panel's view stays alive while it's closed; render nothing then, so it
    /// doesn't re-lay out on every tick in the background (energy).
    @State private var isShown = false

    var body: some View {
        Group {
            if isShown { content } else { Color.clear.frame(width: 390, height: 520) }
        }
        .onAppear { isShown = true }
        .onDisappear { isShown = false }
    }

    private var content: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: Metrics.cardSpacing) {
                    ringRow.appearIn(0)
                    ExamCard().appearIn(1)
                    CPUCard().appearIn(2)
                    MemoryCard().appearIn(3)
                    BatteryCard().appearIn(4)
                    NetworkCard().appearIn(5)
                    DiskCard().appearIn(6)
                    Card(title: "AI usage left", icon: "gauge.with.dots.needle.50percent", tint: Palette.claude,
                         accessory: AnyView(RefreshButton(busy: m.aiRefreshing, action: { m.refreshAIUsageNow() }))) {
                        AILimitsView()
                    }
                    .appearIn(7)
                    AIUsageSection().appearIn(8)
                }
                .padding(12)
            }
            .frame(maxHeight: 620)
        }
        .frame(width: 390)
    }

    // MARK: Header

    /// A slim status strip, not a title bar: the menu bar item already says which app this is
    /// (HIG branding.md: "Ensure branding always defers to content"). It shows glanceable status
    /// the rings below don't: power draw, network rates, Claude limit left, and warnings only when
    /// something is off. Every status is text + symbol, never color alone.
    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { powerItem(long: true); netItem }
                    HStack(spacing: 10) { powerItem(long: false); netItem }
                    powerItem(long: false)
                }
                Spacer(minLength: 4)
                buttons
            }
            HStack(spacing: 10) {
                claudeItem
                if m.memory.pressureLevel >= 2 { pressureItem }
                if m.thermal != .nominal { thermalLabel }
                Spacer(minLength: 4)
                Label(shortUptime, systemImage: "clock")
                    .help("Up \(Fmt.duration(m.uptime)) since last restart")
                    .accessibilityLabel("Uptime \(Fmt.duration(m.uptime))")
            }
            .padding(.trailing, 6)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .labelStyle(.titleAndIcon)
        .lineLimit(1)
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 5)
    }

    private var buttons: some View {
        HStack(spacing: 2) {
            IconButton(symbol: "macwindow", help: "Open Dashboard") {
                openWindow(id: "dashboard")
                NSApp.activate(ignoringOtherApps: true)
            }
            SettingsLink { HoverIcon(symbol: "gearshape") }
                .buttonStyle(.plain)
                .help("Settings…")
                .accessibilityLabel("Settings")
                .simultaneousGesture(TapGesture().onEnded { NSApp.activate(ignoringOtherApps: true) })
            IconButton(symbol: "power", help: "Quit Resource Monitor") { NSApp.terminate(nil) }
        }
    }

    private var shortUptime: String {
        let h = Int(m.uptime) / 3600
        return h >= 24 ? "\(h / 24)d" : "\(h)h"
    }

    @ViewBuilder private func powerItem(long: Bool) -> some View {
        let b = m.battery
        let watts = String(format: "%.0f W", b.systemLoad)
        let detail: String? = {
            guard b.present, long else { return nil }
            if b.isCharging { return "charging" }
            if !b.externalConnected { return b.minutesRemaining.map { "\(Fmt.duration(minutes: $0)) left" } ?? "on battery" }
            return b.batteryPower < -0.05 ? "draining" : nil
        }()
        Label {
            Text(detail.map { "\(watts) · \($0)" } ?? watts).monospacedDigit()
        } icon: {
            Image(systemName: b.isCharging ? "bolt.fill" : "bolt")
        }
        .help("Power the Mac is using right now")
        .accessibilityLabel("Power \(watts)\(detail.map { ", \($0)" } ?? "")")
    }

    private var netItem: some View {
        Label {
            Text("↓\(Fmt.shortRate(m.net.down)) ↑\(Fmt.shortRate(m.net.up))").monospacedDigit()
        } icon: {
            Image(systemName: "network")
        }
        .help("Download and upload speed")
        .accessibilityLabel("Download \(Fmt.rate(m.net.down)), upload \(Fmt.rate(m.net.up))")
    }

    @ViewBuilder private var claudeItem: some View {
        let left = m.claudeLimits.fiveHour.map { max(0, 100 - $0.usedPercent) }
        let model = m.claude.model
        if left != nil || model != nil {
            let parts = [model, left.map { "\(Int($0.rounded()))% left" }].compactMap { $0 }
            Label {
                Text(parts.joined(separator: " · ")).monospacedDigit()
            } icon: {
                Image(systemName: "sparkle").foregroundStyle(Palette.claude)
            }
            .help("Claude: current model and 5-hour limit left")
            .accessibilityLabel("Claude \(parts.joined(separator: ", "))")
        }
    }

    private var pressureItem: some View {
        let critical = m.memory.pressureLevel >= 4
        return Label {
            Text(critical ? "Memory critical" : "Memory pressure")
        } icon: {
            Image(systemName: critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(critical ? .red : .orange)
        }
        .help("macOS memory pressure is elevated")
    }

    /// Thermal state as symbol + word (never color alone); the symbol carries the tint.
    private var thermalLabel: some View {
        let (color, symbol): (Color, String) = {
            switch m.thermal {
            case .nominal: return (.green, "thermometer.low")
            case .fair: return (.yellow, "thermometer.medium")
            case .serious: return (.orange, "thermometer.high")
            default: return (.red, "thermometer.high")
            }
        }()
        return Label {
            Text(m.thermalText)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .help("Thermal state")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Thermal state \(m.thermalText)")
    }

    // MARK: Rings

    private var ringRow: some View {
        let b = m.battery
        return HStack {
            Ring(value: m.cpu.total, color: Palette.cpu, title: "CPU", text: Fmt.pct(m.cpu.total))
            Spacer()
            Ring(value: m.gpu, color: Palette.gpu, title: "GPU", text: Fmt.pct(m.gpu))
            Spacer()
            Ring(value: m.memory.usedFraction, color: Palette.ram, title: "Memory", text: Fmt.pct(m.memory.usedFraction), slice: m.memorySplit.aiFraction)
            Spacer()
            if b.present {
                Ring(value: Double(b.percent) / 100, color: Palette.battery(b.percent, charging: b.isCharging),
                     title: BatteryText.short(b), text: "\(b.percent)%", symbol: BatteryText.symbol(b))
            } else {
                Ring(value: 0, color: .gray, title: "Battery", text: "—")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).fill(Color.primary.opacity(0.05)))
    }
}

// MARK: - Shared battery wording (text + symbol, never color alone)

enum BatteryText {
    /// Plugged in but the battery is supplying power: either charging is paused
    /// (charge limit / not-charging reason / no adapter input) or the charger is too weak.
    static func draining(_ b: BatteryStats) -> Bool { b.externalConnected && b.amperage < -0.05 }
    static func paused(_ b: BatteryStats) -> Bool { draining(b) && (b.notChargingReason != 0 || b.systemPowerIn < 0.5) }

    /// One-line state for headlines.
    static func headline(_ b: BatteryStats) -> String {
        if !b.present { return "No battery" }
        if b.fullyCharged { return "Fully charged" }
        if paused(b) { return "Charging paused" }
        if draining(b) { return "Charger too weak" }
        if b.isCharging { return "Charging" }
        if b.externalConnected { return "Not charging" }
        return "On battery"
    }

    static func short(_ b: BatteryStats) -> String {
        if paused(b) { return "Paused" }
        if b.fullyCharged { return "Full" }
        if b.externalConnected && b.amperage < -0.05 { return "Draining" }
        if b.isCharging { return "Charging" }
        if b.externalConnected { return "Plugged in" }
        return "Battery"
    }
    static func symbol(_ b: BatteryStats) -> String? {
        if paused(b) { return "pause.circle.fill" }
        if draining(b) { return "exclamationmark.triangle.fill" }
        if b.isCharging { return "bolt.fill" }
        if b.externalConnected { return "powerplug.fill" }
        return nil
    }
    static func icon(_ b: BatteryStats) -> String {
        if b.isCharging && b.amperage >= 0 { return "battery.100.bolt" }
        switch b.percent {
        case 88...: return "battery.100"
        case 63...: return "battery.75"
        case 38...: return "battery.50"
        case 13...: return "battery.25"
        default: return "battery.0"
        }
    }
}

// MARK: - Small helpers

/// Caption row (label left, value right) above a chart.
private struct ChartFrame<Content: View>: View {
    var label: String
    var trailing: String
    var height: CGFloat = 46
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(.rmLabel).secondaryText()
                Spacer()
                Text(trailing).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().secondaryText()
            }
            content.frame(height: height)
        }
    }
}

private let threeCols = [GridItem(.flexible(), spacing: 10, alignment: .leading),
                         GridItem(.flexible(), spacing: 10, alignment: .leading),
                         GridItem(.flexible(), spacing: 10, alignment: .leading)]

private func windowText(_ m: Monitor) -> String {
    let secs = Int(Double(Monitor.recentLength) * m.refreshInterval)
    return secs >= 60 && secs % 60 == 0 ? "\(secs / 60) min" : "\(secs) s"
}

// MARK: - CPU / GPU

private struct CPUCard: View {
    @EnvironmentObject var m: Monitor
    var body: some View {
        let c = m.cpu
        Card(title: "Processor", icon: "cpu", tint: Palette.cpu,
             trailing: "\(c.cores.count) cores") {
            ChartFrame(label: "CPU · last \(windowText(m))", trailing: Fmt.pct(c.total)) {
                Sparkline(values: Monitor.recent(m.cpuHistory), color: Palette.cpu, maxValue: 1, label: "CPU usage history")
            }
            LazyVGrid(columns: threeCols, spacing: 10) {
                Stat(label: "User", value: Fmt.pct(c.user))
                Stat(label: "System", value: Fmt.pct(c.system))
                Stat(label: "Load avg", value: c.load.prefix(3).map { String(format: "%.2f", $0) }.joined(separator: " "))
            }
            if !c.cores.isEmpty { coreBars(c) }
            ChartFrame(label: "GPU", trailing: Fmt.pct(m.gpu), height: 32) {
                Sparkline(values: Monitor.recent(m.gpuHistory), color: Palette.gpu, maxValue: 1, label: "GPU usage history")
            }
        }
    }

    @ViewBuilder private func coreBars(_ c: CPUStats) -> some View {
        let e = min(c.eCores, c.cores.count)
        let groups: [(String, ArraySlice<Double>, Color)] = e > 0 && e < c.cores.count
            ? [("Efficiency", c.cores[0..<e], Palette.cpu.opacity(0.7)), ("Performance", c.cores[e...], Palette.cpu)]
            : [("Cores", c.cores[...], Palette.cpu)]
        HStack(alignment: .bottom, spacing: 16) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                let avg = g.1.reduce(0, +) / Double(max(g.1.count, 1))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(Array(g.1.enumerated()), id: \.offset) { _, v in
                            CoreBar(value: v, color: g.2)
                        }
                    }
                    .frame(height: 34)
                    HStack(spacing: 4) {
                        Text(g.0).font(.rmLabel).secondaryText()
                        Text(Fmt.pct(avg)).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(g.0) cores")
                .accessibilityValue("average \(Fmt.pct(avg)) across \(g.1.count) cores")
            }
            Spacer(minLength: 0)
        }
    }
}

private struct CoreBar: View {
    var value: Double
    var color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.16))
                RoundedRectangle(cornerRadius: 2).fill(color)
                    .frame(height: max(2, g.size.height * CGFloat(min(max(value, 0), 1))))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: value)
            }
        }
        .frame(width: 9)
    }
}

// MARK: - Memory

private struct MemoryCard: View {
    @EnvironmentObject var m: Monitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let mem = m.memory
        // One accent (RAM orange) in decreasing strength; the legend carries the names.
        let app = Palette.ram, wired = Palette.ram.opacity(0.68)
        let comp = Palette.ram.opacity(0.42), cached = Color.primary.opacity(0.22)
        let (pText, pColor, pSymbol): (String, Color, String) = {
            switch mem.pressureLevel {
            case 4: return ("Critical", .red, "exclamationmark.octagon.fill")
            case 2: return ("Warning", .orange, "exclamationmark.triangle.fill")
            default: return ("Normal", .green, "checkmark.circle.fill")
            }
        }()
        Card(title: "Memory", icon: "memorychip", tint: Palette.ram,
             trailing: "\(Fmt.gib(mem.used)) of \(Fmt.gib(mem.total))") {
            let split = m.memorySplit
            SegmentBar(segments: [(split.ai, Palette.ai), (split.otherApps, app), (split.wired, wired),
                                  (split.compressed, comp), (split.cached, cached)],
                       total: mem.total, height: 12)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.5),
                           value: [split.ai, split.otherApps, split.wired, split.compressed, split.cached]
                               .map { Int(($0 / max(mem.total, 1) * 100).rounded()) })
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.ai)
                Text("AI apps").font(.system(size: 12, weight: .semibold))
                Text("\(Fmt.gib(split.ai)) · \(Fmt.pct(split.aiFraction)) of RAM")
                    .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Palette.ai)
                    .numericRoll(Fmt.gib(split.ai))
                Spacer()
            }
            .accessibilityElement(children: .combine)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    LegendItem(color: app, label: "Other apps", value: Fmt.gib(split.otherApps)).numericRoll(Fmt.gib(split.otherApps))
                    LegendItem(color: wired, label: "Wired", value: Fmt.gib(mem.wired)).numericRoll(Fmt.gib(mem.wired))
                    LegendItem(color: comp, label: "Compressed", value: Fmt.gib(split.compressed)).numericRoll(Fmt.gib(split.compressed))
                }
                GridRow {
                    LegendItem(color: cached, label: "Cached", value: Fmt.gib(mem.cached)).numericRoll(Fmt.gib(mem.cached))
                    LegendItem(color: Color.primary.opacity(0.08), label: "Free", value: Fmt.gib(mem.free)).numericRoll(Fmt.gib(mem.free))
                }
            }
            ChartFrame(label: "Used · last \(windowText(m))", trailing: Fmt.pct(mem.usedFraction), height: 36) {
                Sparkline(values: Monitor.recent(m.memHistory), color: Palette.ram, maxValue: 1, label: "Memory usage history")
            }
            LazyVGrid(columns: threeCols, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pressure").font(.rmLabel).secondaryText()
                    Label(pText, systemImage: pSymbol)
                        .font(.rmValue).foregroundStyle(pColor).labelStyle(.titleAndIcon)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                Stat(label: "Swap used", value: Fmt.gib(mem.swapUsed))
                Stat(label: "Swap size", value: Fmt.gib(mem.swapTotal))
            }
            Divider().opacity(0.4)
            AIAppsMemoryView()
        }
    }
}

// MARK: - Battery

private struct BatteryCard: View {
    @EnvironmentObject var m: Monitor
    var body: some View {
        let b = m.battery
        let color = Palette.battery(b.percent, charging: b.isCharging)
        Card(title: "Battery", icon: BatteryText.icon(b), tint: color,
             trailing: b.present ? b.deviceName : nil) {
            if !b.present {
                Text("No battery detected").font(.rmLabel).secondaryText()
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(b.percent)%").font(.rmHero(30)).monospacedDigit().foregroundStyle(color)
                        .numericRoll(b.percent)
                    VStack(alignment: .leading, spacing: 2) {
                        Label(BatteryText.headline(b), systemImage: BatteryText.symbol(b) ?? "battery.75")
                            .font(.system(size: 13, weight: .semibold))
                            .labelStyle(.titleAndIcon)
                            .lineLimit(1)
                            .foregroundStyle(BatteryText.draining(b) && !BatteryText.paused(b) ? .orange : .primary)
                        Text(timeText(b)).font(.rmLabel).secondaryText().lineLimit(1)
                            .numericRoll(timeText(b))
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                Meter(value: Double(b.percent) / 100, color: color, height: 7, label: "Charge")
                powerFlow(b)
                let peak = Monitor.recent(m.powerHistory).max() ?? 0
                ChartFrame(label: "Mac power draw · peak \(String(format: "%.0f W", peak))",
                           trailing: String(format: "%.1f W", b.systemLoad), height: 40) {
                    Sparkline(values: Monitor.recent(m.powerHistory), color: color, label: "System power history",
                              format: { String(format: "%.1f watts", $0) })
                }
                healthRow(b)
                LazyVGrid(columns: threeCols, spacing: 10) {
                    Stat(label: "Cycles", value: "\(b.cycleCount)")
                    Stat(label: "Temperature", value: b.temperature > 0 ? String(format: "%.1f °C", b.temperature) : "—",
                         color: b.temperature >= 40 ? .orange : nil)
                    Stat(label: "Voltage", value: String(format: "%.2f V", b.voltage))
                    Stat(label: "Current", value: String(format: "%+.2f A", b.amperage))
                    Stat(label: "Battery power", value: String(format: "%+.1f W", b.batteryPower))
                    Stat(label: "Charge now", value: "\(b.currentCapacity) mAh")
                    Stat(label: "Design", value: "\(b.designCapacity) mAh")
                    Stat(label: "Maximum", value: "\(b.nominalCapacity) mAh")
                    Stat(label: "Full charge", value: "\(b.fullChargeCapacity) mAh")
                }
                if !b.cellVoltages.isEmpty { cells(b) }
                if b.externalConnected && b.adapterWatts > 0 {
                    Divider().opacity(0.4)
                    LazyVGrid(columns: threeCols, spacing: 10) {
                        Stat(label: "Charger", value: "\(b.adapterWatts) W")
                        Stat(label: "Charger voltage", value: String(format: "%.1f V", b.adapterVoltage))
                        Stat(label: "Charger current", value: String(format: "%.2f A", b.adapterCurrent))
                    }
                    if !b.adapterName.isEmpty {
                        Text(b.adapterName).font(.rmCaption).secondaryText().lineLimit(1)
                    }
                }
                HStack {
                    if b.notChargingReason != 0 {
                        Label("Not charging (code \(b.notChargingReason))", systemImage: "exclamationmark.triangle.fill")
                            .font(.rmCaption).foregroundStyle(.orange)
                    }
                    Spacer()
                    if !b.serial.isEmpty {
                        Text("Serial \(b.serial)").font(.rmCaption).tertiaryText().textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func timeText(_ b: BatteryStats) -> String {
        if b.fullyCharged { return "Battery full" }
        guard let mins = b.minutesRemaining else {
            if BatteryText.paused(b) { return "Plugged in · running on battery" }
            if BatteryText.draining(b) { return "Plugged in · Mac needs more than the charger gives" }
            return b.externalConnected ? "Connected to power" : "Calculating…"
        }
        return b.isCharging ? "\(Fmt.duration(minutes: mins)) until full" : "\(Fmt.duration(minutes: mins)) remaining"
    }

    /// Charger → Mac ← Battery (or Mac → Battery while charging).
    @ViewBuilder private func powerFlow(_ b: BatteryStats) -> some View {
        let bp = b.batteryPower
        let draining = bp < -0.05, charging = bp > 0.05
        let supplying = b.externalConnected && b.systemPowerIn > 0.5
        HStack(spacing: 0) {
            flowNode(icon: "powerplug.fill", title: b.externalConnected && !supplying ? "Charger · idle" : "Charger",
                     value: b.externalConnected ? String(format: "%.1f W", b.systemPowerIn) : "Unplugged",
                     active: supplying, color: .green)
            flowArrow(right: true, active: supplying, color: .green)
            flowNode(icon: "laptopcomputer", title: "Mac",
                     value: String(format: "%.1f W", b.systemLoad), active: true, color: .primary)
            flowArrow(right: !draining, active: draining || charging, color: draining ? .orange : .green)
            flowNode(icon: BatteryText.icon(b), title: draining ? "Battery · draining" : (charging ? "Battery · charging" : "Battery · idle"),
                     value: String(format: "%.1f W", abs(bp)), active: draining || charging,
                     color: draining ? .orange : .green)
        }
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Power flow")
        .accessibilityValue(b.externalConnected
            ? String(format: "Charger supplies %.1f watts, Mac uses %.1f watts, battery %@ %.1f watts",
                     b.systemPowerIn, b.systemLoad, draining ? "supplies" : "receives", abs(bp))
            : String(format: "On battery, Mac uses %.1f watts", b.systemLoad))
    }

    private func flowNode(icon: String, title: String, value: String, active: Bool, color: Color) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 16, weight: .medium))
                .foregroundStyle(active ? color : Color.secondary)
                .frame(height: 20)
            Text(value).font(.rmValue).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                .numericRoll(value)
            Text(title).font(.rmCaption).secondaryText().lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
    }

    private func flowArrow(right: Bool, active: Bool, color: Color) -> some View {
        FlowChevrons(pointsRight: right, active: active, color: color, size: 11)
            .frame(width: 22)
            .offset(y: -8)
    }

    @ViewBuilder private func healthRow(_ b: BatteryStats) -> some View {
        let h = b.health
        let color: Color = h >= 0.8 ? .green : (h >= 0.6 ? .orange : .red)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Health").font(.rmLabel).secondaryText()
                Text(h >= 0.8 ? "Good" : (h >= 0.6 ? "Fair" : "Service recommended"))
                    .font(.rmCaption).tertiaryText()
                Spacer()
                Text(Fmt.pct(h)).font(.rmValue).monospacedDigit()
            }
            Meter(value: h, color: color, height: 5)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func cells(_ b: BatteryStats) -> some View {
        let mx = b.cellVoltages.max() ?? 0, mn = b.cellVoltages.min() ?? 0
        let imbalance = (mx - mn) * 1000
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Cells").font(.rmLabel).secondaryText()
                Spacer()
                Text(String(format: "Imbalance %.0f mV", imbalance))
                    .font(.rmLabel).monospacedDigit()
                    .foregroundStyle(imbalance > 50 ? .orange : .secondary)
            }
            HStack(spacing: 8) {
                ForEach(Array(b.cellVoltages.enumerated()), id: \.offset) { i, v in
                    VStack(spacing: 2) {
                        // cell fill: 3.0 V empty … 4.35 V full
                        Meter(value: (v - 3.0) / 1.35, color: .green, height: 5)
                        Text(String(format: "%.3f V", v)).font(.system(size: 11, weight: .medium, design: .rounded)).monospacedDigit()
                        Text("Cell \(i + 1)").font(.rmCaption).tertiaryText()
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

// MARK: - Network

private struct NetworkCard: View {
    @EnvironmentObject var m: Monitor
    var body: some View {
        let n = m.net, w = n.wifi
        let down = Monitor.recent(m.downHistory), up = Monitor.recent(m.upHistory)
        Card(title: "Network", icon: "wifi", tint: Palette.net,
             trailing: w.connected ? (w.phyMode.isEmpty ? "Wi-Fi" : w.phyMode) : "Wi-Fi off") {
            HStack(spacing: 16) {
                rate(icon: "arrow.down", color: Palette.net, name: "Download", value: Fmt.rate(n.down))
                rate(icon: "arrow.up", color: Palette.up, name: "Upload", value: Fmt.rate(n.up))
                Spacer()
            }
            ChartFrame(label: "Last \(windowText(m))", trailing: "peak \(Fmt.rate(DualSparkline.scale(down, up)))") {
                DualSparkline(a: down, aColor: Palette.net, b: up, bColor: Palette.up,
                              label: "Network throughput history", aName: "download", bName: "upload")
            }
            HStack(spacing: 14) {
                LegendItem(color: Palette.net, label: "Received", value: Fmt.bytes(n.totalDown)).numericRoll(Fmt.bytes(n.totalDown))
                LegendItem(color: Palette.up, label: "Sent", value: Fmt.bytes(n.totalUp)).numericRoll(Fmt.bytes(n.totalUp))
            }
            if w.connected {
                Divider().opacity(0.4)
                HStack(spacing: 10) {
                    SignalBars(quality: w.quality)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(w.ssid ?? "Network name hidden")
                            .font(.rmTitle)
                            .foregroundStyle(w.ssid == nil ? .secondary : .primary)
                        Text(w.ssid == nil ? "Allow Location access to show it"
                                           : "\(w.interface)\(w.ip.isEmpty ? "" : " · \(w.ip)")")
                            .font(.rmCaption).secondaryText().textSelection(.enabled)
                    }
                    Spacer()
                }
                LazyVGrid(columns: threeCols, spacing: 10) {
                    Stat(label: "Signal", value: "\(w.rssi) dBm")
                    Stat(label: "Noise", value: "\(w.noise) dBm")
                    Stat(label: "SNR", value: "\(w.snr) dB")
                    Stat(label: "Tx rate", value: String(format: "%.0f Mbps", w.txRate))
                    Stat(label: "Channel", value: w.channel > 0 ? "\(w.channel)" : "—")
                    Stat(label: "Band", value: w.band.isEmpty ? "—" : w.band)
                }
            }
        }
    }

    private func rate(icon: String, color: Color, name: String, value: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundStyle(color)
            Text(value).font(.rmHero(16)).monospacedDigit()
                .numericRoll(value)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }
}

private struct SignalBars: View {
    var quality: Double
    var body: some View {
        let lit = Int((quality * 4).rounded(.up))
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(i < lit ? Palette.net : Color.primary.opacity(0.15))
                    .frame(width: 4, height: CGFloat(6 + i * 4))
            }
        }
        .frame(height: 18, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wi-Fi signal")
        .accessibilityValue("\(lit) of 4 bars")
    }
}

// MARK: - Disk

private struct DiskCard: View {
    @EnvironmentObject var m: Monitor
    var body: some View {
        let d = m.disk
        let r = Monitor.recent(m.diskReadHistory), w = Monitor.recent(m.diskWriteHistory)
        Card(title: "Storage", icon: "internaldrive", tint: Palette.disk,
             trailing: "\(Fmt.bytes(d.free)) free") {
            VStack(alignment: .leading, spacing: 5) {
                Meter(value: d.usedFraction, color: Palette.disk, height: 8, label: "Disk used")
                HStack {
                    Text("\(Fmt.bytes(d.total - d.free)) used of \(Fmt.bytes(d.total))")
                    Spacer()
                    Text(Fmt.pct(d.usedFraction))
                }
                .font(.rmLabel).secondaryText().monospacedDigit()
            }
            ChartFrame(label: "Activity · last \(windowText(m))", trailing: "peak \(Fmt.rate(DualSparkline.scale(r, w)))", height: 36) {
                DualSparkline(a: r, aColor: Palette.disk, b: w, bColor: Palette.diskWrite,
                              label: "Disk activity history", aName: "read", bName: "write")
            }
            HStack(spacing: 14) {
                LegendItem(color: Palette.disk, label: "Read", value: Fmt.rate(d.read)).numericRoll(Fmt.rate(d.read))
                LegendItem(color: Palette.diskWrite, label: "Write", value: Fmt.rate(d.write)).numericRoll(Fmt.rate(d.write))
            }
        }
    }
}
