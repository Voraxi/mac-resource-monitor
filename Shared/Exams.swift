import Foundation

/// One exam, as stored in exams.json. `start` is ISO 8601 with an offset
/// (e.g. "2027-01-14T14:00:00+00:00"); all display uses Europe/London.
struct Exam: Codable, Hashable, Identifiable {
    var code: String
    var title: String
    var start: Date
    var durationMin: Int
    var venue: String

    var id: String { code + "@" + String(start.timeIntervalSince1970) }
    var end: Date { start.addingTimeInterval(TimeInterval(durationMin * 60)) }
}

/// Countdown maths, kept free of UI so it can be tested with a fake "now".
enum ExamSchedule {
    static let timeZone = TimeZone(identifier: "Europe/London")!

    enum Status: Equatable { case upcoming, inProgress, done }
    enum Urgency: Equatable { case normal, soon, imminent }  // > 7 d, ≤ 7 d, ≤ 24 h

    static func status(of exam: Exam, now: Date) -> Status {
        if now < exam.start { return .upcoming }
        return now < exam.end ? .inProgress : .done
    }

    /// The exam the main countdown targets: the first one that hasn't started yet.
    /// Once an exam starts, the countdown moves on to the next.
    static func next(_ exams: [Exam], now: Date) -> Exam? {
        exams.filter { $0.start > now }.min { $0.start < $1.start }
    }

    static func sorted(_ exams: [Exam]) -> [Exam] { exams.sorted { $0.start < $1.start } }

    struct Parts: Equatable { var days, hours, minutes, seconds: Int }

    static func parts(until date: Date, now: Date) -> Parts {
        let total = max(0, Int(date.timeIntervalSince(now).rounded(.down)))
        return Parts(days: total / 86_400, hours: total % 86_400 / 3600, minutes: total % 3600 / 60, seconds: total % 60)
    }

    /// Whole days left ("N days"); 0 on the day itself.
    static func daysLeft(until date: Date, now: Date) -> Int { parts(until: date, now: now).days }

    static func urgency(until date: Date, now: Date) -> Urgency {
        let s = date.timeIntervalSince(now)
        if s <= 86_400 { return .imminent }
        if s <= 7 * 86_400 { return .soon }
        return .normal
    }

    /// Short form for the menu bar (shown after a graduation-cap symbol).
    static func shortLabel(_ exam: Exam, now: Date) -> String {
        let p = parts(until: exam.start, now: now)
        // Compact for the menu bar: "32d", then "5h 12m" on the last day, then "42m".
        if p.days > 0 { return "\(p.days)d" }
        return p.hours > 0 ? "\(p.hours)h \(p.minutes)m" : "\(p.minutes)m"
    }

    /// "Thu 14 Jan, 14:00" in Europe/London.
    static func londonDateText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = timeZone
        f.dateFormat = "EEE d MMM, HH:mm"
        return f.string(from: date)
    }
}

/// Fake "now" for debugging: launch with RM_FAKE_NOW=2026-12-11T12:00:00+00:00
/// (or set the "examFakeNow" default) and every countdown uses that instant, still ticking.
enum ExamClock {
    private static let launchedAt = Date()
    private static let fakeStart: Date? = {
        let raw = ProcessInfo.processInfo.environment["RM_FAKE_NOW"]
            ?? UserDefaults.standard.string(forKey: "examFakeNow")
        return raw.flatMap { ISO8601DateFormatter().date(from: $0) }
    }()

    static var now: Date {
        guard let fake = fakeStart else { return Date() }
        return fake.addingTimeInterval(Date().timeIntervalSince(launchedAt))
    }
}

/// Loads and seeds the editable exam list.
/// File: ~/Library/Application Support/Resource Monitor/exams.json
enum ExamStore {
    static let seed = """
    [
      {"code":"MATH11121","title":"Mathematical Foundations & Analysis","start":"2027-01-14T14:00:00+00:00","durationMin":180,"venue":"Armitage Centre (Main Hall) or Simon_3.44A"},
      {"code":"MATH11711","title":"Probability I","start":"2027-01-19T09:45:00+00:00","durationMin":120,"venue":"Academy 1 or Whitworth Hall"},
      {"code":"MATH11411","title":"Introduction to Vector Calculus","start":"2027-01-27T14:00:00+00:00","durationMin":120,"venue":"Armitage Centre (Main Hall)"}
    ]
    """

    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Resource Monitor", isDirectory: true).appendingPathComponent("exams.json")
    }

    static func decode(_ data: Data) throws -> [Exam] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601   // requires an offset or Z, so times are unambiguous
        return ExamSchedule.sorted(try dec.decode([Exam].self, from: data))
    }

    /// Creates the file with the seed list on first run, then reads it.
    static func load() -> (exams: [Exam], error: String?) {
        let url = fileURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(seed.utf8).write(to: url, options: .atomic)
        }
        do {
            return (try decode(Data(contentsOf: url)), nil)
        } catch {
            return ([], "Couldn't read exams.json: \(error.localizedDescription)")
        }
    }
}
