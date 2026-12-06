import SwiftUI

// MARK: - Helpers

private enum AIFmt {
    static func weekdayLabels() -> [String] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let symbols = cal.veryShortWeekdaySymbols
        return (0..<7).map { i in
            let d = cal.date(byAdding: .day, value: i - 6, to: today) ?? today
            return symbols[cal.component(.weekday, from: d) - 1]
        }
    }

    static func windowLabel(_ minutes: Int) -> String {
        switch minutes {
        case 300: return "5-hour limit"
        case 10080: return "Weekly limit"
        case let m where m > 0 && m % 60 == 0: return "\(m / 60)h limit"
        case let m where m > 0: return "\(m)m limit"
        default: return "Limit"
        }
    }

    static func shortWindow(_ minutes: Int) -> String {
        switch minutes {
        case 10080: return "wk"
        case let m where m >= 60: return "\(m / 60)h"
        default: return "\(minutes)m"
        }
    }

    static func countdown(to date: Date?) -> String? {
        guard let date else { return nil }
        let s = date.timeIntervalSinceNow
        guard s > 0 else { return "reset" }
        let m = Int(s) / 60
        if m >= 1440 { return "resets in \(m / 1440)d \(m % 1440 / 60)h" }
        return "resets in \(m / 60)h \(m % 60)m"
    }

    static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter(); f.unitsStyle = .abbreviated; return f
    }()
    static func ago(_ d: Date) -> String { relative.localizedString(for: d, relativeTo: Date()) }
}

// MARK: - Panel section

struct AIUsageSection: View {
    @EnvironmentObject var m: Monitor

    var body: some View {
        VStack(spacing: 10) {
            Card(title: "Claude Code", icon: "sparkle", tint: Palette.claude,
                 trailing: m.claude.lastActivity.map { "active " + AIFmt.ago($0) }) {
                if m.claude.available {
                    UsageBody(u: m.claude, color: Palette.claude) {
                        claudeBlock
                    }
                } else {
                    missing
                }
            }
            Card(title: "ChatGPT · Codex", icon: "bubble.left.and.text.bubble.right", tint: Palette.chatgpt,
                 trailing: m.codex.plan?.capitalized) {
                if m.codex.available {
                    UsageBody(u: m.codex, color: Palette.chatgpt) {
                        codexLimits
                    }
                } else {
                    missing
                }
            }
            Text("Read from local Claude Code / Codex logs. Claude plan limit % isn't stored locally.")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var missing: some View {
        Text("No local logs found (~/.claude or ~/.codex)")
            .font(.system(size: 11)).foregroundStyle(.secondary)
    }

    @ViewBuilder private var claudeBlock: some View {
        HStack(spacing: 8) {
            Image(systemName: "clock").font(.system(size: 11)).foregroundStyle(Palette.claude)
            if let ends = m.claude.blockEnds {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Current 5-hour session").font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
                    Text("\(Fmt.tokens(m.claude.blockTokens)) tokens")
                        .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                }
                Spacer()
                Text(AIFmt.countdown(to: ends) ?? "")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary).monospacedDigit()
            } else {
                Text("No active session").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.claude.opacity(0.08)))
    }

    @ViewBuilder private var codexLimits: some View {
        let windows = [m.codex.primary, m.codex.secondary].compactMap { $0 }
        if windows.isEmpty {
            Text("No plan limit data yet").font(.system(size: 11)).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 16) {
                    ForEach(Array(windows.enumerated()), id: \.offset) { _, w in
                        HStack(spacing: 8) {
                            Ring(value: w.usedPercent / 100, color: limitColor(w.usedPercent),
                                 title: "", text: "\(Int(w.usedPercent.rounded()))%", size: 40)
                                .frame(height: 44)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(AIFmt.windowLabel(w.windowMinutes)).font(.system(size: 10.5, weight: .semibold))
                                Text(AIFmt.countdown(to: w.resetsAt) ?? "—")
                                    .font(.system(size: 9.5)).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                if let asOf = m.codex.rateLimitsAsOf {
                    Text("as of \(AIFmt.ago(asOf)) · updates when Codex runs")
                        .font(.system(size: 9.5)).foregroundStyle(.tertiary)
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.chatgpt.opacity(0.08)))
        }
    }

    private func limitColor(_ pct: Double) -> Color {
        pct >= 90 ? .red : pct >= 70 ? .orange : Palette.chatgpt
    }
}

/// Shared token stats + charts for one provider; `extra` goes between headline stats and charts.
private struct UsageBody<Extra: View>: View {
    var u: AIUsage
    var color: Color
    @ViewBuilder var extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Fmt.tokens(u.today))
                        .font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(color)
                    Text("tokens today").font(.system(size: 9.5)).foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 14) {
                    Stat(label: "Output today", value: Fmt.tokens(u.todayOutput))
                    Stat(label: "Last 7 days", value: Fmt.tokens(u.week))
                }
                .frame(width: 150)
            }

            extra

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Last 7 days").font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
                    BarChart(values: u.daily, color: color, labels: AIFmt.weekdayLabels())
                        .frame(height: 54)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Today by hour").font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
                    BarChart(values: u.hourly, color: color, highlightLast: false)
                        .frame(height: 40)
                    HStack {
                        Text("0").font(.system(size: 8)); Spacer()
                        Text("12").font(.system(size: 8)); Spacer()
                        Text("23").font(.system(size: 8))
                    }
                    .foregroundStyle(.tertiary)
                }
            }

            if !u.topModels.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Models today").font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
                    let top = max(u.topModels.first?.1 ?? 1, 1)
                    ForEach(Array(u.topModels.enumerated()), id: \.offset) { _, item in
                        HStack(spacing: 8) {
                            Text(item.0).font(.system(size: 10.5)).lineLimit(1)
                                .frame(width: 110, alignment: .leading)
                            Meter(value: item.1 / top, color: color, height: 5)
                            Text(Fmt.tokens(item.1)).font(.system(size: 10, weight: .semibold)).monospacedDigit()
                                .frame(width: 46, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Desktop widget row

struct AIWidgetRow: View {
    @EnvironmentObject var m: Monitor

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            half(name: "Claude", u: m.claude, color: Palette.claude) {
                if let ends = m.claude.blockEnds {
                    Text("session \(Fmt.tokens(m.claude.blockTokens)) · \(shortCountdown(ends))")
                        .font(.system(size: 9)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
            }
            half(name: "ChatGPT", u: m.codex, color: Palette.chatgpt) {
                if let p = m.codex.primary {
                    HStack(spacing: 5) {
                        Meter(value: p.usedPercent / 100, color: Palette.chatgpt, height: 4)
                        Text("\(AIFmt.shortWindow(p.windowMinutes)) \(Int(p.usedPercent.rounded()))%")
                            .font(.system(size: 9, weight: .semibold)).monospacedDigit().fixedSize()
                    }
                }
            }
        }
    }

    private func shortCountdown(_ d: Date) -> String {
        let m = max(0, Int(d.timeIntervalSinceNow) / 60)
        return "\(m / 60)h\(m % 60)m left"
    }

    private func half<Extra: View>(name: String, u: AIUsage, color: Color, @ViewBuilder extra: () -> Extra) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(name).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(u.available ? Fmt.tokens(u.today) : "—")
                    .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            BarChart(values: u.daily, color: color).frame(height: 22)
            extra()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
