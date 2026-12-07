import Foundation

/// Claude plan usage via the Claude Code CLI's own `/usage` command.
/// The CLI reads its own sign-in, so this app never touches the Keychain (no password prompts),
/// and `/usage` is a local command: no model call, no tokens, no cost.
/// Runs `claude -p /usage --no-session-persistence` so nothing is written to your session history.
struct ClaudeUsageReport {
    struct Window {
        var label: String          // "Current session", "Current week (all models)", …
        var usedPercent: Double
        var resetsAt: Date?
    }
    struct Tip { var percent: Int; var text: String }

    var session: Window?
    var week: Window?
    var otherWeeks: [Window] = []  // e.g. per-model weekly limits, if the plan has them
    var requests24h: Int?
    var sessions24h: Int?
    var requests7d: Int?
    var sessions7d: Int?
    var tips: [Tip] = []           // "What's contributing to your usage?" (last 24h)
    var topSkills: String?
    var topSubagents: String?
    var topMCP: String?
    var fetchedAt = Date()
}

enum ClaudeCLIUsage {
    /// Where the Claude Code CLI usually lives.
    static var cliPath: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.claude/local/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Runs the CLI off the main thread (≈2 s, ≈0.7 s CPU in a separate process that then exits).
    static func fetch(completion: @escaping (Result<ClaudeUsageReport, Error>) -> Void) {
        guard let path = cliPath else {
            completion(.failure(NSError(domain: "ClaudeCLI", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Claude Code CLI not found. Install it, run claude once and sign in."])))
            return
        }
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = ["-p", "/usage", "--no-session-persistence"]
            p.currentDirectoryURL = FileManager.default.temporaryDirectory
            var env = ProcessInfo.processInfo.environment
            env["NO_COLOR"] = "1"
            p.environment = env
            let out = Pipe()
            p.standardOutput = out
            p.standardError = Pipe()
            p.standardInput = FileHandle.nullDevice
            do { try p.run() } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }
            // Don't let a stuck CLI hang around.
            let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 45, execute: killer)
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            killer.cancel()
            let text = String(decoding: data, as: UTF8.self)
            let report = parse(text)
            DispatchQueue.main.async {
                if report.session == nil && report.week == nil {
                    let firstLine = text.split(separator: "\n").first.map(String.init) ?? "no output"
                    completion(.failure(NSError(domain: "ClaudeCLI", code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Couldn't read usage from Claude Code: \(firstLine)"])))
                } else {
                    completion(.success(report))
                }
            }
        }
    }

    // MARK: Parsing

    static func parse(_ text: String, now: Date = Date()) -> ClaudeUsageReport {
        var r = ClaudeUsageReport()
        var section = ""   // "24h" / "7d"
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let w = window(line, now: now) {
                let l = w.label.lowercased()
                if l.contains("session") { r.session = w }
                else if l.contains("all models") || (l.contains("week") && r.week == nil && !l.contains("(")) { r.week = w }
                else if l.contains("week") { if r.week == nil { r.week = w } else { r.otherWeeks.append(w) } }
                continue
            }
            if line.hasPrefix("Last 24h") || line.hasPrefix("Last 7d") {
                section = line.hasPrefix("Last 24h") ? "24h" : "7d"
                let req = firstInt(in: line, before: "request")
                let ses = firstInt(in: line, before: "session")
                if section == "24h" { r.requests24h = req; r.sessions24h = ses } else { r.requests7d = req; r.sessions7d = ses }
                continue
            }
            guard section == "24h" else { continue }
            if line.hasPrefix("Top skills:") { r.topSkills = value(after: "Top skills:", in: line) }
            else if line.hasPrefix("Top subagents:") { r.topSubagents = value(after: "Top subagents:", in: line) }
            else if line.hasPrefix("Top MCP servers:") { r.topMCP = value(after: "Top MCP servers:", in: line) }
            else if let m = line.range(of: #"^(\d{1,3})%\s+(.+)$"#, options: .regularExpression) {
                let parts = line[m].split(separator: " ", maxSplits: 1)
                if parts.count == 2, let pct = Int(parts[0].dropLast()) {
                    r.tips.append(.init(percent: pct, text: parts[1].trimmingCharacters(in: .whitespaces)))
                }
            }
        }
        return r
    }

    /// "Current session: 62% used · resets Dec 7 at 6:50am (Europe/London)"
    private static func window(_ line: String, now: Date) -> ClaudeUsageReport.Window? {
        guard line.hasPrefix("Current"), let colon = line.firstIndex(of: ":"),
              let pctRange = line.range(of: #"(\d+(\.\d+)?)%\s*used"#, options: .regularExpression) else { return nil }
        let label = String(line[..<colon])
        let pctText = line[pctRange].replacingOccurrences(of: "used", with: "").replacingOccurrences(of: "%", with: "")
        guard let pct = Double(pctText.trimmingCharacters(in: .whitespaces)) else { return nil }
        var reset: Date?
        if let rr = line.range(of: "resets ") {
            var rest = String(line[rr.upperBound...])
            var tz = TimeZone.current
            if let open = rest.firstIndex(of: "("), let close = rest.firstIndex(of: ")") {
                let name = String(rest[rest.index(after: open)..<close])
                tz = TimeZone(identifier: name) ?? tz
                rest = String(rest[..<open])
            }
            reset = parseReset(rest.trimmingCharacters(in: .whitespaces), tz: tz, now: now)
        }
        return .init(label: label, usedPercent: pct, resetsAt: reset)
    }

    /// "Dec 7 at 6:50am", "Dec 7 at 6pm", "6:50am", "6pm"
    private static func parseReset(_ s: String, tz: TimeZone, now: Date) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.amSymbol = "am"; f.pmSymbol = "pm"
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        let year = cal.component(.year, from: now)
        for fmt in ["MMM d 'at' h:mma yyyy", "MMM d 'at' ha yyyy", "MMM d, yyyy 'at' h:mma", "MMM d, yyyy 'at' ha"] {
            let input = fmt.hasSuffix("yyyy") ? "\(s) \(year)" : s
            f.dateFormat = fmt
            if var d = f.date(from: input) {
                if d < now.addingTimeInterval(-86400) { d = cal.date(byAdding: .year, value: 1, to: d) ?? d }
                return d
            }
        }
        for fmt in ["h:mma", "ha"] {   // time only → next occurrence
            f.dateFormat = fmt
            if let t = f.date(from: s) {
                let hm = cal.dateComponents([.hour, .minute], from: t)
                return cal.nextDate(after: now, matching: hm, matchingPolicy: .nextTime)
            }
        }
        return nil
    }

    private static func firstInt(in line: String, before word: String) -> Int? {
        guard let r = line.range(of: #"(\d[\d,]*)\s+"# + word, options: .regularExpression) else { return nil }
        let digits = line[r].prefix { $0.isNumber || $0 == "," }.replacingOccurrences(of: ",", with: "")
        return Int(digits)
    }

    private static func value(after prefix: String, in line: String) -> String {
        String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
    }
}
