import SwiftUI

// Exam countdown UI. Data and maths live in Shared/Exams.swift; times display in Europe/London.

private extension ExamSchedule.Urgency {
    var color: Color {
        switch self {
        case .normal: return .primary
        case .soon: return .orange
        case .imminent: return .red
        }
    }
}

/// Words that carry the same meaning as the colour cue (HIG: never colour alone).
private func urgencyText(until date: Date, now: Date) -> String {
    let p = ExamSchedule.parts(until: date, now: now)
    switch ExamSchedule.urgency(until: date, now: now) {
    case .imminent: return p.hours < 1 && p.days == 0 ? "Starting soon" : "Within 24 hours"
    case .soon: return p.days <= 1 ? "Tomorrow" : "This week"
    case .normal: return "\(p.days) days to go"
    }
}

/// Live D·H·M·S countdown to the next exam. Only the digits tick, via one 1-second
/// TimelineView that runs only while the view is on screen.
struct ExamCountdown: View {
    @EnvironmentObject var m: Monitor
    var large = false
    /// Fixed "now" for previews/tests; nil = ExamClock.now (which honours RM_FAKE_NOW).
    var fixedNow: Date? = nil

    var body: some View {
        let now = fixedNow ?? ExamClock.now
        if let exam = ExamSchedule.next(m.exams, now: now) {
            VStack(alignment: .leading, spacing: large ? 10 : 8) {
                if let fixedNow {
                    Digits(target: exam.start, now: fixedNow, large: large)
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Digits(target: exam.start, now: ExamClock.now, large: large)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(exam.code).font(large ? .headline : .rmValue)
                        Text(exam.title).font(large ? .body : .rmLabel).secondaryText().lineLimit(1)
                    }
                    Label("\(ExamSchedule.londonDateText(exam.start)) · \(exam.durationMin / 60)h\(exam.durationMin % 60 > 0 ? " \(exam.durationMin % 60)m" : "")",
                          systemImage: "calendar")
                        .font(large ? .callout : .rmLabel).secondaryText()
                    Label(exam.venue, systemImage: "mappin.and.ellipse")
                        .font(large ? .callout : .rmLabel).secondaryText().lineLimit(2)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Label("No upcoming exams", systemImage: "checkmark.seal")
                    .font(large ? .headline : .rmValue)
                Text("Add exams to exams.json to start a countdown.")
                    .font(.rmLabel).secondaryText()
            }
        }
    }
}

private struct Digits: View {
    let target: Date
    let now: Date
    let large: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let p = ExamSchedule.parts(until: target, now: now)
        let urgency = ExamSchedule.urgency(until: target, now: now)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: large ? 14 : 10) {
                unit(p.days, "d", width: large ? 64 : 40)
                unit(p.hours, "h", width: large ? 46 : 28)
                unit(p.minutes, "m", width: large ? 46 : 28)
                unit(p.seconds, "s", width: large ? 46 : 28)
            }
            .foregroundStyle(urgency.color)
            Label(urgencyText(until: target, now: now),
                  systemImage: urgency == .normal ? "hourglass" : "exclamationmark.circle.fill")
                .font(.rmLabel)
                .foregroundStyle(urgency == .normal ? Color.secondary : urgency.color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time until exam")
        .accessibilityValue("\(p.days) days, \(p.hours) hours, \(p.minutes) minutes")
    }

    private func unit(_ value: Int, _ suffix: String, width: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(String(format: suffix == "d" ? "%d" : "%02d", value))
                .font(.system(size: large ? 40 : 26, weight: .semibold, design: .rounded))
                .monospacedDigit()
                // Only days/hours roll. Seconds and minutes change constantly, and the numericText
                // transition blurs on the CPU, so animating them every second cost ~40% CPU
                // (HIG motion.md: avoid motion on things that happen frequently).
                .contentTransition(reduceMotion || suffix == "s" || suffix == "m" ? .identity : .numericText(countsDown: true))
                .animation(reduceMotion || suffix == "s" || suffix == "m" ? nil : .snappy(duration: 0.25), value: value)
                .frame(minWidth: width, alignment: .trailing)
            Text(suffix).font(.system(size: large ? 15 : 12, weight: .medium)).foregroundStyle(.secondary)
        }
    }
}

/// Every exam with days left. Re-renders once a minute; nothing here needs per-second updates.
struct ExamList: View {
    @EnvironmentObject var m: Monitor
    var fixedNow: Date? = nil

    var body: some View {
        if let fixedNow {
            rows(now: fixedNow)
        } else {
            TimelineView(.periodic(from: .now, by: 60)) { _ in rows(now: ExamClock.now) }
        }
    }

    private func rows(now: Date) -> some View {
        VStack(spacing: 6) {
            ForEach(ExamSchedule.sorted(m.exams)) { exam in
                let status = ExamSchedule.status(of: exam, now: now)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(exam.code).font(.system(size: 12, weight: .semibold))
                            Text(exam.title).font(.rmLabel).secondaryText().lineLimit(1)
                        }
                        Text(ExamSchedule.londonDateText(exam.start)).font(.rmCaption).secondaryText()
                    }
                    Spacer(minLength: 6)
                    trailing(exam, status: status, now: now)
                }
                .opacity(status == .done ? 0.5 : 1)
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func trailing(_ exam: Exam, status: ExamSchedule.Status, now: Date) -> some View {
        switch status {
        case .done:
            Label("Done", systemImage: "checkmark.circle").font(.rmLabel).foregroundStyle(.secondary)
        case .inProgress:
            Label("In progress", systemImage: "pencil.and.outline").font(.rmLabel).foregroundStyle(.red)
        case .upcoming:
            let days = ExamSchedule.daysLeft(until: exam.start, now: now)
            let urgency = ExamSchedule.urgency(until: exam.start, now: now)
            let hours = ExamSchedule.parts(until: exam.start, now: now).hours
            Text(days == 0 ? (hours == 0 ? "< 1 hour" : "\(hours)h") : days == 1 ? "1 day" : "\(days) days")
                .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(urgency == .normal ? Color.primary : urgency.color)
        }
    }
}

/// "Edit exams…" plus any problem reading the file.
struct ExamEditRow: View {
    @EnvironmentObject var m: Monitor
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let err = m.examsError {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.rmLabel).foregroundStyle(.orange).lineLimit(3)
            }
            HStack {
                Button("Edit exams…") { m.editExams() }
                    .controlSize(.small)
                    .help("Opens exams.json. Changes are picked up automatically when you save.")
                Spacer()
                Text("Times in UK time").font(.rmCaption).secondaryText()
            }
        }
    }
}

/// Panel card: countdown, list, edit.
struct ExamCard: View {
    var body: some View {
        Card(title: "Exams", icon: "graduationcap", tint: .indigo) {
            ExamCountdown()
            Divider().opacity(0.4)
            ExamList()
            ExamEditRow()
        }
    }
}

/// Window page.
struct ExamsPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Exams").font(.title2.weight(.semibold))
                Text("Countdown to your next exam. Times are UK time (Europe/London).")
                    .font(.body).foregroundStyle(.secondary)
            }
            ExamPanel { ExamCountdown(large: true) }
            ExamPanel {
                VStack(alignment: .leading, spacing: 10) {
                    Text("All exams").font(.headline)
                    ExamList()
                }
            }
            ExamEditRow()
        }
    }
}

private struct ExamPanel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }
}
