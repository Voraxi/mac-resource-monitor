import WidgetKit
import SwiftUI
import AppIntents

// MARK: - Configuration (right-click the widget › Edit to change)

enum AIService: String, AppEnum {
    case claude, chatgpt, both

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "AI"
    static var caseDisplayRepresentations: [AIService: DisplayRepresentation] = [
        .claude: "Claude only",
        .chatgpt: "ChatGPT only",
        .both: "Claude and ChatGPT",
    ]
}

struct AIWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "AI usage"
    static var description = IntentDescription("Pick which AI the widget shows.")

    @Parameter(title: "Show", default: .both)
    var service: AIService
}

struct AIEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let isStale: Bool
    let service: AIService
}

struct AIProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> AIEntry {
        AIEntry(date: .now, snapshot: .preview, isStale: false, service: .both)
    }

    func snapshot(for configuration: AIWidgetIntent, in context: Context) async -> AIEntry {
        let snap = context.isPreview ? .preview : (WidgetSnapshot.load() ?? .preview)
        return AIEntry(date: .now, snapshot: snap, isStale: false, service: configuration.service)
    }

    func timeline(for configuration: AIWidgetIntent, in context: Context) async -> Timeline<AIEntry> {
        let snap = WidgetSnapshot.load()
        let entry = AIEntry(date: .now, snapshot: snap ?? .preview,
                            isStale: snap.map { Date().timeIntervalSince($0.date) > 600 } ?? true,
                            service: configuration.service)
        return Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(5 * 60)))
    }
}

struct AIUsageWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "AIUsage", intent: AIWidgetIntent.self, provider: AIProvider()) { AIWidgetView(entry: $0) }
            .configurationDisplayName("AI usage")
            .description("Model, effort, tokens and 5-hour / 7-day limits left. Right-click › Edit to show Claude only.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - Model for one service

private struct ServiceData {
    let name: String
    let color: Color
    let info: WidgetSnapshot.AIDetail?
    let limits: WidgetSnapshot.Limits

    static func claude(_ s: WidgetSnapshot) -> ServiceData {
        ServiceData(name: "Claude", color: Palette.claude, info: s.claudeInfo, limits: s.claude)
    }
    static func chatgpt(_ s: WidgetSnapshot) -> ServiceData {
        ServiceData(name: "ChatGPT", color: Palette.chatgpt, info: s.chatgptInfo, limits: s.chatgpt)
    }

    /// ChatGPT's model comes from Codex's logs, not ChatGPT chats, so say so.
    var model: String {
        guard let m = info?.model else { return "—" }
        return name == "ChatGPT" ? "Codex · \(m)" : m
    }
    /// "High effort · Fast" style line.
    var settingsLine: String {
        var parts: [String] = []
        if let e = info?.effort { parts.append("\(e) effort") }
        if let sp = info?.speed, sp != "Standard" { parts.append(sp) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }
    var whereLine: String? {
        let parts = [info?.source, info?.mode].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    var isActive: Bool { (info?.activeSessions ?? 0) > 0 }
}

// MARK: - Root view

struct AIWidgetView: View {
    var entry: AIEntry
    var familyOverride: WidgetFamily? = nil
    @Environment(\.widgetFamily) private var envFamily
    private var family: WidgetFamily { familyOverride ?? envFamily }

    var body: some View {
        let s = entry.snapshot
        Group {
            switch entry.service {
            case .claude: SingleService(data: .claude(s), family: family, entry: entry)
            case .chatgpt: SingleService(data: .chatgpt(s), family: family, entry: entry)
            case .both: BothServices(claude: .claude(s), chatgpt: .chatgpt(s), family: family, entry: entry)
            }
        }
        .widgetChrome(entry.service == .chatgpt ? "resourcemonitor://chatgpt" : "resourcemonitor://claude")
    }
}

// MARK: - One service

private struct SingleService: View {
    let data: ServiceData
    let family: WidgetFamily
    let entry: AIEntry

    var body: some View {
        switch family {
        case .systemSmall: small
        case .systemLarge: large
        default: medium
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            TitleRow(data: data, entry: entry, showTime: false)
            Text(data.model).font(.system(size: 17, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
            Text(data.settingsLine).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            if data.limits.hasData {
                HStack(spacing: 10) {
                    LeftRing(label: "5-hour", left: data.limits.fiveHourLeft, color: data.color, size: 44)
                    LeftRing(label: "7-day", left: data.limits.weeklyLeft, color: data.color, size: 44)
                }
                .frame(maxWidth: .infinity)
            } else {
                TokensBlock(info: data.info, compact: true)
            }
        }
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 0) {
            TitleRow(data: data, entry: entry, showTime: true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(data.model).font(.system(size: 22, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
                Text(data.settingsLine).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.top, 4)
            HStack(spacing: 8) {
                if let w = data.whereLine { Text(w).lineLimit(1) }
                Spacer(minLength: 4)
                if let info = data.info {
                    Text("Today \(Fmt.tokens(info.todayTokens))").monospacedDigit()
                }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
            .padding(.top, 2)
            Spacer(minLength: 6)
            if data.limits.hasData {
                HStack(alignment: .top, spacing: 14) {
                    LimitColumn(label: "5-hour", left: data.limits.fiveHourLeft, reset: data.limits.fiveHourReset, color: data.color)
                    LimitColumn(label: "7-day", left: data.limits.weeklyLeft, reset: data.limits.weeklyReset, color: data.color)
                }
            } else {
                StatusNote(text: data.limits.status)
            }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            TitleRow(data: data, entry: entry, showTime: true)
            HStack(alignment: .firstTextBaseline) {
                Text(data.model).font(.system(size: 24, weight: .semibold, design: .rounded)).lineLimit(1)
                Spacer()
                if let plan = data.info?.plan { Text(plan.capitalized).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary) }
            }
            Chips(data: data)
            if let w = data.whereLine {
                Label(w, systemImage: "macwindow").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if data.limits.hasData {
                VStack(spacing: 8) {
                    LimitBar(label: "5-hour", left: data.limits.fiveHourLeft, reset: data.limits.fiveHourReset, color: data.color)
                    LimitBar(label: "7-day", left: data.limits.weeklyLeft, reset: data.limits.weeklyReset, color: data.color)
                }
            } else {
                StatusNote(text: data.limits.status)
            }
            TokensBlock(info: data.info, compact: false)
            if let daily = data.info?.daily, daily.count == 7 {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tokens, last 7 days").font(.system(size: 11)).foregroundStyle(.secondary)
                    DayBars(values: daily, color: data.color).frame(minHeight: 44, maxHeight: .infinity)
                }
            } else {
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Both services

private struct BothServices: View {
    let claude: ServiceData
    let chatgpt: ServiceData
    let family: WidgetFamily
    let entry: AIEntry

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 10) {
            HStack {
                Label("AI usage", systemImage: "sparkles").font(.system(size: 12, weight: .semibold))
                Spacer()
                StaleOrTime(entry: entry)
            }
            if family == .systemSmall {
                Spacer(minLength: 0)
                CompactService(data: claude)
                Spacer(minLength: 0)
                CompactService(data: chatgpt)
            } else if family == .systemLarge {
                ServiceCard(data: claude, rich: true)
                Divider().opacity(0.4)
                ServiceCard(data: chatgpt, rich: true)
            } else {
                HStack(alignment: .top, spacing: 14) {
                    ServiceCard(data: claude, rich: false)
                    ServiceCard(data: chatgpt, rich: false)
                }
            }
            if family != .systemSmall { Spacer(minLength: 0) }
        }
    }
}

private struct CompactService: View {
    let data: ServiceData
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Circle().fill(data.color).frame(width: 6, height: 6)
                Text(data.model).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if let e = data.info?.effort { Text(e).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            if let left = data.limits.fiveHourLeft {
                WBarLite(value: left / 100, color: limitTint(left, data.color))
                if let week = data.limits.weeklyLeft {
                    WBarLite(value: week / 100, color: limitTint(week, data.color).opacity(0.6))
                }
                Text("5h \(Int(left.rounded()))% · 7d \(data.limits.weeklyLeft.map { "\(Int($0.rounded()))%" } ?? "—") left")
                    .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
            } else {
                Text("\(Fmt.tokens(data.info?.todayTokens ?? 0)) tokens today").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct ServiceCard: View {
    let data: ServiceData
    let rich: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Circle().fill(data.color).frame(width: 7, height: 7)
                Text(data.name).font(.system(size: 12, weight: .semibold))
                if data.isActive { ActiveDot() }
            }
            Text(data.model).font(.system(size: rich ? 17 : 14, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
            Text(data.settingsLine).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            if data.limits.hasData {
                LimitBar(label: "5-hour", left: data.limits.fiveHourLeft, reset: rich ? data.limits.fiveHourReset : nil, color: data.color)
                LimitBar(label: "7-day", left: data.limits.weeklyLeft, reset: rich ? data.limits.weeklyReset : nil, color: data.color)
            } else {
                StatusNote(text: data.limits.status)
            }
            if rich { TokensBlock(info: data.info, compact: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Pieces

private func limitTint(_ left: Double, _ brand: Color) -> Color { left <= 10 ? .red : left <= 30 ? .orange : brand }

private struct TitleRow: View {
    let data: ServiceData
    let entry: AIEntry
    let showTime: Bool
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(data.color).frame(width: 7, height: 7)
            Text(data.name).font(.system(size: 12, weight: .semibold))
            if data.isActive { ActiveDot() }
            Spacer(minLength: 0)
            if showTime { StaleOrTime(entry: entry) }
        }
    }
}

private struct StaleOrTime: View {
    let entry: AIEntry
    var body: some View {
        if entry.isStale {
            Text("Open app").font(.system(size: 11)).foregroundStyle(.orange)
        } else {
            Text(entry.snapshot.date, style: .relative).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// Green "live" marker when a session wrote to its log in the last 10 minutes.
private struct ActiveDot: View {
    var body: some View {
        HStack(spacing: 3) {
            Circle().fill(.green).frame(width: 5, height: 5)
            Text("active").font(.system(size: 11, weight: .medium)).foregroundStyle(.green)
        }
        .accessibilityLabel("Active now")
    }
}

private struct Chips: View {
    let data: ServiceData
    var body: some View {
        HStack(spacing: 5) {
            if let e = data.info?.effort { chip("\(e) effort", symbol: "brain") }
            if let sp = data.info?.speed { chip(sp, symbol: sp == "Fast" ? "hare" : "tortoise") }
            if let n = data.info?.activeSessions, n > 1 { chip("\(n) sessions", symbol: "square.stack") }
        }
    }
    private func chip(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Color.primary.opacity(0.08)))
            .lineLimit(1)
    }
}

private struct TokensBlock: View {
    let info: WidgetSnapshot.AIDetail?
    let compact: Bool
    var body: some View {
        if let info {
            if compact {
                HStack(spacing: 10) {
                    stat("Today", Fmt.tokens(info.todayTokens))
                    if info.sessionTokens > 0 { stat("Session", Fmt.tokens(info.sessionTokens)) }
                    else { stat("Output", Fmt.tokens(info.todayOutput)) }
                }
            } else {
                HStack(spacing: 14) {
                    stat("Today", Fmt.tokens(info.todayTokens))
                    stat("Output", Fmt.tokens(info.todayOutput))
                    stat("7 days", Fmt.tokens(info.weekTokens))
                    if let end = info.sessionEnds, end > .now {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Session resets").font(.system(size: 11)).foregroundStyle(.secondary)
                            Text(end, style: .relative).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                        }
                    }
                }
            }
        }
    }
    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
        }
    }
}

private struct LeftRing: View {
    let label: String
    let left: Double?
    let color: Color
    var size: CGFloat = 50
    var reset: Date? = nil
    var body: some View {
        let v = left ?? 0
        VStack(spacing: 2) {
            ZStack {
                Circle().stroke(color.opacity(0.2), lineWidth: size * 0.12)
                Circle().trim(from: 0, to: max(0.002, min(1, v / 100)))
                    .stroke(limitTint(v, color), style: StrokeStyle(lineWidth: size * 0.12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(left == nil ? "—" : "\(Int(v.rounded()))%")
                    .font(.system(size: size * 0.26, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                    .minimumScaleFactor(0.6)
            }
            .frame(width: size, height: size)
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            if let reset, reset > .now {
                Text(reset, style: .relative).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    .frame(maxWidth: size + 30)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) limit")
        .accessibilityValue(left == nil ? "unavailable" : "\(Int(v.rounded())) percent left")
    }
}

private struct LimitBar: View {
    let label: String
    let left: Double?
    let reset: Date?
    let color: Color
    var body: some View {
        let v = left ?? 0
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
                if let reset, reset > .now {
                    (Text("· resets ") + Text(reset, style: .relative)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(left == nil ? "—" : "\(Int(v.rounded()))% left")
                    .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(limitTint(v, color)).contentTransition(.numericText())
            }
            WBarLite(value: v / 100, color: limitTint(v, color))
        }
    }
}

/// Label + "% left" + bar + reset time, for side-by-side limits in the medium widget.
private struct LimitColumn: View {
    let label: String
    let left: Double?
    let reset: Date?
    let color: Color
    var body: some View {
        let v = left ?? 0
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(left == nil ? "—" : "\(Int(v.rounded()))% left")
                    .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(limitTint(v, color)).contentTransition(.numericText())
            }
            WBarLite(value: v / 100, color: limitTint(v, color))
            if let reset, reset > .now {
                (Text("resets in ") + Text(reset, style: .relative)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            } else {
                Text(" ").font(.system(size: 11))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) limit")
        .accessibilityValue(left == nil ? "unavailable" : "\(Int(v.rounded())) percent left")
    }
}

private struct WBarLite: View {
    let value: Double
    let color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.18))
                Capsule().fill(color).frame(width: max(4, g.size.width * CGFloat(min(max(value, 0), 1))))
            }
        }
        .frame(height: 5)
    }
}

private struct StatusNote: View {
    let text: String?
    var body: some View {
        Text(text ?? "Limits not connected")
            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DayBars: View {
    let values: [Double]
    let color: Color
    var body: some View {
        let m = max(values.max() ?? 0, 1)
        let cal = Calendar.current
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                VStack(spacing: 2) {
                    GeometryReader { g in
                        VStack {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(color.opacity(i == values.count - 1 ? 1 : 0.55))
                                .frame(height: max(2, g.size.height * CGFloat(v / m)))
                        }
                    }
                    let day = cal.date(byAdding: .day, value: i - (values.count - 1), to: .now) ?? .now
                    Text(day, format: .dateTime.weekday(.narrow)).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }
}
