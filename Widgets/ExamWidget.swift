import WidgetKit
import SwiftUI

// MARK: - Timeline

struct ExamEntry: TimelineEntry {
    let date: Date          // the "now" this entry represents
    let exams: [Exam]
}

/// The ticking h:m:s is drawn by the system (`Text(timerInterval:)`), so it stays live without
/// spending reload budget. Entries are only added where the layout must change: at each day
/// boundary (the big "N days" figure drops by one) and at every exam start and end (the
/// countdown moves on to the next exam; the list flips to In progress / Done).
struct ExamProvider: TimelineProvider {
    func placeholder(in context: Context) -> ExamEntry {
        ExamEntry(date: .now, exams: WidgetSnapshot.preview.exams ?? [])
    }

    func getSnapshot(in context: Context, completion: @escaping (ExamEntry) -> Void) {
        let exams = context.isPreview ? (WidgetSnapshot.preview.exams ?? []) : (WidgetSnapshot.load()?.exams ?? WidgetSnapshot.preview.exams ?? [])
        completion(ExamEntry(date: .now, exams: exams))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ExamEntry>) -> Void) {
        let now = Date.now
        let exams = WidgetSnapshot.load()?.exams ?? []
        let dates = Self.transitions(exams, after: now)
        let entries = [ExamEntry(date: now, exams: exams)] + dates.map { ExamEntry(date: $0, exams: exams) }
        // Reload after the last planned entry, but at least hourly so edits to exams.json show up.
        let reload = min(dates.last ?? now.addingTimeInterval(3600), now.addingTimeInterval(3600))
        completion(Timeline(entries: entries, policy: .after(reload)))
    }

    /// Exam starts/ends plus the day boundaries before the next exam, capped to keep the timeline small.
    static func transitions(_ exams: [Exam], after now: Date) -> [Date] {
        var dates = exams.flatMap { [$0.start, $0.end] }.filter { $0 > now }
        if let next = ExamSchedule.next(exams, now: now) {
            let days = ExamSchedule.daysLeft(until: next.start, now: now)
            dates += (0..<min(days, 3)).map { next.start.addingTimeInterval(-Double(days - $0) * 86_400) }.filter { $0 > now }
        }
        return Array(Set(dates)).sorted().prefix(12).map { $0 }
    }
}

struct ExamWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Exams", provider: ExamProvider()) { ExamView(entry: $0) }
            .configurationDisplayName("Exam countdown")
            .description("Time left until your next exam.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Helpers

private func urgencyColor(_ u: ExamSchedule.Urgency) -> Color {
    switch u {
    case .normal: return .primary
    case .soon: return .orange
    case .imminent: return .red
    }
}

/// Text that goes with the colour, so meaning never relies on colour alone (widgets.md).
private func urgencyLabel(_ exam: Exam, now: Date) -> String? {
    switch ExamSchedule.urgency(until: exam.start, now: now) {
    case .normal: return nil
    case .soon: return "This week"
    case .imminent:
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = ExamSchedule.timeZone
        return cal.isDate(exam.start, inSameDayAs: now) ? "Today" : "Tomorrow"
    }
}

/// Live h:mm:ss of the part of the countdown below one day; the whole days are shown separately.
private struct LiveRemainder: View {
    let exam: Exam
    let now: Date
    var size: CGFloat = 13
    var body: some View {
        let days = ExamSchedule.daysLeft(until: exam.start, now: now)
        let mark = exam.start.addingTimeInterval(-Double(days) * 86_400)
        if days > 0 {   // under a day, the big figure already is the live timer
            Text(timerInterval: now...max(now, mark), countsDown: true)
                .font(.system(size: size, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }
}

private struct BigDays: View {
    let exam: Exam
    let now: Date
    var size: CGFloat = 40
    var body: some View {
        let days = ExamSchedule.daysLeft(until: exam.start, now: now)
        let color = urgencyColor(ExamSchedule.urgency(until: exam.start, now: now))
        if days == 0 {
            // Less than a day: show the live h:mm:ss itself, large.
            Text(timerInterval: now...max(now, exam.start), countsDown: true)
                .font(.system(size: size * 0.72, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.6)
                .widgetAccentable()
                .accessibilityLabel("Under a day until \(exam.code)")
        } else {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(days)")
                .font(.system(size: size, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .contentTransition(.numericText())
                .widgetAccentable()
            Text(days == 1 ? "day" : "days")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color.opacity(0.85))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(days) \(days == 1 ? "day" : "days") until \(exam.code)")
        }
    }
}

private struct UrgencyTag: View {
    let exam: Exam
    let now: Date
    var body: some View {
        if let text = urgencyLabel(exam, now: now) {
            let color = urgencyColor(ExamSchedule.urgency(until: exam.start, now: now))
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(Capsule().fill(color.opacity(0.15)))
        }
    }
}

private struct EmptyExams: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark.seal").font(.system(size: 22)).foregroundStyle(.secondary)
            Text("No upcoming exams").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - View

struct ExamView: View {
    var entry: ExamEntry
    var familyOverride: WidgetFamily? = nil
    @Environment(\.widgetFamily) private var envFamily
    private var family: WidgetFamily { familyOverride ?? envFamily }

    var body: some View {
        let now = entry.date
        let next = ExamSchedule.next(entry.exams, now: now)
        Group {
            if family == .systemSmall {
                if let next { small(next, now) } else { EmptyExams() }
            } else {
                HStack(alignment: .top, spacing: 14) {
                    Group {
                        if let next { countdown(next, now) } else { EmptyExams() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    list(now)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .widgetChrome("resourcemonitor://exams")
    }

    private func header(_ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "graduationcap.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Text(text).font(.system(size: 12, weight: .semibold))
        }
    }

    private func small(_ exam: Exam, _ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                header("Next exam")
                Spacer(minLength: 0)
            }
            Spacer(minLength: 4)
            Text(exam.code).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            BigDays(exam: exam, now: now)
            HStack(spacing: 6) {
                LiveRemainder(exam: exam, now: now)
                UrgencyTag(exam: exam, now: now)
            }
            Spacer(minLength: 4)
            Text(ExamSchedule.londonDateText(exam.start))
                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func countdown(_ exam: Exam, _ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header("Next exam")
            Spacer(minLength: 4)
            Text(exam.code).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Text(exam.title).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            BigDays(exam: exam, now: now, size: 36)
            HStack(spacing: 6) {
                LiveRemainder(exam: exam, now: now)
                UrgencyTag(exam: exam, now: now)
            }
            Spacer(minLength: 4)
            Text(ExamSchedule.londonDateText(exam.start))
                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func list(_ now: Date) -> some View {
        let exams = ExamSchedule.sorted(entry.exams)
        return VStack(alignment: .leading, spacing: 7) {
            Text("All exams").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            ForEach(exams.prefix(5)) { exam in
                let status = ExamSchedule.status(of: exam, now: now)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(exam.code).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text(shortDate(exam.start)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text(statusText(exam, status, now))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(status == .upcoming ? urgencyColor(ExamSchedule.urgency(until: exam.start, now: now)) : .secondary)
                }
                .opacity(status == .done ? 0.45 : 1)
            }
            if exams.isEmpty {
                Text("Edit exams.json in the app").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    /// "14 Jan, 14:00" in Europe/London — fits the narrow list column.
    private func shortDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = ExamSchedule.timeZone
        f.dateFormat = "d MMM, HH:mm"
        return f.string(from: date)
    }

    private func statusText(_ exam: Exam, _ status: ExamSchedule.Status, _ now: Date) -> String {
        switch status {
        case .done: return "Done"
        case .inProgress: return "In progress"
        case .upcoming:
            let d = ExamSchedule.daysLeft(until: exam.start, now: now)
            return d == 0 ? "Today" : "\(d) \(d == 1 ? "day" : "days")"
        }
    }
}
