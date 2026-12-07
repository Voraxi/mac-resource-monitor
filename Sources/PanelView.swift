import SwiftUI
import AppKit

/// Popover shown from the menu bar item. Settings live in the app's Settings window (⌘,).
struct PanelView: View {
    @EnvironmentObject var m: Monitor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: Metrics.cardSpacing) {
                    ringRow
                    CPUCard()
                    MemoryCard()
                    BatteryCard()
                    NetworkCard()
                    DiskCard()
                    Card(title: "AI usage left", icon: "gauge.with.dots.needle.50percent", tint: Palette.claude) {
                        AILimitsView()
                    }
                    AIUsageSection()
                }
                .padding(12)
            }
            .frame(maxHeight: 620)
        }
        .frame(width: 390)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "gauge.with.dots.needle.67percent")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.cpu)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Resource Monitor").font(.rmTitle)
                Text("Up \(Fmt.duration(m.uptime))")
                    .font(.rmCaption).secondaryText().monospacedDigit()
            }
            Spacer()
            thermalChip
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
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 9)
    }

    private var thermalChip: some View {
        let color: Color = {
            switch m.thermal {
            case .nominal: return .green
            case .fair: return .yellow
            case .serious: return .orange
            default: return .red
            }
        }()
        return HStack(spacing: 4) {
            Image(systemName: "thermometer.medium").font(.system(size: 10, weight: .semibold))
            Text(m.thermalText).font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.15)))
        .help("Thermal state")
        .accessibilityElement(children: .combine)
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
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.ai)
                Text("AI apps").font(.system(size: 12, weight: .semibold))
                Text("\(Fmt.gib(split.ai)) · \(Fmt.pct(split.aiFraction)) of RAM")
                    .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Palette.ai)
                Spacer()
            }
            .accessibilityElement(children: .combine)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    LegendItem(color: app, label: "Other apps", value: Fmt.gib(split.otherApps))
                    LegendItem(color: wired, label: "Wired", value: Fmt.gib(mem.wired))
                    LegendItem(color: comp, label: "Compressed", value: Fmt.gib(split.compressed))
                }
                GridRow {
                    LegendItem(color: cached, label: "Cached", value: Fmt.gib(mem.cached))
                    LegendItem(color: Color.primary.opacity(0.08), label: "Free", value: Fmt.gib(mem.free))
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
                    VStack(alignment: .leading, spacing: 2) {
                        Label(BatteryText.headline(b), systemImage: BatteryText.symbol(b) ?? "battery.75")
                            .font(.system(size: 13, weight: .semibold))
                            .labelStyle(.titleAndIcon)
                            .lineLimit(1)
                            .foregroundStyle(BatteryText.draining(b) && !BatteryText.paused(b) ? .orange : .primary)
                        Text(timeText(b)).font(.rmLabel).secondaryText().lineLimit(1)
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
            flowArrow(symbol: "arrow.right", active: supplying)
            flowNode(icon: "laptopcomputer", title: "Mac",
                     value: String(format: "%.1f W", b.systemLoad), active: true, color: .primary)
            flowArrow(symbol: draining ? "arrow.left" : "arrow.right", active: draining || charging)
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
            Text(title).font(.rmCaption).secondaryText().lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
    }

    private func flowArrow(symbol: String, active: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(active ? Color.primary.opacity(0.7) : Color.primary.opacity(0.18))
            .frame(width: 20)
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
                LegendItem(color: Palette.net, label: "Received", value: Fmt.bytes(n.totalDown))
                LegendItem(color: Palette.up, label: "Sent", value: Fmt.bytes(n.totalUp))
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
                LegendItem(color: Palette.disk, label: "Read", value: Fmt.rate(d.read))
                LegendItem(color: Palette.diskWrite, label: "Write", value: Fmt.rate(d.write))
            }
        }
    }
}
