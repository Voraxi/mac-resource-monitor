import Foundation

/// Token usage read from local logs:
///  - Claude Code: ~/.claude/projects/**/*.jsonl  (assistant messages carry `usage`)
///  - Codex (ChatGPT plan): ~/.codex/sessions/**/*.jsonl  (`token_count` events carry usage + plan rate limits)
/// Nothing is sent anywhere; files are only read.

struct TokenEntry {
    var date: Date
    var input: Double, output: Double, cacheWrite: Double, cacheRead: Double
    var model: String
    var total: Double { input + output + cacheWrite + cacheRead }
}

struct RateWindow {
    var usedPercent: Double
    var windowMinutes: Int
    var resetsAt: Date?
}

struct AIUsage {
    var available = false
    var today = 0.0, todayOutput = 0.0
    var week = 0.0
    var daily: [Double] = Array(repeating: 0, count: 7)   // oldest → today
    var hourly: [Double] = Array(repeating: 0, count: 24) // today, by hour
    var blockTokens = 0.0
    var blockEnds: Date?
    var topModels: [(String, Double)] = []
    var lastActivity: Date?
    // Codex only
    var primary: RateWindow?
    var secondary: RateWindow?
    var rateLimitsAsOf: Date?
    var plan: String?
    // What's running now (from the newest log)
    var model: String?           // e.g. "Opus 5.5"
    var effort: String?          // e.g. "High"
    var speed: String?           // "Standard" / "Fast"
    var source: String?          // "Desktop app" / "CLI" / "Codex app"
    var mode: String?            // permission / approval mode
    var activeSessions = 0       // logs written in the last 10 min
}

final class AIUsageReader {
    private let fm = FileManager.default
    private var cache: [String: (Date, [TokenEntry], Any?)] = [:]
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private let isoPlain = ISO8601DateFormatter()

    private func parseDate(_ s: String?) -> Date? {
        guard let s else { return nil }
        return iso.date(from: s) ?? isoPlain.date(from: s)
    }

    private func recentFiles(in roots: [String], days: Int = 8) -> [URL] {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        var out: [URL] = []
        for root in roots {
            let url = URL(fileURLWithPath: (root as NSString).expandingTildeInPath)
            guard let e = fm.enumerator(at: url, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { continue }
            for case let f as URL in e where f.pathExtension == "jsonl" {
                if let m = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, m >= cutoff {
                    out.append(f)
                }
            }
        }
        return out
    }

    private func lines(_ url: URL, containing needle: String) -> [[String: Any]] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        var result: [[String: Any]] = []
        let needleData = Data(needle.utf8)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var start = 0
            let n = raw.count
            while start < n {
                var end = start
                while end < n && raw[end] != 0x0A { end += 1 }
                let slice = data[start..<end]
                if slice.range(of: needleData) != nil,
                   let obj = try? JSONSerialization.jsonObject(with: slice) as? [String: Any] {
                    result.append(obj)
                }
                start = end + 1
            }
        }
        return result
    }

    // MARK: Current details (model, effort, …)

    /// Reads the last ~4 MB of a log as text (newest lines are at the end).
    private func tail(_ url: URL, bytes: Int = 4_000_000) -> String {
        guard let h = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > UInt64(bytes) ? size - UInt64(bytes) : 0)
        let data = (try? h.readToEnd()) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private func lastMatch(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let m = re.matches(in: text, range: NSRange(location: 0, length: ns.length)).last, m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private func newest(_ files: [URL]) -> (URL?, Int) {
        let dated = files.compactMap { f -> (URL, Date)? in
            guard let d = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return nil }
            return (f, d)
        }
        let active = dated.filter { Date().timeIntervalSince($0.1) < 600 }.count
        return (dated.max { $0.1 < $1.1 }?.0, active)
    }

    static func prettyModel(_ m: String) -> String {
        // claude-opus-5-5 → Opus 5.5 ; gpt-6.1-sol → GPT-6.1 Sol
        var s = m.replacingOccurrences(of: "claude-", with: "")
        if let r = s.range(of: #"-\d{8}$"#, options: .regularExpression) { s.removeSubrange(r) }
        if s.hasPrefix("gpt-") {
            let parts = s.split(separator: "-").map(String.init)
            return (["GPT-" + (parts.count > 1 ? parts[1] : "")] + parts.dropFirst(2).map { $0.capitalized }).joined(separator: " ")
        }
        let parts = s.split(separator: "-").map(String.init)
        guard let family = parts.first else { return m }
        let version = parts.dropFirst().joined(separator: ".")
        return family.capitalized + (version.isEmpty ? "" : " " + version)
    }

    private func claudeDetails(into u: inout AIUsage, files: [URL]) {
        let (file, active) = newest(files)
        u.activeSessions = active
        guard let file else { return }
        let t = tail(file)
        if let m = lastMatch(#""model":"(claude-[a-z0-9.-]+)""#, in: t) { u.model = Self.prettyModel(m) }
        if let e = lastMatch(#""output_config":\{[^}]*"effort":"([a-z]+)""#, in: t) { u.effort = e.capitalized }
        if let sp = lastMatch(#""speed":"([a-z]+)""#, in: t) { u.speed = sp.capitalized }
        if let ep = lastMatch(#""entrypoint":"([a-z-]+)""#, in: t) {
            u.source = ep == "claude-desktop" ? "Desktop app" : ep == "cli" ? "CLI" : ep.replacingOccurrences(of: "-", with: " ").capitalized
        }
        if let pm = lastMatch(#""permissionMode":"([A-Za-z]+)""#, in: t) {
            let names = ["default": "Ask", "acceptEdits": "Accept edits", "plan": "Plan", "auto": "Auto", "bypassPermissions": "Bypass"]
            u.mode = names[pm] ?? pm
        }
    }

    private func codexDetails(into u: inout AIUsage, files: [URL]) {
        let (file, active) = newest(files)
        u.activeSessions = active
        guard let file else { return }
        let t = tail(file, bytes: 2_000_000)
        guard let line = t.split(separator: "\n").last(where: { $0.contains("\"turn_context\"") }),
              let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let p = obj["payload"] as? [String: Any] else { return }
        let settings = (p["collaboration_mode"] as? [String: Any])?["settings"] as? [String: Any]
        if let m = (p["model"] as? String) ?? (settings?["model"] as? String) { u.model = Self.prettyModel(m) }
        if let e = (p["effort"] as? String) ?? (settings?["reasoning_effort"] as? String) { u.effort = e.capitalized }
        if let a = p["approval_policy"] as? String {
            let names = ["never": "Full auto", "on-request": "Ask when needed", "on-failure": "Ask on failure", "untrusted": "Ask always"]
            u.mode = names[a] ?? a
        }
        u.source = "Codex"
    }

    // MARK: Claude

    func readClaude() -> AIUsage {
        var seen = Set<String>()
        var entries: [TokenEntry] = []
        for f in recentFiles(in: ["~/.claude/projects"]) {
            let mtime = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            var parsed: [TokenEntry]
            if let c = cache[f.path], c.0 == mtime, let ids = c.2 as? [String] {
                for (e, id) in zip(c.1, ids) where seen.insert(id).inserted { entries.append(e) }
                continue
            }
            parsed = []
            var ids: [String] = []
            for o in lines(f, containing: "\"usage\"") {
                guard o["type"] as? String == "assistant",
                      let msg = o["message"] as? [String: Any],
                      let u = msg["usage"] as? [String: Any],
                      let date = parseDate(o["timestamp"] as? String) else { continue }
                let id = (msg["id"] as? String ?? UUID().uuidString) + (o["requestId"] as? String ?? "")
                func d(_ k: String) -> Double { (u[k] as? NSNumber)?.doubleValue ?? 0 }
                parsed.append(TokenEntry(date: date, input: d("input_tokens"), output: d("output_tokens"),
                                         cacheWrite: d("cache_creation_input_tokens"), cacheRead: d("cache_read_input_tokens"),
                                         model: msg["model"] as? String ?? "unknown"))
                ids.append(id)
            }
            cache[f.path] = (mtime, parsed, ids)
            for (e, id) in zip(parsed, ids) where seen.insert(id).inserted { entries.append(e) }
        }
        var u = aggregate(entries)
        u.available = !entries.isEmpty || fm.fileExists(atPath: ("~/.claude/projects" as NSString).expandingTildeInPath)
        claudeDetails(into: &u, files: recentFiles(in: ["~/.claude/projects"], days: 2))
        // 5-hour session blocks (same rule Claude's limits use: window starts at first message, rounded to the hour)
        let sorted = entries.sorted { $0.date < $1.date }
        var blockStart: Date?, blockTokens = 0.0, lastDate: Date?
        let cal = Calendar.current
        for e in sorted {
            if let s = blockStart, e.date < s.addingTimeInterval(5 * 3600), let l = lastDate, e.date.timeIntervalSince(l) < 5 * 3600 {
                blockTokens += e.total
            } else {
                blockStart = cal.dateInterval(of: .hour, for: e.date)?.start ?? e.date
                blockTokens = e.total
            }
            lastDate = e.date
        }
        if let s = blockStart, Date() < s.addingTimeInterval(5 * 3600) {
            u.blockTokens = blockTokens
            u.blockEnds = s.addingTimeInterval(5 * 3600)
        }
        return u
    }

    // MARK: Codex / ChatGPT

    func readCodex() -> AIUsage {
        var entries: [TokenEntry] = []
        var latestLimits: (Date, [String: Any])?
        let files = recentFiles(in: ["~/.codex/sessions", "~/.codex/archived_sessions"])
        for f in files {
            let mtime = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            var parsed: [TokenEntry] = []
            var limits: (Date, [String: Any])?
            if let c = cache[f.path], c.0 == mtime {
                parsed = c.1
                limits = c.2 as? (Date, [String: Any])
            } else {
                var model = "codex"
                for o in lines(f, containing: "\"token_count\"") + lines(f, containing: "\"turn_context\"") {
                    if o["type"] as? String == "turn_context", let p = o["payload"] as? [String: Any], let m = p["model"] as? String { model = m; continue }
                    guard let p = o["payload"] as? [String: Any], p["type"] as? String == "token_count",
                          let date = parseDate(o["timestamp"] as? String) else { continue }
                    if let info = p["info"] as? [String: Any], let last = info["last_token_usage"] as? [String: Any] {
                        func d(_ k: String) -> Double { (last[k] as? NSNumber)?.doubleValue ?? 0 }
                        let cached = d("cached_input_tokens")
                        parsed.append(TokenEntry(date: date, input: max(0, d("input_tokens") - cached), output: d("output_tokens"),
                                                 cacheWrite: 0, cacheRead: cached, model: model))
                    }
                    if let rl = p["rate_limits"] as? [String: Any], rl["primary"] is [String: Any] {
                        if limits == nil || date > limits!.0 { limits = (date, rl) }
                    }
                }
                cache[f.path] = (mtime, parsed, limits as Any?)
            }
            entries += parsed
            if let l = limits, latestLimits == nil || l.0 > latestLimits!.0 { latestLimits = l }
        }
        var u = aggregate(entries)
        u.available = !files.isEmpty || fm.fileExists(atPath: ("~/.codex" as NSString).expandingTildeInPath)
        codexDetails(into: &u, files: files)
        if let (date, rl) = latestLimits {
            func win(_ k: String) -> RateWindow? {
                guard let w = rl[k] as? [String: Any] else { return nil }
                let resets = (w["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                return RateWindow(usedPercent: (w["used_percent"] as? NSNumber)?.doubleValue ?? 0,
                                  windowMinutes: (w["window_minutes"] as? NSNumber)?.intValue ?? 0,
                                  resetsAt: resets)
            }
            u.primary = win("primary")
            u.secondary = win("secondary")
            // a window that has already reset shows 0%
            if let r = u.primary?.resetsAt, r < Date() { u.primary?.usedPercent = 0 }
            if let r = u.secondary?.resetsAt, r < Date() { u.secondary?.usedPercent = 0 }
            u.rateLimitsAsOf = date
            u.plan = rl["plan_type"] as? String
        }
        return u
    }

    // MARK: Shared

    private func aggregate(_ entries: [TokenEntry]) -> AIUsage {
        var u = AIUsage()
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var models: [String: Double] = [:]
        for e in entries {
            let day = cal.startOfDay(for: e.date)
            let ago = cal.dateComponents([.day], from: day, to: today).day ?? 99
            if ago >= 0 && ago < 7 {
                u.daily[6 - ago] += e.total
                u.week += e.total
            }
            if ago == 0 {
                u.today += e.total
                u.todayOutput += e.output
                u.hourly[cal.component(.hour, from: e.date)] += e.total
                models[prettyModel(e.model), default: 0] += e.total
            }
            if u.lastActivity == nil || e.date > u.lastActivity! { u.lastActivity = e.date }
        }
        u.topModels = models.sorted { $0.value > $1.value }.prefix(3).map { ($0.key, $0.value) }
        return u
    }

    private func prettyModel(_ m: String) -> String {
        var s = m.replacingOccurrences(of: "claude-", with: "")
        if let r = s.range(of: #"-\d{8}$"#, options: .regularExpression) { s.removeSubrange(r) }
        return s
    }
}
