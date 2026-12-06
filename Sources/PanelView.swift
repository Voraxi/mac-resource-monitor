import SwiftUI
import AppKit
import ServiceManagement

/// Popover shown from the menu bar item.
struct PanelView: View {
    @EnvironmentObject var m: Monitor
    @State private var showSettings = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    if showSettings { SettingsSection() }
                    ringRow
                    CPUCard()
                    MemoryCard()
                    BatteryCard()
                    NetworkCard()
                    DiskCard()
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
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.cpu)
            VStack(alignment: .leading, spacing: 1) {
                Text("Resource Monitor").font(.system(size: 13, weight: .semibold))
                Text("Up \(Fmt.duration(m.uptime))")
                    .font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            thermalChip
            Button { withAnimation(.easeInOut(duration: 0.2)) { showSettings.toggle() } } label: {
                Image(systemName: showSettings ? "gearshape.fill" : "gearshape")
            }
            .buttonStyle(.borderless).help("Settings")
            Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                .buttonStyle(.borderless).help("Quit")
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14).padding(.vertical, 10)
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
            Image(systemName: "thermometer.medium").font(.system(size: 9, weight: .semibold))
            Text(m.thermalText).font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.15)))
    }

    // MARK: Rings

    private var ringRow: some View {
        let b = m.battery
        return HStack {
            Ring(value: m.cpu.total, color: Palette.cpu, title: "CPU", text: Fmt.pct(m.cpu.total))
            Spacer()
            Ring(value: m.gpu, color: Palette.gpu, title: "GPU", text: Fmt.pct(m.gpu))
            Spacer()
            Ring(value: m.memory.usedFraction, color: Palette.ram, title: "RAM", text: Fmt.pct(m.memory.usedFraction))
            Spacer()
            if b.present {
                Ring(value: Double(b.percent) / 100, color: Palette.battery(b.percent, charging: b.isCharging),
                     title: b.isCharging ? "Charging" : "Battery", text: "\(b.percent)%")
            } else {
                Ring(value: 0, color: .gray, title: "Battery", text: "—")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
    }
}

// MARK: - Small helpers

private struct ChartFrame<Content: View>: View {
    var label: String
    var trailing: String
    var height: CGFloat = 46
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                Text(trailing).font(.system(size: 9.5, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary)
            }
            content
                .frame(height: height)
                .background(
                    VStack(spacing: 0) {
                        ForEach(0..<3) { _ in
                            Divider().opacity(0.25)
                            Spacer(minLength: 0)
                        }
                        Divider().opacity(0.25)
                    }
                )
        }
    }
}

private let twoCols = [GridItem(.flexible(), spacing: 8, alignment: .leading),
                       GridItem(.flexible(), spacing: 8, alignment: .leading)]
private let threeCols = [GridItem(.flexible(), spacing: 8, alignment: .leading),
                         GridItem(.flexible(), spacing: 8, alignment: .leading),
                         GridItem(.flexible(), spacing: 8, alignment: .leading)]

// MARK: - CPU / GPU

private struct CPUCard: View {
    @EnvironmentObject var m: Monitor
    var body: some View {
        let c = m.cpu
        Card(title: "Processor", icon: "cpu", tint: Palette.cpu,
             trailing: "\(c.cores.count) cores") {
            ChartFrame(label: "CPU · last \(Int(Double(Monitor.historyLength) * m.refreshInterval))s",
                       trailing: Fmt.pct(c.total)) {
                Sparkline(values: m.cpuHistory, color: Palette.cpu, maxValue: 1)
            }
            LazyVGrid(columns: threeCols, spacing: 8) {
                Stat(label: "User", value: Fmt.pct(c.user), color: Palette.cpu)
                Stat(label: "System", value: Fmt.pct(c.system), color: Palette.cpu.opacity(0.75))
                Stat(label: "Load avg", value: c.load.prefix(3).map { String(format: "%.2f", $0) }.joined(separator: " "))
            }
            if !c.cores.isEmpty { coreBars(c) }
            ChartFrame(label: "GPU", trailing: Fmt.pct(m.gpu), height: 32) {
                Sparkline(values: m.gpuHistory, color: Palette.gpu, maxValue: 1)
            }
        }
    }

    @ViewBuilder private func coreBars(_ c: CPUStats) -> some View {
        let e = min(c.eCores, c.cores.count)
        let groups: [(String, ArraySlice<Double>, Color)] = e > 0 && e < c.cores.count
            ? [("E-cores", c.cores[0..<e], Palette.cpu.opacity(0.7)), ("P-cores", c.cores[e...], Palette.cpu)]
            : [("Cores", c.cores[...], Palette.cpu)]
        HStack(alignment: .bottom, spacing: 12) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .bottom, spacing: 2.5) {
                        ForEach(Array(g.1.enumerated()), id: \.offset) { _, v in
                            CoreBar(value: v, color: g.2)
                        }
                    }
                    .frame(height: 34)
                    Text("\(g.0) · \(Fmt.pct(g.1.reduce(0, +) / Double(max(g.1.count, 1))))")
                        .font(.system(size: 9)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }
}

private struct CoreBar: View {
    var value: Double
    var color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.14))
                RoundedRectangle(cornerRadius: 2).fill(color)
                    .frame(height: max(2, g.size.height * CGFloat(min(max(value, 0), 1))))
                    .animation(.easeOut(duration: 0.4), value: value)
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
        let wired = Palette.ram.opacity(0.65)
        let comp = Color.pink.opacity(0.75)
        let cached = Color.gray.opacity(0.45)
        let (pText, pColor): (String, Color) = {
            switch mem.pressureLevel {
            case 4: return ("Critical", .red)
            case 2: return ("Warning", .yellow)
            default: return ("Normal", .green)
            }
        }()
        Card(title: "Memory", icon: "memorychip", tint: Palette.ram,
             trailing: "\(Fmt.gib(mem.used)) / \(Fmt.gib(mem.total))") {
            SegmentBar(segments: [(mem.app, Palette.ram), (mem.wired, wired),
                                  (mem.compressed, comp), (mem.cached, cached)],
                       total: mem.total, height: 12)
            HStack(spacing: 10) {
                LegendItem(color: Palette.ram, label: "App", value: Fmt.gib(mem.app))
                LegendItem(color: wired, label: "Wired", value: Fmt.gib(mem.wired))
                LegendItem(color: comp, label: "Comp", value: Fmt.gib(mem.compressed))
            }
            HStack(spacing: 10) {
                LegendItem(color: cached, label: "Cached", value: Fmt.gib(mem.cached))
                LegendItem(color: Color.primary.opacity(0.15), label: "Free", value: Fmt.gib(mem.free))
            }
            ChartFrame(label: "Used", trailing: Fmt.pct(mem.usedFraction), height: 36) {
                Sparkline(values: m.memHistory, color: Palette.ram, maxValue: 1)
            }
            LazyVGrid(columns: threeCols, spacing: 8) {
                Stat(label: "Pressure", value: pText, color: pColor)
                Stat(label: "Swap used", value: Fmt.gib(mem.swapUsed))
                Stat(label: "Swap size", value: Fmt.gib(mem.swapTotal))
            }
        }
    }
}

// MARK: - Battery

private struct BatteryCard: View {
    @EnvironmentObject var m: Monitor
    var body: some View {
        let b = m.battery
        let color = Palette.battery(b.percent, charging: b.isCharging)
        Card(title: "Battery", icon: batteryIcon(b), tint: color,
             trailing: b.present ? b.deviceName : nil) {
            if !b.present {
                Text("No battery detected").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(b.percent)%").font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(b.stateText).font(.system(size: 12, weight: .semibold))
                        Text(timeText(b)).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                Meter(value: Double(b.percent) / 100, color: color, height: 7)
                powerFlow(b)
                ChartFrame(label: "System power", trailing: String(format: "%.1f W", b.systemLoad), height: 40) {
                    Sparkline(values: m.powerHistory, color: .yellow)
                }
                healthRow(b)
                LazyVGrid(columns: threeCols, spacing: 9) {
                    Stat(label: "Cycles", value: "\(b.cycleCount)")
                    Stat(label: "Temperature", value: String(format: "%.1f °C", b.temperature),
                         color: b.temperature >= 40 ? .orange : nil)
                    Stat(label: "Voltage", value: String(format: "%.2f V", b.voltage))
                    Stat(label: "Amperage", value: String(format: "%+.2f A", b.amperage))
                    Stat(label: "Battery power", value: String(format: "%+.1f W", b.batteryPower))
                    Stat(label: "Current charge", value: "\(b.currentCapacity) mAh")
                    Stat(label: "Design cap.", value: "\(b.designCapacity) mAh")
                    Stat(label: "Max cap.", value: "\(b.nominalCapacity) mAh")
                    Stat(label: "Full charge", value: "\(b.fullChargeCapacity) mAh")
                }
                if !b.cellVoltages.isEmpty { cells(b) }
                if b.externalConnected && b.adapterWatts > 0 {
                    Divider().opacity(0.4)
                    LazyVGrid(columns: threeCols, spacing: 9) {
                        Stat(label: "Adapter", value: "\(b.adapterWatts) W")
                        Stat(label: "Adapter V", value: String(format: "%.1f V", b.adapterVoltage))
                        Stat(label: "Adapter A", value: String(format: "%.2f A", b.adapterCurrent))
                    }
                    if !b.adapterName.isEmpty {
                        Text(b.adapterName).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                HStack {
                    if b.notChargingReason != 0 {
                        Text("Not-charging reason: \(b.notChargingReason)")
                            .font(.system(size: 9.5)).foregroundStyle(.orange)
                    }
                    Spacer()
                    if !b.serial.isEmpty {
                        Text("S/N \(b.serial)").font(.system(size: 9.5)).foregroundStyle(.tertiary).textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func batteryIcon(_ b: BatteryStats) -> String {
        if b.isCharging { return "battery.100.bolt" }
        switch b.percent {
        case 88...: return "battery.100"
        case 63...: return "battery.75"
        case 38...: return "battery.50"
        case 13...: return "battery.25"
        default: return "battery.0"
        }
    }

    private func timeText(_ b: BatteryStats) -> String {
        if b.fullyCharged { return "Battery full" }
        guard let mins = b.minutesRemaining else {
            return b.externalConnected ? "Connected to power" : "Calculating…"
        }
        return b.isCharging ? "\(Fmt.duration(minutes: mins)) until full" : "\(Fmt.duration(minutes: mins)) remaining"
    }

    @ViewBuilder private func powerFlow(_ b: BatteryStats) -> some View {
        let bp = b.batteryPower
        HStack(spacing: 0) {
            flowNode(icon: "powerplug.fill", title: "Adapter",
                     value: b.externalConnected ? String(format: "%.1f W", b.systemPowerIn) : "—",
                     color: b.externalConnected ? .green : .secondary)
            flowArrow(active: b.externalConnected)
            flowNode(icon: "laptopcomputer", title: "System",
                     value: String(format: "%.1f W", b.systemLoad), color: .yellow)
            flowArrow(active: abs(bp) > 0.05, reversed: bp < 0)
            flowNode(icon: "battery.75", title: bp >= 0 ? "Charging" : "Draining",
                     value: String(format: "%.1f W", abs(bp)),
                     color: bp >= 0 ? .green : .orange)
        }
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private func flowNode(icon: String, title: String, value: String, color: Color) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 16, weight: .medium)).foregroundStyle(color)
            Text(value).font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(title).font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func flowArrow(active: Bool, reversed: Bool = false) -> some View {
        Image(systemName: reversed ? "arrow.left" : "arrow.right")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(active ? Color.primary.opacity(0.7) : Color.primary.opacity(0.15))
            .frame(width: 22)
    }

    @ViewBuilder private func healthRow(_ b: BatteryStats) -> some View {
        let h = b.health
        let color: Color = h >= 0.8 ? .green : (h >= 0.6 ? .orange : .red)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Health").font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                Text(Fmt.pct(h)).font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(color)
            }
            Meter(value: h, color: color, height: 5)
        }
    }

    @ViewBuilder private func cells(_ b: BatteryStats) -> some View {
        let mx = b.cellVoltages.max() ?? 0, mn = b.cellVoltages.min() ?? 0
        let imbalance = (mx - mn) * 1000
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Cells").font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "Δ %.0f mV", imbalance))
                    .font(.system(size: 9.5, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(imbalance > 50 ? .orange : .secondary)
            }
            HStack(spacing: 6) {
                ForEach(Array(b.cellVoltages.enumerated()), id: \.offset) { i, v in
                    VStack(spacing: 2) {
                        // cell fill: 3.0 V empty … 4.35 V full
                        Meter(value: (v - 3.0) / 1.35, color: .green, height: 5)
                        Text(String(format: "%.3f V", v)).font(.system(size: 9.5, weight: .medium)).monospacedDigit()
                        Text("Cell \(i + 1)").font(.system(size: 8.5)).foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity)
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
        Card(title: "Network", icon: "wifi", tint: Palette.net,
             trailing: w.connected ? (w.phyMode.isEmpty ? "Wi-Fi" : w.phyMode) : "Wi-Fi off") {
            HStack(spacing: 14) {
                rate(icon: "arrow.down", color: Palette.net, value: Fmt.rate(n.down))
                rate(icon: "arrow.up", color: Palette.up, value: Fmt.rate(n.up))
                Spacer()
            }
            DualSparkline(a: m.downHistory, aColor: Palette.net, b: m.upHistory, bColor: Palette.up)
                .frame(height: 46)
            HStack(spacing: 10) {
                LegendItem(color: Palette.net, label: "Total ↓", value: Fmt.bytes(n.totalDown))
                LegendItem(color: Palette.up, label: "Total ↑", value: Fmt.bytes(n.totalUp))
            }
            if w.connected {
                Divider().opacity(0.4)
                HStack(spacing: 8) {
                    SignalBars(quality: w.quality)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(w.ssid ?? "Hidden – grant Location")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(w.ssid == nil ? .secondary : .primary)
                        Text("\(w.interface)\(w.ip.isEmpty ? "" : " · \(w.ip)")")
                            .font(.system(size: 10)).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer()
                }
                LazyVGrid(columns: threeCols, spacing: 9) {
                    Stat(label: "RSSI", value: "\(w.rssi) dBm", color: signalColor(w.quality))
                    Stat(label: "Noise", value: "\(w.noise) dBm")
                    Stat(label: "SNR", value: "\(w.snr) dB")
                    Stat(label: "Tx rate", value: String(format: "%.0f Mbps", w.txRate))
                    Stat(label: "Channel", value: w.channel > 0 ? "\(w.channel)" : "—")
                    Stat(label: "Band", value: w.band.isEmpty ? "—" : w.band)
                }
            }
        }
    }

    private func rate(icon: String, color: Color, value: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundStyle(color)
            Text(value).font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
        }
    }

    private func signalColor(_ q: Double) -> Color { q > 0.6 ? .green : (q > 0.35 ? .yellow : .orange) }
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
    }
}

// MARK: - Disk

private struct DiskCard: View {
    @EnvironmentObject var m: Monitor
    var body: some View {
        let d = m.disk
        Card(title: "Disk", icon: "internaldrive", tint: Palette.disk,
             trailing: "\(Fmt.bytes(d.free)) free") {
            VStack(alignment: .leading, spacing: 4) {
                Meter(value: d.usedFraction, color: Palette.disk, height: 8)
                HStack {
                    Text("\(Fmt.bytes(d.total - d.free)) used of \(Fmt.bytes(d.total))")
                    Spacer()
                    Text(Fmt.pct(d.usedFraction))
                }
                .font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit()
            }
            DualSparkline(a: m.diskReadHistory, aColor: Palette.disk, b: m.diskWriteHistory, bColor: Palette.ram)
                .frame(height: 36)
            HStack(spacing: 10) {
                LegendItem(color: Palette.disk, label: "Read", value: Fmt.rate(d.read))
                LegendItem(color: Palette.ram, label: "Write", value: Fmt.rate(d.write))
            }
        }
    }
}

// MARK: - Settings

private struct SettingsSection: View {
    @EnvironmentObject var m: Monitor
    @AppStorage("showWidget") var showWidget = true
    @AppStorage("widgetLocked") var widgetLocked = false
    @AppStorage("widgetOnTop") var widgetOnTop = false
    @AppStorage("widgetShowAI") var widgetShowAI = true
    @AppStorage("widgetStyle") var widgetStyle = "detailed"
    @AppStorage("mbCPU") var mbCPU = true
    @AppStorage("mbGPU") var mbGPU = false
    @AppStorage("mbRAM") var mbRAM = true
    @AppStorage("mbNet") var mbNet = false
    @AppStorage("mbBattery") var mbBattery = true
    @AppStorage("mbPower") var mbPower = false
    @AppStorage("refreshInterval") var refreshInterval = 2.0
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Card(title: "Settings", icon: "gearshape", tint: .secondary) {
            group("Desktop widget") {
                Toggle("Show desktop widget", isOn: $showWidget)
                Toggle("Lock position", isOn: $widgetLocked)
                Toggle("Keep above windows", isOn: $widgetOnTop)
                Toggle("Show AI usage", isOn: $widgetShowAI)
                Picker("Style", selection: $widgetStyle) {
                    Text("Compact").tag("compact")
                    Text("Detailed").tag("detailed")
                }
                .pickerStyle(.segmented)
            }
            group("Menu bar") {
                LazyVGrid(columns: threeCols, alignment: .leading, spacing: 4) {
                    Toggle("CPU", isOn: $mbCPU)
                    Toggle("GPU", isOn: $mbGPU)
                    Toggle("RAM", isOn: $mbRAM)
                    Toggle("Network", isOn: $mbNet)
                    Toggle("Battery", isOn: $mbBattery)
                    Toggle("Power", isOn: $mbPower)
                }
            }
            group("General") {
                Picker("Refresh", selection: $refreshInterval) {
                    Text("1 s").tag(1.0)
                    Text("2 s").tag(2.0)
                    Text("5 s").tag(5.0)
                }
                .pickerStyle(.segmented)
                .onChange(of: refreshInterval) { _, _ in m.reschedule() }
                Toggle("Launch at login", isOn: Binding(
                    get: { launchAtLogin },
                    set: { on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                        }
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }))
                if let loginError {
                    Text(loginError).font(.system(size: 9.5)).foregroundStyle(.orange)
                }
            }
        }
        .toggleStyle(.checkbox)
        .font(.system(size: 11))
        .controlSize(.small)
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased()).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
    }
}
