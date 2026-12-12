// Countdown maths tests. Run: ./run-tests.sh
import Foundation

var failures = 0
func check(_ cond: Bool, _ msg: String, line: Int = #line) {
    if cond { print("✓ \(msg)") } else { print("✗ \(msg) (line \(line))"); failures += 1 }
}
func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

let exams = try! ExamStore.decode(Data(ExamStore.seed.utf8))
check(exams.map(\.code) == ["MATH11121", "MATH11711", "MATH11411"], "seed parses and sorts by start")

// 11 Dec 2026, 20:00 London (GMT) → MATH11121 at 14 Jan 14:00 is 33 d 18 h away.
var now = at("2026-12-11T20:00:00+00:00")
check(ExamSchedule.next(exams, now: now)?.code == "MATH11121", "next exam on 11 Dec is MATH11121")
let p = ExamSchedule.parts(until: exams[0].start, now: now)
check(p == .init(days: 33, hours: 18, minutes: 0, seconds: 0), "33d 18h 0m 0s on 11 Dec 20:00 (got \(p))")
check(ExamSchedule.shortLabel(exams[0], now: now) == "33d", "menu bar short label")
check(ExamSchedule.shortLabel(exams[0], now: exams[0].start.addingTimeInterval(-(5 * 3600 + 12 * 60))) == "5h 12m", "short label on the last day")
check(ExamSchedule.shortLabel(exams[0], now: exams[0].start.addingTimeInterval(-42 * 60)) == "42m", "short label in the last hour")
check(ExamSchedule.urgency(until: exams[0].start, now: now) == .normal, "normal colour when > 7 days")

// Colour thresholds.
check(ExamSchedule.urgency(until: exams[0].start, now: at("2027-01-07T14:00:00+00:00")) == .soon, "amber at exactly 7 days")
check(ExamSchedule.urgency(until: exams[0].start, now: at("2027-01-13T14:00:01+00:00")) == .imminent, "red within 24 h")

// Once MATH11121 starts, the countdown switches to MATH11711; the list shows it in progress, then done.
now = at("2027-01-14T14:00:00+00:00")
check(ExamSchedule.next(exams, now: now)?.code == "MATH11711", "countdown switches to next exam at start time")
check(ExamSchedule.status(of: exams[0], now: now) == .inProgress, "started exam is in progress")
check(ExamSchedule.status(of: exams[0], now: at("2027-01-14T17:00:00+00:00")) == .done, "done after its 3 h duration")
check(ExamSchedule.daysLeft(until: exams[1].start, now: now) == 4, "4 days left to MATH11711 from 14 Jan 14:00")

// Offsets are honoured: a BST-style +01:00 time is one hour earlier in UTC.
let bst = try! ExamStore.decode(Data(#"[{"code":"X","title":"t","start":"2027-06-01T09:00:00+01:00","durationMin":60,"venue":"v"}]"#.utf8))
check(bst[0].start == at("2027-06-01T08:00:00Z"), "ISO 8601 offset handled")
check(ExamSchedule.londonDateText(bst[0].start) == "Tue 1 Jun, 09:00", "displayed in Europe/London (BST)")

// After the last exam there's nothing to count down to.
check(ExamSchedule.next(exams, now: at("2027-02-01T00:00:00Z")) == nil, "no countdown after the last exam")

print(failures == 0 ? "\nAll exam countdown tests passed" : "\n\(failures) test(s) failed")
exit(failures == 0 ? 0 : 1)
