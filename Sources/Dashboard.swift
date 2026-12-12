import SwiftUI
import Charts
import Darwin

// MARK: - Navigation

enum DashPage: String, CaseIterable, Identifiable, Hashable {
    case overview, processor, memory, battery, network, storage, claude, chatgpt, exams
    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .processor: return "Processor"
        case .memory: return "Memory"
        case .battery: return "Battery"
        case .network: return "Network"
        case .storage: return "Storage"
        case .claude: return "Claude"
        case .chatgpt: return "ChatGPT"
        case .exams: return "Exams"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .processor: return "cpu"
        case .memory: return "memorychip"
        case .battery: return "battery.100.bolt"
        case .network: return "wifi"
        case .storage: return "internaldrive"
        case .claude: return "sparkle"
        case .chatgpt: return "bubble.left.and.text.bubble.right"
        case .exams: return "graduationcap"
        }
    }

    var tint: Color {
        switch self {
        case .overview: return .secondary
        case .processor: return Palette.cpu
        case .memory: return Palette.ram
        case .battery: return Color(red: 0.35, green: 0.85, blue: 0.40)
        case .network: return Palette.net
        case .storage: return Palette.disk
        case .claude: return Palette.claude
        case .chatgpt: return Palette.chatgpt
        case .exams: return .indigo
        }
    }

    static let system: [DashPage] = [.overview, .processor, .memory, .battery, .network, .storage]
    static let ai: [DashPage] = [.claude, .chatgpt]
}

/// Main app window: a sidebar of areas and a detail page with full charts.
struct DashboardView: View {
    // Deliberately does NOT observe the Monitor: the split view, sidebar and toolbar must not
    // re-evaluate on every 2 s tick. Live values are read by small leaf views instead.
    @State private var selection: DashPage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(initial: DashPage = .overview) {
        _selection = State(initialValue: initial)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("System") {
                    ForEach(DashPage.system) { SidebarRow(page: $0).tag($0) }
                }
                Section("AI Usage") {
                    ForEach(DashPage.ai) { SidebarRow(page: $0).tag($0) }
                }
                Section("Study") {
                    SidebarRow(page: .exams).tag(DashPage.exams)
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 260)
        } detail: {
            let page = selection ?? .overview
            ScrollView {
                DetailPage(page: page, select: { selection = $0 })
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .id(page)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 12)))
            }
            .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.88), value: page)
            .navigationTitle(page.title)
            .background(UptimeSubtitle())
        }
        .frame(minWidth: 820, minHeight: 560)
        // Widgets open resourcemonitor://<page>; App.swift's onOpenURL forwards it here.
        .onReceive(DashboardRouter.shared.$requested) { req in
            if let r = req, let p = DashPage(rawValue: r) {
                selection = p
                DashboardRouter.shared.requested = nil
            }
        }
    }
}

/// Window subtitle ("Up 12d 1h · Cool"), refreshed once a minute instead of every tick.
private struct UptimeSubtitle: View {
    var body: some View {
        TimelineView(.everyMinute) { _ in
            Color.clear.navigationSubtitle("Up \(Fmt.duration(systemUptime())) · \(Self.thermal())")
        }
    }
    static func thermal() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "Cool"
        case .fair: return "Warm"
        case .serious: return "Hot"
        case .critical: return "Critical"
        @unknown default: return "—"
        }
    }
}

/// Skips re-evaluating `content` unless `key` changed. Wrap tick-driven leaves whose
/// displayed values are usually unchanged (storage, AI, limits) so they don't relayout.
private struct Stable<Content: View>: View, Equatable {
    let key: String
    @ViewBuilder let content: () -> Content
    static func == (a: Stable, b: Stable) -> Bool { a.key == b.key }
    var body: some View { content() }
}

private struct SidebarRow: View {
    let page: DashPage
    var body: some View {
        Label {
            Text(page.title)
        } icon: {
            Image(systemName: page.symbol).foregroundStyle(page.tint)
        }
    }
}

private struct DetailPage: View {
    let page: DashPage
    let select: (DashPage) -> Void
    var body: some View {
        switch page {
        case .overview: OverviewPage(select: select)
        case .processor: ProcessorPage()
        case .memory: MemoryPage()
        case .battery: BatteryPage()
        case .network: NetworkPage()
        case .storage: StoragePage()
        case .claude: AIPage(kind: .claude)
        case .chatgpt: AIPage(kind: .chatgpt)
        case .exams: ExamsPage()
        }
    }
}

// MARK: - Shared building blocks

/// When this process started, so charts only plot samples that were actually taken
/// (history buffers are pre-filled with zeros).
private let processStart: Date = {
    var kp = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    if sysctl(&mib, 4, &kp, &size, nil, 0) == 0 {
        let tv = kp.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: Double(tv.tv_sec) + Double(tv.tv_usec) / 1e6)
    }
    return Date()
}()

private func validSamples(_ values: [Double], interval: Double) -> [Double] {
    let taken = Int(Date().timeIntervalSince(processStart) / max(interval, 0.5)) + 1
    return Array(values.suffix(min(values.count, max(2, taken))))
}

private func average(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }

/// Rounds an axis maximum up to a familiar sequence (1, 2, 2.5, 5 × 10ⁿ per tick).
private func niceTicks(maxValue: Double, count: Int = 4) -> [Double] {
    guard maxValue > 0 else { return [0, 0.25, 0.5, 0.75, 1] }
    let raw = maxValue / Double(count)
    let mag = pow(10, floor(log10(raw)))
    let step = [1, 2, 2.5, 5, 10].map { $0 * mag }.first { $0 >= raw } ?? 10 * mag
    return (0...count).map { Double($0) * step }
}

private struct Panel<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }
}

/// Big value with a label under it.
private struct Metric: View {
    let label: String
    let value: String
    var color: Color = .primary
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.system(.title2, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct MetricRow: View {
    let items: [(String, String)]
    var body: some View {
        Panel {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 16, alignment: .leading)],
                      alignment: .leading, spacing: 16) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                    Metric(label: it.0, value: it.1)
                }
            }
        }
    }
}

/// A titled list of label/value rows, like a grouped Form section.
private struct DetailList: View {
    let title: String
    let rows: [(String, String)]
    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.headline).padding(.bottom, 8)
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    if i > 0 { Divider() }
                    HStack(alignment: .firstTextBaseline) {
                        Text(r.0).foregroundStyle(.secondary)
                        Spacer(minLength: 12)
                        Text(r.1).monospacedDigit().multilineTextAlignment(.trailing).textSelection(.enabled)
                    }
                    .font(.body)
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

private struct PageHeader: View {
    let title: String
    let summary: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title2.weight(.semibold))
            Text(summary).font(.body).foregroundStyle(.secondary)
        }
        .padding(.bottom, 4)
    }
}

private struct DashRing: View {
    let value: Double
    let color: Color
    let text: String
    var size: CGFloat = 64
    var slice: Double? = nil
    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.18), lineWidth: size * 0.12)
            Circle()
                .trim(from: 0, to: max(0.002, min(1, value)))
                .stroke(color, style: StrokeStyle(lineWidth: size * 0.12, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.35), value: (value * 50).rounded())
            if let slice, slice > 0.005 {
                Circle()
                    .trim(from: 0, to: min(slice, value))
                    .stroke(Palette.ai, style: StrokeStyle(lineWidth: size * 0.12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Text(text)
                .font(.system(size: max(11, size * 0.24), weight: .semibold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .padding(.horizontal, size * 0.15)
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityValue(text)
    }
}

// MARK: - Time-series chart

struct SeriesSpec {
    let name: String
    let values: [Double]
    let color: Color
    var fill = true
}

private struct TimePoint: Identifiable {
    let id: Int
    let t: Double
    let v: Double
}

/// Line chart over time with a "‑6m … now" axis. `yMax` fixes the scale (e.g. 1 for utilization).
private struct TimeChart: View {
    @EnvironmentObject var m: Monitor
    let series: [SeriesSpec]
    var yMax: Double? = nil
    var yLabel: (Double) -> String = { Fmt.pct($0) }
    var height: CGFloat = 180

    var body: some View {
        let interval = m.refreshInterval
        let span = Double(Monitor.historyLength - 1) * interval
        let all: [[TimePoint]] = series.map { s in
            let v = validSamples(s.values, interval: interval)
            // Downsample to at most 90 points (every other sample) — same shape, half the marks.
            let step = v.count > 90 ? 2 : 1
            return stride(from: v.count - 1, through: 0, by: -step).reversed().map { i in
                TimePoint(id: i, t: -Double(v.count - 1 - i) * interval, v: v[i])
            }
        }
        let peak = all.flatMap { $0 }.map(\.v).max() ?? 0
        let yTicks = yMax != nil ? [0, 0.25, 0.5, 0.75, 1].map { $0 * yMax! } : niceTicks(maxValue: peak)
        let top = yTicks.last ?? 1

        Chart {
            ForEach(Array(series.enumerated()), id: \.offset) { i, s in
                ForEach(all[i]) { p in
                    if s.fill {
                        AreaMark(x: .value("Time", p.t), y: .value(s.name, p.v), stacking: .unstacked)
                            .foregroundStyle(LinearGradient(colors: [s.color.opacity(0.32), s.color.opacity(0.02)],
                                                            startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                    }
                    LineMark(x: .value("Time", p.t), y: .value(s.name, p.v), series: .value("Series", s.name))
                        .foregroundStyle(s.color)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                }
            }
        }
        .chartXScale(domain: -span...0)
        .chartYScale(domain: 0...top)
        .transaction { $0.animation = nil }
        .chartXAxis {
            AxisMarks(values: Self.xTicks(span)) { v in
                let s = v.as(Double.self) ?? 0
                AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                AxisValueLabel(anchor: s == 0 ? .topTrailing : (s <= -span + 0.5 ? .topLeading : .top),
                               collisionResolution: .disabled) {
                    Text(Self.timeLabel(s)).font(.subheadline)
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: yTicks) { v in
                AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                AxisValueLabel {
                    if let d = v.as(Double.self) { Text(yLabel(d)).font(.subheadline) }
                }
            }
        }
        .frame(height: height)
    }

    static func xTicks(_ span: Double) -> [Double] {
        let step: Double = span <= 150 ? 30 : span <= 420 ? 60 : span <= 900 ? 180 : 300
        return Array(stride(from: 0, through: -span, by: -step))
    }

    static func timeLabel(_ s: Double) -> String {
        if s == 0 { return "now" }
        let a = Int(-s.rounded())
        return a % 60 == 0 ? "−\(a / 60)m" : "−\(a)s"
    }
}

/// Titled chart card: headline, current value, one-line summary, then the chart.
private struct ChartCard: View {
    let title: String
    let current: String
    let summary: String
    var color: Color = .primary
    var legend: [(String, Color)] = []
    let chart: TimeChart

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline)
                        Text(summary).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !legend.isEmpty {
                        HStack(spacing: 12) {
                            ForEach(Array(legend.enumerated()), id: \.offset) { _, l in
                                HStack(spacing: 5) {
                                    Capsule().fill(l.1).frame(width: 12, height: 4)
                                    Text(l.0).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    Text(current)
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(color)
                }
                chart
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityValue("\(current). \(summary)")
    }
}

/// Axis-free sparkline for overview tiles.
private struct MiniChart: View {
    @EnvironmentObject var m: Monitor
    let values: [Double]
    let color: Color
    var yMax: Double? = nil
    var body: some View {
        // Tiles redraw every tick, so use the cheap Path sparkline instead of Swift Charts.
        let v = Monitor.recent(values)
        Sparkline(values: v, color: color, maxValue: yMax ?? max(v.max() ?? 0, 0.000_001))
            .frame(height: 38)
        .accessibilityHidden(true)
    }
}

// MARK: - Overview

private struct OverviewPage: View {
    let select: (DashPage) -> Void

    var body: some View {
        // This body has no Monitor dependency, so it is built once; only the tile bodies
        // (OverviewTileBody) re-evaluate each tick, inside fixed-height tiles.
        VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: "Your Mac right now",
                       summary: "Updated every \(Int(max(UserDefaults.standard.double(forKey: "refreshInterval"), 1))) s. Click a tile for details.")
            AIUsageLeftOverview(select: select)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 16)], spacing: 16) {
                ForEach([DashPage.processor, .memory, .battery, .network, .storage, .claude, .chatgpt]) { page in
                    Tile(page: page, select: select) { OverviewTileBody(page: page) }
                }
            }
        }
    }
}

/// Live content of one overview tile. The only overview view that observes the monitor.
private struct OverviewTileBody: View {
    @EnvironmentObject var m: Monitor
    let page: DashPage

    var body: some View {
        switch page {
        case .processor:
            RingRow(value: m.cpu.total, color: Palette.cpu, text: Fmt.pct(m.cpu.total),
                    line1: "User \(Fmt.pct(m.cpu.user)) · System \(Fmt.pct(m.cpu.system))",
                    line2: "GPU \(Fmt.pct(m.gpu))")
            MiniChart(values: m.cpuHistory, color: Palette.cpu, yMax: 1)
        case .memory:
            let split = m.memorySplit
            RingRow(value: m.memory.usedFraction, color: Palette.ram, text: Fmt.pct(m.memory.usedFraction),
                    line1: "\(Fmt.gib(m.memory.used)) of \(Fmt.gib(m.memory.total)) · Pressure: \(pressureText(m.memory.pressureLevel))",
                    line2: "AI apps: \(Fmt.gib(split.ai)) (\(Fmt.pct(split.aiFraction)))",
                    slice: split.aiFraction)
            MiniChart(values: m.memHistory, color: Palette.ram, yMax: 1)
        case .battery:
            let b = m.battery
            RingRow(value: Double(b.percent) / 100, color: Palette.battery(b.percent, charging: b.isCharging),
                    text: b.present ? "\(b.percent)%" : "—",
                    line1: b.stateText,
                    line2: b.present ? String(format: "Mac uses %.1f W · Health %@", b.systemLoad, Fmt.pct(b.health)) : "")
            MiniChart(values: m.powerHistory, color: .yellow)
        case .network:
            HStack(spacing: 18) {
                Metric(label: "Download", value: Fmt.rate(m.net.down), color: Palette.net)
                Metric(label: "Upload", value: Fmt.rate(m.net.up), color: Palette.up)
            }
            MiniChart(values: m.downHistory, color: Palette.net)
        case .storage:
            RingRow(value: m.disk.usedFraction, color: Palette.disk, text: Fmt.pct(m.disk.usedFraction),
                    line1: "\(Fmt.bytes(m.disk.free)) free",
                    line2: "Read \(Fmt.rate(m.disk.read)) · Write \(Fmt.rate(m.disk.write))")
            MiniChart(values: m.diskWriteHistory, color: Palette.disk)
        case .claude:
            let u = m.claude
            // Token totals change about once a minute; skip re-rendering in between.
            Stable(key: "\(u.today)|\(u.blockTokens)|\(u.daily)|\(u.available)") {
                AITileBody(usage: u, color: Palette.claude,
                           detail: u.blockEnds != nil ? "Session: \(Fmt.tokens(u.blockTokens)) tokens" : "No active session")
            }
            .equatable()
        case .chatgpt:
            let u = m.codex
            Stable(key: "\(u.today)|\(u.daily)|\(u.primary?.usedPercent ?? -1)|\(u.available)") {
                AITileBody(usage: u, color: Palette.chatgpt,
                           detail: u.primary.map { "5-hour limit: \(Int($0.usedPercent))% used" } ?? "No limit data yet")
            }
            .equatable()
        default:
            EmptyView()
        }
    }

    private func pressureText(_ l: Int) -> String { l >= 4 ? "Critical" : l >= 2 ? "Elevated" : "Normal" }
}

private struct Tile<Content: View>: View {
    let page: DashPage
    let select: (DashPage) -> Void
    @ViewBuilder var content: Content
    @State private var hover = false

    var body: some View {
        Button { select(page) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label {
                        Text(page.title).font(.headline)
                    } icon: {
                        Image(systemName: page.symbol).foregroundStyle(page.tint)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.tertiary)
                }
                content
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: 180, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(hover ? 0.08 : 0.045)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
        .hoverLift()
        .appearIn(DashPage.allCases.firstIndex(of: page) ?? 0)
        .accessibilityHint("Shows \(page.title) details")
    }
}

private struct RingRow: View {
    let value: Double
    let color: Color
    let text: String
    let line1: String
    let line2: String
    var slice: Double? = nil
    var body: some View {
        HStack(spacing: 14) {
            DashRing(value: value, color: color, text: text, size: 60, slice: slice)
            VStack(alignment: .leading, spacing: 4) {
                Text(line1).font(.callout).lineLimit(2)
                if !line2.isEmpty { Text(line2).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 0)
        }
    }
}

private struct AITileBody: View {
    let usage: AIUsage
    let color: Color
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Fmt.tokens(usage.today))
                    .font(.system(.title, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                Text("tokens today").font(.callout).foregroundStyle(.secondary)
            }
            Text(usage.available ? detail : "No local logs found").font(.callout).foregroundStyle(.secondary)
            Chart(Array(usage.daily.enumerated()), id: \.offset) { i, v in
                BarMark(x: .value("Day", i), y: .value("Tokens", v), width: .ratio(0.7))
                    .foregroundStyle(color.opacity(i == usage.daily.count - 1 ? 1 : 0.5))
                    .cornerRadius(3)
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartXScale(domain: -0.5...Double(usage.daily.count) - 0.5)
            .frame(height: 34)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Processor

private struct ProcessorPage: View {
    @EnvironmentObject var m: Monitor

    private struct Core: Identifiable {
        let id: Int
        let name: String
        let kind: String
        let value: Double
    }

    var body: some View {
        let c = m.cpu
        let cpuAvg = average(validSamples(m.cpuHistory, interval: m.refreshInterval))
        let gpuAvg = average(validSamples(m.gpuHistory, interval: m.refreshInterval))
        let minutes = minutesText
        let cores: [Core] = c.cores.enumerated().map { i, v in
            let isE = i < c.eCores
            let n = isE ? i + 1 : i - c.eCores + 1
            return Core(id: i, name: "\(isE ? "E" : "P")\(n)", kind: isE ? "Efficiency" : "Performance", value: v)
        }

        VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: "Processor",
                       summary: "\(c.cores.count) cores: \(c.eCores) efficiency, \(c.pCores) performance.")
            MetricRow(items: [
                ("Total", Fmt.pct(c.total)),
                ("User", Fmt.pct(c.user)),
                ("System", Fmt.pct(c.system)),
                ("GPU", Fmt.pct(m.gpu)),
                ("Load (1 / 5 / 15 min)", c.load.map { String(format: "%.2f", $0) }.joined(separator: " / ")),
            ])
            ChartCard(title: "CPU", current: Fmt.pct(c.total),
                      summary: "Average \(Fmt.pct(cpuAvg)) over \(minutes)", color: Palette.cpu,
                      chart: TimeChart(series: [SeriesSpec(name: "CPU", values: m.cpuHistory, color: Palette.cpu)], yMax: 1))
            Panel {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Per core").font(.headline)
                            Text("Efficiency cores handle background work; performance cores take heavy tasks.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    Chart(cores) { core in
                        BarMark(x: .value("Core", core.name), y: .value("Usage", core.value), width: .ratio(0.65))
                            .foregroundStyle(by: .value("Type", core.kind))
                            .cornerRadius(4)
                    }
                    .chartForegroundStyleScale(domain: ["Efficiency", "Performance"],
                                               range: [Palette.cpu.opacity(0.55), Palette.cpu])
                    .chartYScale(domain: 0...1)
                    .chartYAxis {
                        AxisMarks(position: .leading, values: [0, 0.25, 0.5, 0.75, 1]) { v in
                            AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                            AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.pct(d)).font(.subheadline) } }
                        }
                    }
                    .chartXAxis {
                        AxisMarks { _ in AxisValueLabel().font(.subheadline) }
                    }
                    .chartLegend(position: .top, alignment: .trailing)
                    .frame(height: 170)
                    .accessibilityLabel("Per-core usage")
                }
            }
            ChartCard(title: "GPU", current: Fmt.pct(m.gpu),
                      summary: "Average \(Fmt.pct(gpuAvg)) over \(minutes)", color: Palette.gpu,
                      chart: TimeChart(series: [SeriesSpec(name: "GPU", values: m.gpuHistory, color: Palette.gpu)], yMax: 1, height: 140))
        }
    }

    private var minutesText: String {
        let s = Double(validSamples(m.cpuHistory, interval: m.refreshInterval).count - 1) * m.refreshInterval
        return s >= 60 ? "\(Int(s / 60)) min" : "\(Int(s)) s"
    }
}

// MARK: - Memory

private struct MemoryPage: View {
    @EnvironmentObject var m: Monitor

    private struct Part: Identifiable {
        var id: String { name }
        let name: String
        let gb: Double
    }

    var body: some View {
        let mem = m.memory
        let gb = 1_073_741_824.0
        let split = m.memorySplit
        let parts = [
            Part(name: "AI apps", gb: split.ai / gb),
            Part(name: "Other apps", gb: split.otherApps / gb),
            Part(name: "Wired", gb: mem.wired / gb),
            Part(name: "Compressed", gb: split.compressed / gb),
            Part(name: "Cached", gb: mem.cached / gb),
            Part(name: "Free", gb: mem.free / gb),
        ]
        let avg = average(validSamples(m.memHistory, interval: m.refreshInterval))

        VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: "Memory", summary: "\(Fmt.gib(mem.used)) of \(Fmt.gib(mem.total)) in use. AI apps are using \(Fmt.gib(split.ai)) (\(Fmt.pct(split.aiFraction)) of RAM).")
            Panel {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Composition").font(.headline)
                        Spacer()
                        PressureLabel(level: mem.pressureLevel)
                    }
                    Chart(parts) { p in
                        BarMark(x: .value("GB", p.gb), y: .value("Memory", "RAM"))
                            .foregroundStyle(by: .value("Type", p.name))
                    }
                    .chartForegroundStyleScale(domain: parts.map(\.name),
                                               range: [Palette.ai, Palette.ram, Palette.ram.opacity(0.6), Color(red: 0.95, green: 0.45, blue: 0.5),
                                                       Color.gray.opacity(0.7), Color.primary.opacity(0.12)])
                    .chartXScale(domain: 0...(mem.total / gb))
                    .chartYAxis(.hidden)
                    .chartXAxis {
                        AxisMarks(values: niceTicks(maxValue: mem.total / gb)) { v in
                            AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                            AxisValueLabel { if let d = v.as(Double.self) { Text("\(Int(d)) GB").font(.subheadline) } }
                        }
                    }
                    .chartLegend(.hidden)
                    .frame(height: 64)
                    .accessibilityLabel("Memory composition")
                    .accessibilityValue(parts.map { "\($0.name) \(String(format: "%.1f", $0.gb)) GB" }.joined(separator: ", "))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: 10) {
                        ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                            HStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 2).fill(partColor(i)).frame(width: 10, height: 10)
                                Text(p.name).foregroundStyle(.secondary)
                                Text(String(format: "%.1f GB", p.gb)).monospacedDigit()
                            }
                            .font(.callout)
                        }
                    }
                }
            }
            ChartCard(title: "Memory used", current: Fmt.pct(mem.usedFraction),
                      summary: "Average \(Fmt.pct(avg)) recently", color: Palette.ram,
                      chart: TimeChart(series: [SeriesSpec(name: "Used", values: m.memHistory, color: Palette.ram)], yMax: 1))
            Panel {
                AIAppsMemoryView()
            }
            DetailList(title: "Details", rows: [
                ("Physical memory", Fmt.gib(mem.total)),
                ("Used (app + wired + compressed)", Fmt.gib(mem.used)),
                ("Cached files", Fmt.gib(mem.cached)),
                ("Swap used", "\(Fmt.gib(mem.swapUsed)) of \(Fmt.gib(mem.swapTotal))"),
            ])
        }
    }

    private func partColor(_ i: Int) -> Color {
        [Palette.ai, Palette.ram, Palette.ram.opacity(0.6), Color(red: 0.95, green: 0.45, blue: 0.5), Color.gray.opacity(0.7), Color.primary.opacity(0.12)][i]
    }
}

private struct PressureLabel: View {
    let level: Int
    var body: some View {
        let (text, symbol, color): (String, String, Color) =
            level >= 4 ? ("Critical pressure", "xmark.octagon.fill", .red)
            : level >= 2 ? ("Elevated pressure", "exclamationmark.triangle.fill", .orange)
            : ("Normal pressure", "checkmark.circle.fill", .green)
        Label(text, systemImage: symbol)
            .font(.callout.weight(.medium))
            .foregroundStyle(color)
    }
}

// MARK: - Battery

private struct BatteryPage: View {
    @EnvironmentObject var m: Monitor

    var body: some View {
        let b = m.battery
        VStack(alignment: .leading, spacing: 16) {
            if !b.present {
                PageHeader(title: "Battery", summary: "This Mac doesn’t have a battery.")
            } else {
                BatteryHero(b: b)
                PowerFlow(b: b)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 360), spacing: 16)], spacing: 16) {
                    ChartCard(title: "System power", current: String(format: "%.1f W", b.systemLoad),
                              summary: String(format: "Average %.1f W recently", average(validSamples(m.powerHistory, interval: m.refreshInterval))),
                              color: .yellow,
                              chart: TimeChart(series: [SeriesSpec(name: "Power", values: m.powerHistory, color: .yellow)],
                                               yLabel: { "\(Int($0)) W" }, height: 160))
                    ChartCard(title: "Charge", current: "\(b.percent)%",
                              summary: b.stateText, color: Palette.battery(b.percent, charging: b.isCharging),
                              chart: TimeChart(series: [SeriesSpec(name: "Charge", values: m.batteryHistory,
                                                                   color: Palette.battery(b.percent, charging: b.isCharging))],
                                               yMax: 100, yLabel: { "\(Int($0))%" }, height: 160))
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                    HealthPanel(b: b)
                    DetailList(title: "Electrical", rows: electrical(b))
                    DetailList(title: "Capacity", rows: [
                        ("Design capacity", "\(b.designCapacity) mAh"),
                        ("Maximum capacity", "\(b.nominalCapacity) mAh"),
                        ("Full charge capacity", "\(b.fullChargeCapacity) mAh"),
                        ("Current charge", "\(b.currentCapacity) mAh"),
                    ])
                    DetailList(title: "Power adapter", rows: adapter(b))
                    DetailList(title: "Hardware", rows: [
                        ("Battery controller", b.deviceName.isEmpty ? "—" : b.deviceName),
                        ("Serial number", b.serial.isEmpty ? "—" : b.serial),
                    ])
                }
            }
        }
    }

    private func electrical(_ b: BatteryStats) -> [(String, String)] {
        var rows: [(String, String)] = [
            ("Voltage", String(format: "%.2f V", b.voltage)),
            ("Current", String(format: "%+.2f A", b.amperage)),
            ("Battery power", String(format: "%+.1f W", b.batteryPower)),
            ("Temperature", b.temperature > 0 ? String(format: "%.1f °C", b.temperature) : "—"),
        ]
        if !b.cellVoltages.isEmpty {
            rows.append(("Cell voltages", b.cellVoltages.map { String(format: "%.3f", $0) }.joined(separator: " · ") + " V"))
            let spread = ((b.cellVoltages.max() ?? 0) - (b.cellVoltages.min() ?? 0)) * 1000
            rows.append(("Cell imbalance", String(format: "%.0f mV", spread)))
        }
        return rows
    }

    private func adapter(_ b: BatteryStats) -> [(String, String)] {
        guard b.externalConnected else { return [("Status", "Not connected")] }
        var rows: [(String, String)] = [
            ("Rated power", b.adapterWatts > 0 ? "\(b.adapterWatts) W" : "—"),
            ("Voltage", String(format: "%.1f V", b.adapterVoltage)),
            ("Current", String(format: "%.2f A", b.adapterCurrent)),
            ("Drawing now", String(format: "%.1f W", b.systemPowerIn)),
        ]
        if !b.adapterName.isEmpty { rows.insert(("Name", b.adapterName), at: 0) }
        if b.notChargingReason != 0 { rows.append(("Not-charging code", "\(b.notChargingReason)")) }
        return rows
    }
}

private func batterySymbol(_ b: BatteryStats) -> String {
    if b.isCharging || b.externalConnected { return "battery.100.bolt" }
    switch b.percent {
    case 88...: return "battery.100"
    case 63...: return "battery.75"
    case 38...: return "battery.50"
    case 13...: return "battery.25"
    default: return "battery.0"
    }
}

private struct BatteryHero: View {
    let b: BatteryStats
    var body: some View {
        let color = Palette.battery(b.percent, charging: b.isCharging)
        Panel(padding: 20) {
            HStack(alignment: .center, spacing: 20) {
                DashRing(value: Double(b.percent) / 100, color: color, text: "\(b.percent)%", size: 96)
                VStack(alignment: .leading, spacing: 6) {
                    Label(b.stateText, systemImage: batterySymbol(b))
                        .font(.title2.weight(.semibold))
                        .symbolRenderingMode(.hierarchical)
                    if let mins = b.minutesRemaining {
                        Text(b.isCharging ? "\(Fmt.duration(minutes: mins)) until full" : "\(Fmt.duration(minutes: mins)) remaining")
                            .font(.body).foregroundStyle(.secondary)
                    } else {
                        Text(b.externalConnected ? "On power adapter" : "Estimating time remaining…")
                            .font(.body).foregroundStyle(.secondary)
                    }
                    Text("\(b.currentCapacity) of \(b.fullChargeCapacity) mAh")
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                HStack(spacing: 28) {
                    Metric(label: "Health", value: Fmt.pct(b.health))
                    Metric(label: "Cycles", value: "\(b.cycleCount)")
                    Metric(label: "Temperature", value: b.temperature > 0 ? String(format: "%.1f°", b.temperature) : "—")
                }
                .fixedSize()
            }
        }
    }
}

/// Charger → Mac ← Battery, with the direction and watts of each flow (AlDente-style).
private struct PowerFlow: View {
    let b: BatteryStats

    var body: some View {
        let bp = b.batteryPower
        let batteryState: (String, Bool, Bool) = // label, active, flowsToMac
            bp < -0.1 ? (String(format: "%.1f W", -bp), true, true)
            : bp > 0.1 ? (String(format: "%.1f W", bp), true, false)
            : ("Idle", false, false)

        Panel(padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Power flow").font(.headline)
                    Spacer()
                    Text(summary(bp)).font(.callout).foregroundStyle(.secondary)
                }
                HStack(spacing: 0) {
                    FlowNode(symbol: "powerplug.fill", title: "Charger",
                             value: b.externalConnected ? String(format: "%.1f W", b.systemPowerIn) : "Unplugged",
                             color: b.externalConnected ? .green : .secondary)
                    FlowConnector(label: b.externalConnected ? String(format: "%.1f W", b.systemPowerIn) : "",
                                  active: b.externalConnected, pointsRight: true, color: .green)
                    FlowNode(symbol: "laptopcomputer", title: "Mac uses",
                             value: String(format: "%.1f W", b.systemLoad), color: .yellow)
                    FlowConnector(label: batteryState.0, active: batteryState.1,
                                  pointsRight: !batteryState.2, color: batteryState.2 ? .orange : .green)
                    FlowNode(symbol: batterySymbol(b), title: "Battery",
                             value: bp < -0.1 ? "Draining" : bp > 0.1 ? "Charging" : "Idle",
                             color: Palette.battery(b.percent, charging: b.isCharging))
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Power flow")
        .accessibilityValue(summary(bp))
    }

    private func summary(_ bp: Double) -> String {
        if !b.externalConnected { return String(format: "Running on battery, using %.1f W", b.systemLoad) }
        if bp < -0.1 { return String(format: "Charger can’t keep up: the battery adds %.1f W", -bp) }
        if bp > 0.1 { return String(format: "Charger powers the Mac and charges the battery at %.1f W", bp) }
        return "Charger powers the Mac; battery is idle"
    }
}

private struct FlowNode: View {
    let symbol: String
    let title: String
    let value: String
    let color: Color
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().fill(color.opacity(0.15))
                Image(systemName: symbol)
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(color)
                    .symbolRenderingMode(.hierarchical)
            }
            .frame(width: 64, height: 64)
            Text(title).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
        }
        .frame(minWidth: 110)
    }
}

private struct FlowConnector: View {
    let label: String
    let active: Bool
    let pointsRight: Bool
    let color: Color
    var body: some View {
        VStack(spacing: 6) {
            Text(active ? label : " ")
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(active ? color : .secondary)
            HStack(spacing: 0) {
                if !pointsRight { arrowHead("chevron.left") }
                Rectangle()
                    .fill(active ? color : Color.secondary.opacity(0.3))
                    .frame(height: active ? 3 : 2)
                    .overlay(alignment: .center) {
                        if !active {
                            Rectangle().fill(.clear).frame(height: 2)
                        }
                    }
                if pointsRight { arrowHead("chevron.right") }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 6)
        .padding(.bottom, 44)
    }

    private func arrowHead(_ name: String) -> some View {
        FlowChevrons(pointsRight: name == "chevron.right", active: active, color: active ? color : .secondary, size: 14)
    }
}

private struct HealthPanel: View {
    let b: BatteryStats
    var body: some View {
        let healthy = b.health >= 0.8
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                Text("Health").font(.headline)
                Gauge(value: min(b.health, 1)) {
                    Text("Maximum capacity")
                } currentValueLabel: {
                    Text(Fmt.pct(b.health))
                }
                .gaugeStyle(.linearCapacity)
                .tint(healthy ? .green : .orange)
                Label(healthy ? "Normal" : "Service recommended",
                      systemImage: healthy ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(healthy ? .green : .orange)
                    .font(.callout.weight(.medium))
                Divider()
                HStack {
                    Text("Charge cycles").foregroundStyle(.secondary)
                    Spacer()
                    Text("\(b.cycleCount)").monospacedDigit()
                }
                Text("Health compares today’s maximum capacity (\(b.nominalCapacity) mAh) with the original design capacity (\(b.designCapacity) mAh).")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Network

private struct NetworkPage: View {
    @EnvironmentObject var m: Monitor
    var body: some View {
        let n = m.net
        let w = n.wifi
        let downAvg = average(validSamples(m.downHistory, interval: m.refreshInterval))
        VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: "Network", summary: w.connected ? "Connected over Wi-Fi\(w.band.isEmpty ? "" : " · \(w.band)")" : "Wi-Fi not connected")
            MetricRow(items: [
                ("Download now", Fmt.rate(n.down)),
                ("Upload now", Fmt.rate(n.up)),
                ("Received since startup", Fmt.bytes(n.totalDown)),
                ("Sent since startup", Fmt.bytes(n.totalUp)),
            ])
            ChartCard(title: "Throughput", current: "↓ \(Fmt.rate(n.down))",
                      summary: "Average download \(Fmt.rate(downAvg)) recently", color: Palette.net,
                      legend: [("Download", Palette.net), ("Upload", Palette.up)],
                      chart: TimeChart(series: [
                          SeriesSpec(name: "Download", values: m.downHistory, color: Palette.net),
                          SeriesSpec(name: "Upload", values: m.upHistory, color: Palette.up, fill: false),
                      ], yLabel: { Fmt.rate($0) }, height: 200))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                DetailList(title: "Wi-Fi", rows: [
                    ("Network", w.ssid ?? (w.connected ? "Hidden — allow Location in System Settings" : "Not connected")),
                    ("Signal", w.connected ? "\(w.rssi) dBm · \(Fmt.pct(w.quality))" : "—"),
                    ("Noise", w.connected ? "\(w.noise) dBm" : "—"),
                    ("Signal-to-noise", w.connected ? "\(w.snr) dB" : "—"),
                ])
                DetailList(title: "Connection", rows: [
                    ("Link speed", w.connected ? String(format: "%.0f Mbps", w.txRate) : "—"),
                    ("Channel", w.channel > 0 ? "\(w.channel)\(w.band.isEmpty ? "" : " (\(w.band))")" : "—"),
                    ("Standard", w.phyMode.isEmpty ? "—" : w.phyMode),
                    ("IP address", w.ip.isEmpty ? "—" : w.ip),
                    ("Interface", w.interface.isEmpty ? "—" : w.interface),
                ])
            }
        }
    }
}

// MARK: - Storage

private struct StoragePage: View {
    @EnvironmentObject var m: Monitor
    var body: some View {
        let d = m.disk
        let used = d.total - d.free
        VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: "Storage", summary: "\(Fmt.bytes(d.free)) available of \(Fmt.bytes(d.total)).")
            Panel {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Startup disk").font(.headline)
                        Spacer()
                        Text("\(Fmt.bytes(used)) used").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Gauge(value: d.usedFraction) {
                        EmptyView()
                    } currentValueLabel: {
                        Text(Fmt.pct(d.usedFraction))
                    }
                    .gaugeStyle(.linearCapacity)
                    .tint(d.usedFraction > 0.9 ? .orange : Palette.disk)
                    if d.usedFraction > 0.9 {
                        Label("Your disk is almost full. macOS needs free space for updates and memory swap.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(.orange)
                    }
                }
            }
            ChartCard(title: "Disk activity", current: "W \(Fmt.rate(d.write))",
                      summary: "Read \(Fmt.rate(d.read)) · Write \(Fmt.rate(d.write)) now", color: Palette.disk,
                      legend: [("Read", Palette.disk), ("Write", Palette.ram)],
                      chart: TimeChart(series: [
                          SeriesSpec(name: "Read", values: m.diskReadHistory, color: Palette.disk),
                          SeriesSpec(name: "Write", values: m.diskWriteHistory, color: Palette.ram, fill: false),
                      ], yLabel: { Fmt.rate($0) }, height: 200))
        }
    }
}

// MARK: - AI usage

private struct AIPage: View {
    enum Kind { case claude, chatgpt }
    @EnvironmentObject var m: Monitor
    let kind: Kind

    private struct Day: Identifiable {
        let id: Int
        let label: String
        let tokens: Double
    }
    private struct Hour: Identifiable {
        let id: Int
        let tokens: Double
    }

    var body: some View {
        let u = kind == .claude ? m.claude : m.codex
        let color = kind == .claude ? Palette.claude : Palette.chatgpt
        let name = kind == .claude ? "Claude Code" : "ChatGPT · Codex"
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let days: [Day] = u.daily.enumerated().map { i, v in
            let date = cal.date(byAdding: .day, value: i - (u.daily.count - 1), to: today) ?? today
            return Day(id: i, label: i == u.daily.count - 1 ? "Today" : date.formatted(.dateTime.weekday(.abbreviated)), tokens: v)
        }
        let hours = u.hourly.enumerated().map { Hour(id: $0.offset, tokens: $0.element) }
        let nowHour = cal.component(.hour, from: Date())

        VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: name, summary: lastActive(u))
            if !u.available {
                Panel {
                    Label("No local logs found in \(kind == .claude ? "~/.claude" : "~/.codex").",
                          systemImage: "tray")
                        .foregroundStyle(.secondary)
                }
            }
            if kind == .claude {
                LimitsLeftPanel(name: "Plan usage left", color: color, info: m.claudeLimits, large: true,
                                connect: m.claudeNeedsClick && !m.claudeLimitsEnabled ? { m.connectClaudeLimits() } : nil,
                                retry: { m.connectClaudeLimits() },
                                note: "From Anthropic, for your Claude plan (shared by Claude Code and claude.ai).",
                                refresh: { m.refreshAIUsageNow() }, refreshing: m.aiRefreshing)
                ClaudeSession(u: u, color: color)
            } else {
                LimitsLeftPanel(name: "Plan usage left", color: color, info: m.chatgptLimits, large: true,
                                plan: u.plan,
                                note: "From OpenAI via Codex, for your ChatGPT plan. Checked every 5 minutes.",
                                refresh: { m.refreshAIUsageNow() }, refreshing: m.aiRefreshing)
            }
            MetricRow(items: [
                ("Tokens today", Fmt.tokens(u.today)),
                ("Output today", Fmt.tokens(u.todayOutput)),
                ("Last 7 days", Fmt.tokens(u.week)),
            ])
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 360), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                Panel {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Last 7 days").font(.headline)
                        Text("Total tokens per day, including cached input.").font(.callout).foregroundStyle(.secondary)
                        Chart(days) { d in
                            BarMark(x: .value("Day", d.label), y: .value("Tokens", d.tokens), width: .ratio(0.6))
                                .foregroundStyle(color.opacity(d.id == days.count - 1 ? 1 : 0.55))
                                .cornerRadius(4)
                        }
                        .chartYAxis {
                            AxisMarks(position: .leading, values: niceTicks(maxValue: days.map(\.tokens).max() ?? 0)) { v in
                                AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.tokens(d)).font(.subheadline) } }
                            }
                        }
                        .chartXAxis { AxisMarks { _ in AxisValueLabel().font(.subheadline) } }
                        .frame(height: 180)
                        .accessibilityLabel("Tokens per day, last 7 days")
                        .accessibilityValue(days.map { "\($0.label) \(Fmt.tokens($0.tokens))" }.joined(separator: ", "))
                    }
                }
                Panel {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Today by hour").font(.headline)
                        Text("Busiest hour: \(busiest(hours))").font(.callout).foregroundStyle(.secondary)
                        if hours.allSatisfy({ $0.tokens == 0 }) {
                            Text("No activity yet today.")
                                .font(.callout).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 180)
                        } else {
                        Chart(hours) { h in
                            BarMark(x: .value("Hour", h.id), y: .value("Tokens", h.tokens), width: .fixed(9))
                                .foregroundStyle(color.opacity(h.id == nowHour ? 1 : 0.55))
                                .cornerRadius(2)
                        }
                        .chartXScale(domain: -0.5...23.5)
                        .chartXAxis {
                            AxisMarks(values: [0, 6, 12, 18]) { v in
                                AxisTick()
                                AxisValueLabel {
                                    if let h = v.as(Int.self) { Text(hourLabel(h)).font(.subheadline) }
                                }
                            }
                        }
                        .chartYAxis {
                            AxisMarks(position: .leading, values: niceTicks(maxValue: hours.map(\.tokens).max() ?? 0)) { v in
                                AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.tokens(d)).font(.subheadline) } }
                            }
                        }
                        .frame(height: 180)
                        .accessibilityLabel("Tokens by hour today")
                        }
                    }
                }
            }
            if !u.topModels.isEmpty {
                Panel {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(kind == .chatgpt ? "Codex models today" : "Models today").font(.headline)
                        let total = max(u.topModels.map(\.1).reduce(0, +), 1)
                        ForEach(Array(u.topModels.enumerated()), id: \.offset) { _, mdl in
                            HStack(spacing: 12) {
                                Text(mdl.0).font(.body).frame(width: 180, alignment: .leading).lineLimit(1)
                                ProgressView(value: mdl.1 / total).tint(color)
                                Text(Fmt.tokens(mdl.1)).font(.body).monospacedDigit().frame(width: 70, alignment: .trailing)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            Text(kind == .claude
                 ? "Token counts are read from Claude Code’s local logs. Plan usage left comes from Anthropic once you connect in Settings › AI."
                 : "Token counts are read from Codex’s local logs and don’t include ChatGPT in the browser or app.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func lastActive(_ u: AIUsage) -> String {
        guard let d = u.lastActivity else { return "No activity in the last 7 days." }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return "Last active \(f.localizedString(for: d, relativeTo: Date()))."
    }

    private func busiest(_ hours: [Hour]) -> String {
        guard let h = hours.max(by: { $0.tokens < $1.tokens }), h.tokens > 0 else { return "none yet" }
        return "\(hourLabel(h.id)) · \(Fmt.tokens(h.tokens)) tokens"
    }

    private func hourLabel(_ h: Int) -> String {
        let d = Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date()) ?? Date()
        return d.formatted(.dateTime.hour())
    }
}

private struct ClaudeSession: View {
    let u: AIUsage
    let color: Color
    var body: some View {
        Panel {
            HStack(spacing: 16) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(color)
                    .frame(width: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Current 5-hour session").font(.headline)
                    if let end = u.blockEnds {
                        HStack(spacing: 4) {
                            Text("\(Fmt.tokens(u.blockTokens)) tokens so far · resets in")
                            Text(end, style: .relative)
                        }
                        .font(.body).foregroundStyle(.secondary).monospacedDigit()
                    } else {
                        Text("No active session. A new one starts with your next message.")
                            .font(.body).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
        }
    }
}

// MARK: - Plan usage left (5-hour and 7-day)

private func limitTint(left: Double, brand: Color) -> Color {
    left <= 10 ? .red : left <= 30 ? .orange : brand
}

/// One window ("5-hour" / "7-day") as a ring showing % LEFT, with its reset countdown.
private struct LimitLeftRing: View {
    let title: String
    let window: RateWindow?
    let brand: Color
    var size: CGFloat = 104

    var body: some View {
        let left = window.map { max(0, min(100, 100 - $0.usedPercent)) }
        let color = limitTint(left: left ?? 100, brand: brand)
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(color.opacity(0.16), lineWidth: size * 0.1)
                Circle()
                    .trim(from: 0, to: max(0.002, (left ?? 0) / 100))
                    .stroke(color, style: StrokeStyle(lineWidth: size * 0.1, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.5), value: left)
                VStack(spacing: 0) {
                    Text(left.map { "\(Int($0.rounded()))%" } ?? "—")
                        .font(.system(size: size * 0.26, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text("left").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(width: size, height: size)
            Text(title).font(.headline)
            Group {
                if let r = window?.resetsAt, r > Date() {
                    HStack(spacing: 3) {
                        Text("Resets in")
                        Text(r, style: .relative)
                    }
                } else if window != nil {
                    Text("Window not started")
                } else {
                    Text("No data")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .frame(minWidth: size + 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) limit")
        .accessibilityValue(left.map { "\(Int($0.rounded())) percent left" } ?? "No data")
    }
}

/// 5-hour and 7-day "% left" for one service, with connect / retry states.
private struct LimitsLeftPanel: View {
    let name: String
    let color: Color
    let info: LimitInfo
    var large = false
    var plan: String? = nil
    var connect: (() -> Void)? = nil
    var retry: (() -> Void)? = nil
    var note: String? = nil
    var details: (() -> Void)? = nil
    var refresh: (() -> Void)? = nil
    var refreshing = false

    var body: some View {
        Panel(padding: large ? 20 : 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(name).font(large ? .title3.weight(.semibold) : .headline)
                    if let plan {
                        Text(plan.capitalized)
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Capsule().fill(color.opacity(0.18)))
                    }
                    Spacer()
                    if let a = info.asOf {
                        Text("Updated \(RelativeDateTimeFormatter().localizedString(for: a, relativeTo: Date()))")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if let refresh {
                        RefreshButton(busy: refreshing, action: refresh, size: large ? 14 : 12)
                            .keyboardShortcut(large ? KeyboardShortcut("r", modifiers: .command) : nil)
                    }
                    if let details {
                        Button(action: details) {
                            Image(systemName: "chevron.right")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Show \(name) details")
                        .accessibilityLabel("Show details")
                    }
                }
                if info.hasData {
                    HStack(alignment: .top, spacing: large ? 48 : 24) {
                        LimitLeftRing(title: "5-hour", window: info.fiveHour, brand: color, size: large ? 112 : 84)
                        LimitLeftRing(title: "7-day", window: info.weekly, brand: color, size: large ? 112 : 84)
                        Spacer(minLength: 0)
                    }
                } else {
                    unavailable
                }
                if let note { Text(note).font(.callout).foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private var unavailable: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(info.status ?? "Not available", systemImage: connect != nil ? "link" : "exclamationmark.circle")
                .font(.body)
                .foregroundStyle(.secondary)
            if let connect {
                Text("Resource Monitor can read Claude Code’s sign-in from your Keychain to show how much of your 5-hour and 7-day limits is left. macOS will ask for permission.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Connect Claude…", action: connect)
                    .buttonStyle(.borderedProminent)
                    .tint(color)
            } else if let retry, info.status != "Connecting…" {
                Button("Try Again", action: retry)
            }
        }
    }
}

/// Overview header: Claude and ChatGPT usage left, side by side.
private struct AIUsageLeftOverview: View {
    @EnvironmentObject var m: Monitor
    let select: (DashPage) -> Void

    var body: some View {
        let c = m.claudeLimits, g = m.chatgptLimits
        let needsConnect = m.claudeNeedsClick && !m.claudeLimitsEnabled
        let key = [c, g].map { l in
            "\(l.fiveHour?.usedPercent ?? -1)|\(l.weekly?.usedPercent ?? -1)|\(l.status ?? "")|\(l.asOf.map { Int($0.timeIntervalSince1970 / 60) } ?? 0)"
        }.joined(separator: "/") + "|\(needsConnect)|\(m.aiRefreshing)|\(m.codex.plan ?? "")|\(Int(Date().timeIntervalSince1970 / 60))"
        Stable(key: key) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 360), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                OverviewLimit(page: .claude, select: select, info: c,
                              connect: needsConnect ? { m.connectClaudeLimits() } : nil,
                              retry: { m.connectClaudeLimits() },
                              refresh: { m.refreshAIUsageNow() }, refreshing: m.aiRefreshing)
                OverviewLimit(page: .chatgpt, select: select, info: g, plan: m.codex.plan,
                              refresh: { m.refreshAIUsageNow() }, refreshing: m.aiRefreshing)
            }
        }
        .equatable()
    }
}

private struct OverviewLimit: View {
    let page: DashPage
    let select: (DashPage) -> Void
    let info: LimitInfo
    var plan: String? = nil
    var connect: (() -> Void)? = nil
    var retry: (() -> Void)? = nil
    var refresh: (() -> Void)? = nil
    var refreshing = false

    var body: some View {
        LimitsLeftPanel(name: "\(page.title) usage left", color: page.tint, info: info, plan: plan,
                        connect: connect, retry: retry, details: { select(page) },
                        refresh: refresh, refreshing: refreshing)
    }
}
