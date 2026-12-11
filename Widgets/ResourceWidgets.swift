import WidgetKit
import SwiftUI

// MARK: - Timeline

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let isStale: Bool        // app hasn't written for a while (not running)
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: .preview, isStale: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        let snap = context.isPreview ? .preview : (WidgetSnapshot.load() ?? .preview)
        completion(SnapshotEntry(date: .now, snapshot: snap, isStale: false))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let snap = WidgetSnapshot.load()
        let entry = SnapshotEntry(date: .now, snapshot: snap ?? .preview,
                                  isStale: snap.map { Date().timeIntervalSince($0.date) > 600 } ?? true)
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(5 * 60))))
    }
}

// MARK: - Bundle

@main
struct ResourceWidgets: WidgetBundle {
    var body: some Widget {
        SystemWidget()
        MemoryWidget()
        BatteryWidget()
        AIUsageWidget()
        ExamWidget()
    }
}

struct SystemWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "System", provider: SnapshotProvider()) { SystemView(entry: $0) }
            .configurationDisplayName("System")
            .description("CPU, GPU, memory and battery at a glance.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct MemoryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Memory", provider: SnapshotProvider()) { MemoryView(entry: $0) }
            .configurationDisplayName("Memory & AI apps")
            .description("How much RAM is in use, and how much of it AI apps are taking.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct BatteryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Battery", provider: SnapshotProvider()) { BatteryView(entry: $0) }
            .configurationDisplayName("Battery")
            .description("Charge, power flow, health, cycles and temperature.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Building blocks

private struct WRing: View {
    var value: Double
    var color: Color
    var text: String
    var label: String
    var slice: Double? = nil
    var size: CGFloat = 52
    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(color.opacity(0.2), lineWidth: size * 0.12)
                Circle().trim(from: 0, to: max(0.002, min(1, value)))
                    .stroke(color, style: StrokeStyle(lineWidth: size * 0.12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .widgetAccentable()
                if let slice, slice > 0.005 {
                    Circle().trim(from: 0, to: min(slice, value))
                        .stroke(Palette.ai, style: StrokeStyle(lineWidth: size * 0.12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Text(text).font(.system(size: size * 0.25, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())   // widgets.md: animate data updates
                    .minimumScaleFactor(0.6).lineLimit(1).padding(.horizontal, size * 0.14)
            }
            .frame(width: size, height: size)
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(text)
    }
}

private struct WBar: View {
    var segments: [(Double, Color)]
    var total: Double
    var height: CGFloat = 8
    var body: some View {
        GeometryReader { g in
            HStack(spacing: 1.5) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, s in
                    Rectangle().fill(s.1).frame(width: max(0, g.size.width * CGFloat(s.0 / max(total, 1))))
                }
                Spacer(minLength: 0)
            }
            .background(Color.primary.opacity(0.1))
            .clipShape(Capsule())
        }
        .frame(height: height)
    }
}

private struct WSpark: View {
    var values: [Double]
    var color: Color
    var body: some View {
        GeometryReader { g in
            let n = max(values.count - 1, 1)
            let pts = values.enumerated().map {
                CGPoint(x: g.size.width * CGFloat($0.offset) / CGFloat(n), y: g.size.height * (1 - CGFloat(min(max($0.element, 0), 1))))
            }
            ZStack {
                Path { p in
                    guard let f = pts.first, let l = pts.last else { return }
                    p.move(to: CGPoint(x: f.x, y: g.size.height)); pts.forEach { p.addLine(to: $0) }
                    p.addLine(to: CGPoint(x: l.x, y: g.size.height)); p.closeSubpath()
                }.fill(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                Path { p in
                    guard let f = pts.first else { return }
                    p.move(to: f); pts.dropFirst().forEach { p.addLine(to: $0) }
                }.stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

private struct Header: View {
    var title: String
    var symbol: String
    var entry: SnapshotEntry
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Text(title).font(.system(size: 12, weight: .semibold))
            Spacer(minLength: 0)
            if entry.isStale {
                Text("Open app").font(.system(size: 11)).foregroundStyle(.orange)
            } else {
                Text(entry.snapshot.date, style: .relative).font(.system(size: 11)).foregroundStyle(.secondary)
                    .monospacedDigit().lineLimit(1)
            }
        }
    }
}

private func batteryColor(_ b: WidgetSnapshot.Battery) -> Color { Palette.battery(b.percent, charging: b.isCharging) }

// MARK: - Shared chrome

/// Full-bleed background in semantic colors (light and dark), so the widget reads as one
/// surface instead of a grey frame around content (widgets.md › Support light and dark appearances).
struct WidgetBackground: View {
    var body: some View {
        LinearGradient(colors: [Color(nsColor: .controlBackgroundColor), Color(nsColor: .windowBackgroundColor)],
                       startPoint: .top, endPoint: .bottom)
    }
}

extension View {
    /// Fill the whole widget (no dead bands), use the shared background, and deep link into the app
    /// (widgets.md › Ensure that a widget interaction opens your app at the right location).
    func widgetChrome(_ link: String) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .containerBackground(for: .widget) { WidgetBackground() }
            .widgetURL(URL(string: link))
    }
}

// MARK: - System

struct SystemView: View {
    var entry: SnapshotEntry
    var familyOverride: WidgetFamily? = nil
    @Environment(\.widgetFamily) private var envFamily
    private var family: WidgetFamily { familyOverride ?? envFamily }

    var body: some View {
        let s = entry.snapshot
        Group {
            switch family {
            case .systemSmall: small(s)
            case .systemLarge: large(s)
            default: medium(s)
            }
        }
        .widgetChrome("resourcemonitor://overview")
    }

    private func rings(_ s: WidgetSnapshot, size: CGFloat) -> some View {
        HStack(spacing: 0) {
            WRing(value: s.cpu, color: Palette.cpu, text: Fmt.pct(s.cpu), label: "CPU", size: size).frame(maxWidth: .infinity)
            WRing(value: s.gpu, color: Palette.gpu, text: Fmt.pct(s.gpu), label: "GPU", size: size).frame(maxWidth: .infinity)
            WRing(value: s.memFraction, color: Palette.ram, text: Fmt.pct(s.memFraction), label: "Memory",
                  slice: s.aiFraction, size: size).frame(maxWidth: .infinity)
            if let b = s.battery {
                WRing(value: Double(b.percent) / 100, color: batteryColor(b), text: "\(b.percent)%",
                      label: b.isCharging ? "Charging" : "Battery", size: size).frame(maxWidth: .infinity)
            }
        }
    }

    private func memoryBlock(_ s: WidgetSnapshot, barHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text("Memory").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(Fmt.gib(s.memUsed)) of \(Fmt.gib(s.memTotal))").font(.system(size: 11)).foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            WBar(segments: [(s.aiMemory, Palette.ai), (s.memUsed - s.aiMemory, Palette.ram)], total: s.memTotal, height: barHeight)
            HStack(spacing: 4) {
                Circle().fill(Palette.ai).frame(width: 6, height: 6)
                Text("AI apps \(Fmt.gib(s.aiMemory)) · \(Fmt.pct(s.aiFraction)) of RAM")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.ai).lineLimit(1)
            }
        }
    }

    /// Titled sparkline over the last ~2 minutes; fixed 0–100 % scale with a faint baseline.
    private func history(_ title: String, _ now: String, _ values: [Double], _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(now).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).monospacedDigit()
            }
            WSpark(values: values, color: color)
                .background(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1) }
                .frame(minHeight: 40, maxHeight: .infinity)
            Text("last 2 min").font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func small(_ s: WidgetSnapshot) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                WRing(value: s.cpu, color: Palette.cpu, text: Fmt.pct(s.cpu), label: "CPU", size: 48).frame(maxWidth: .infinity)
                WRing(value: s.memFraction, color: Palette.ram, text: Fmt.pct(s.memFraction), label: "Memory",
                      slice: s.aiFraction, size: 48).frame(maxWidth: .infinity)
            }
            Spacer(minLength: 6)
            HStack(spacing: 0) {
                WRing(value: s.gpu, color: Palette.gpu, text: Fmt.pct(s.gpu), label: "GPU", size: 48).frame(maxWidth: .infinity)
                if let b = s.battery {
                    WRing(value: Double(b.percent) / 100, color: batteryColor(b), text: "\(b.percent)%",
                          label: "Battery", size: 48).frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func medium(_ s: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Header(title: "System", symbol: "gauge.with.dots.needle.50percent", entry: entry)
            Spacer(minLength: 6)
            rings(s, size: 52)
            Spacer(minLength: 6)
            WBar(segments: [(s.aiMemory, Palette.ai), (s.memUsed - s.aiMemory, Palette.ram)], total: s.memTotal, height: 6)
            HStack(spacing: 4) {
                Circle().fill(Palette.ai).frame(width: 6, height: 6)
                Text("AI apps \(Fmt.gib(s.aiMemory))").font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.ai)
                Spacer(minLength: 4)
                Text("\(Fmt.gib(s.memUsed)) of \(Fmt.gib(s.memTotal)) used").font(.system(size: 11)).foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.top, 5)
        }
    }

    private func large(_ s: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Header(title: "System", symbol: "gauge.with.dots.needle.50percent", entry: entry)
            rings(s, size: 64)
            HStack(alignment: .top, spacing: 14) {
                history("CPU", Fmt.pct(s.cpu), s.cpuHistory, Palette.cpu)
                history("Memory", Fmt.pct(s.memFraction), s.memHistory, Palette.ram)
            }
            .frame(maxHeight: .infinity)
            memoryBlock(s, barHeight: 8)
            HStack {
                Label("\(Fmt.bytes(s.diskFree)) free", systemImage: "internaldrive")
                Spacer()
                if let b = s.battery {
                    Label(String(format: "%.0f W · %.0f°C", b.systemLoad, b.temperature), systemImage: "bolt")
                }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Memory

struct MemoryView: View {
    var entry: SnapshotEntry
    var familyOverride: WidgetFamily? = nil
    @Environment(\.widgetFamily) private var envFamily
    private var family: WidgetFamily { familyOverride ?? envFamily }

    var body: some View {
        let s = entry.snapshot
        Group {
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 0) {
                    Header(title: "Memory", symbol: "memorychip", entry: entry)
                    Spacer(minLength: 4)
                    summary(s, big: 30)
                    Spacer(minLength: 4)
                    Text("\(Fmt.gib(s.memUsed)) of \(Fmt.gib(s.memTotal))").font(.system(size: 11)).foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Header(title: "Memory", symbol: "memorychip", entry: entry)
                    Spacer(minLength: 6)
                    HStack(alignment: .top, spacing: 16) {
                        summary(s, big: 30).frame(maxWidth: .infinity, alignment: .leading)
                        appList(s).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .widgetChrome("resourcemonitor://memory")
    }

    private func summary(_ s: WidgetSnapshot, big: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(Fmt.pct(s.memFraction)).font(.system(size: big, weight: .semibold, design: .rounded))
                    .monospacedDigit().contentTransition(.numericText())
                Label(pressureText(s.memPressure), systemImage: pressureSymbol(s.memPressure))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(s.memPressure >= 4 ? .red : s.memPressure >= 2 ? .orange : .secondary)
                    .lineLimit(1)
            }
            WBar(segments: [(s.aiMemory, Palette.ai), (s.memUsed - s.aiMemory, Palette.ram)], total: s.memTotal, height: 10)
            HStack(spacing: 4) {
                Circle().fill(Palette.ai).frame(width: 6, height: 6)
                Text("AI \(Fmt.gib(s.aiMemory))").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.ai)
                Text("· \(Fmt.pct(s.aiFraction)) of RAM").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private func appList(_ s: WidgetSnapshot) -> some View {
        let apps = Array(s.aiApps.prefix(4))
        let top = max(apps.first?.bytes ?? 1, 1)
        return VStack(alignment: .leading, spacing: 6) {
            if apps.isEmpty {
                Text("No AI apps running").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ForEach(apps, id: \.self) { app in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(app.name).font(.system(size: 11)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(Fmt.gib(app.bytes)).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                    }
                    WBar(segments: [(app.bytes, Palette.ai.opacity(0.8))], total: top, height: 3)
                }
            }
        }
    }

    private func pressureText(_ l: Int) -> String { l >= 4 ? "Critical" : l >= 2 ? "Warning" : "Normal" }
    private func pressureSymbol(_ l: Int) -> String {
        l >= 4 ? "exclamationmark.octagon.fill" : l >= 2 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
    }
}

// MARK: - Battery

struct BatteryView: View {
    var entry: SnapshotEntry
    var familyOverride: WidgetFamily? = nil
    @Environment(\.widgetFamily) private var envFamily
    private var family: WidgetFamily { familyOverride ?? envFamily }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Header(title: "Battery", symbol: "battery.75percent", entry: entry)
            if let b = entry.snapshot.battery {
                Spacer(minLength: 6)
                if family == .systemSmall {
                    WRing(value: Double(b.percent) / 100, color: batteryColor(b), text: "\(b.percent)%",
                          label: b.isCharging ? "Charging" : b.state, size: 60)
                        .frame(maxWidth: .infinity)
                } else {
                    HStack(alignment: .center, spacing: 16) {
                        WRing(value: Double(b.percent) / 100, color: batteryColor(b), text: "\(b.percent)%",
                              label: "Battery", size: 64)
                        details(b)
                    }
                }
                Spacer(minLength: 6)
                footer(b)
            } else {
                Spacer()
                Text("No battery").font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .widgetChrome("resourcemonitor://battery")
    }

    private func details(_ b: WidgetSnapshot.Battery) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(b.state).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            if let m = b.minutesRemaining {
                Text(b.isCharging ? "\(Fmt.duration(minutes: m)) until full" : "\(Fmt.duration(minutes: m)) left")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            HStack(spacing: 5) {
                Label(String(format: "%.0f W", b.adapterIn), systemImage: "powerplug")
                Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold))
                Label(String(format: "%.0f W", b.systemLoad), systemImage: "laptopcomputer")
            }
            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            Text(String(format: "Battery %@%.1f W", b.batteryPower >= 0 ? "+" : "−", abs(b.batteryPower)))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(b.batteryPower >= 0 ? .green : .orange)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func footer(_ b: WidgetSnapshot.Battery) -> some View {
        HStack(spacing: 0) {
            Label(Fmt.pct(b.health), systemImage: "heart.fill").frame(maxWidth: .infinity, alignment: .leading)
            Label("\(b.cycles)", systemImage: "arrow.triangle.2.circlepath").frame(maxWidth: .infinity, alignment: family == .systemSmall ? .center : .leading)
            if b.temperature > 0 {
                Label(String(format: "%.0f°", b.temperature), systemImage: "thermometer.medium")
                    .frame(maxWidth: .infinity, alignment: family == .systemSmall ? .trailing : .leading)
            }
        }
        .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
        .labelStyle(TightLabel())
    }
}

/// Icon + title with a tight 3 pt gap, so three stats fit on one line in a small widget.
private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon; configuration.title }
    }
}
