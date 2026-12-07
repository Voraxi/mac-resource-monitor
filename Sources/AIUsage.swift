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
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private let isoPlain = ISO8601DateFormatter()

    /// Per-file parse state, so a log is only ever read once: later passes start at `offset`.
    private struct FileState {
        var mtime: Date
        var offset: Int
        var entries: [TokenEntry]
        var ids: [Int]                          // hashed message ids (Claude dedupe)
        var limits: (Date, [String: Any])?      // Codex rate limits seen in this file
        var model: String                       // Codex: model from the last turn_context
    }
    private var claudeFiles: [String: FileState] = [:]
    private var codexFiles: [String: FileState] = [:]

    private func parseDate(_ s: String?) -> Date? {
        guard let s else { return nil }
        return iso.date(from: s) ?? isoPlain.date(from: s)
    }

    private func recentFiles(in roots: [String], days: Int = 8) -> [(URL, Date)] {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        var out: [(URL, Date)] = []
        for root in roots {
            let url = URL(fileURLWithPath: (root as NSString).expandingTildeInPath)
            guard let e = fm.enumerator(at: url, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { continue }
            for case let f as URL in e where f.pathExtension == "jsonl" {
                if let m = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, m >= cutoff {
                    out.append((f, m))
                }
            }
        }
        return out
    }

    // MARK: Byte scanning over memory-mapped files (no copies, no full JSON decode)

    /// Maps the file read-only. Mapped pages are clean and file-backed, so they don't count
    /// toward the app's memory footprint the way `readToEnd()` copies did.
    private func withMapped<T>(_ url: URL, _ body: (UnsafeRawPointer, Int) -> T) -> T? {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), !data.isEmpty else { return nil }
        return data.withUnsafeBytes { raw in raw.baseAddress.map { body($0, raw.count) } }
    }

    private static func pat(_ s: String) -> [UInt8] { Array(s.utf8) }

    /// First occurrence of `p` in [lo, hi).
    private static func find(_ p: [UInt8], _ b: UnsafeRawPointer, _ lo: Int, _ hi: Int) -> Int? {
        guard hi - lo >= p.count, let r = memmem(b + lo, hi - lo, p, p.count) else { return nil }
        return b.distance(to: UnsafeRawPointer(r))
    }

    /// Last occurrence of `p` in [lo, hi).
    private static func findLast(_ p: [UInt8], _ b: UnsafeRawPointer, _ lo: Int, _ hi: Int) -> Int? {
        var at = lo, last: Int?
        while let i = find(p, b, at, hi) { last = i; at = i + 1 }
        return last
    }

    /// The string value right after a `"key":"` pattern found at `i` (no escapes expected).
    private static func stringAt(_ i: Int, _ p: [UInt8], _ b: UnsafeRawPointer, _ hi: Int) -> String? {
        let s = i + p.count
        guard s < hi, let q = memchr(b + s, 0x22, min(hi - s, 512)) else { return nil }
        let e = b.distance(to: UnsafeRawPointer(q))
        return String(decoding: UnsafeRawBufferPointer(start: b + s, count: e - s), as: UTF8.self)
    }

    /// The integer right after a `"key":` pattern found at `i`.
    private static func intAt(_ i: Int, _ p: [UInt8], _ b: UnsafeRawPointer, _ hi: Int) -> Double {
        var j = i + p.count, v = 0.0
        let bytes = b.assumingMemoryBound(to: UInt8.self)
        while j < hi, bytes[j] >= 0x30, bytes[j] <= 0x39 { v = v * 10 + Double(bytes[j] - 0x30); j += 1 }
        return v
    }

    /// Calls `body(lineStart, lineEnd)` for each complete line from `offset`; returns the
    /// offset just past the last complete line (an unfinished last line is left for next time).
    private static func forEachLine(_ b: UnsafeRawPointer, _ n: Int, from offset: Int, _ body: (Int, Int) -> Void) -> Int {
        var s = offset
        while s < n, let nl = memchr(b + s, 0x0A, n - s) {
            let e = b.distance(to: UnsafeRawPointer(nl))
            if e > s { body(s, e) }
            s = e + 1
        }
        return s
    }

    // Claude patterns. Structural keys only: inside JSON strings every quote is escaped (\"),
    // so these exact byte sequences can't match quoted text.
    private static let pUsage = pat("\"usage\":{\"input_tokens\":")
    private static let pInput = pat("\"input_tokens\":")
    private static let pOutput = pat("\"output_tokens\":")
    private static let pCacheW = pat("\"cache_creation_input_tokens\":")
    private static let pCacheR = pat("\"cache_read_input_tokens\":")
    private static let pAssistant = pat("\"type\":\"assistant\"")
    private static let pMessage = pat("\"message\":{")
    private static let pId = pat("\"id\":\"")
    private static let pModel = pat("\"model\":\"")
    private static let pRequest = pat("\"requestId\":\"")
    private static let pTimestamp = pat("\"timestamp\":\"")

    /// Extracts one Claude assistant message's usage from a line without decoding the JSON.
    private func claudeEntry(_ b: UnsafeRawPointer, _ s: Int, _ e: Int) -> (TokenEntry, Int)? {
        typealias R = AIUsageReader
        guard let u = R.find(R.pUsage, b, s, e), R.find(R.pAssistant, b, s, e) != nil else { return nil }
        let uEnd = min(e, u + 2000)
        let input = R.intAt(u + R.pUsage.count - R.pInput.count, R.pInput, b, uEnd)
        let output = R.find(R.pOutput, b, u, uEnd).map { R.intAt($0, R.pOutput, b, uEnd) } ?? 0
        let cw = R.find(R.pCacheW, b, u, uEnd).map { R.intAt($0, R.pCacheW, b, uEnd) } ?? 0
        let cr = R.find(R.pCacheR, b, u, uEnd).map { R.intAt($0, R.pCacheR, b, uEnd) } ?? 0
        guard let ts = R.findLast(R.pTimestamp, b, s, e), let date = parseDate(R.stringAt(ts, R.pTimestamp, b, e)) else { return nil }
        let msg = R.find(R.pMessage, b, s, e) ?? s
        let model = R.find(R.pModel, b, msg, e).flatMap { R.stringAt($0, R.pModel, b, e) } ?? "unknown"
        let mid = R.find(R.pId, b, msg, e).flatMap { R.stringAt($0, R.pId, b, e) } ?? "\(s)"
        let rid = R.find(R.pRequest, b, s, e).flatMap { R.stringAt($0, R.pRequest, b, e) } ?? ""
        var h = Hasher(); h.combine(mid); h.combine(rid)
        return (TokenEntry(date: date, input: input, output: output, cacheWrite: cw, cacheRead: cr, model: model), h.finalize())
    }

    // MARK: Current details (model, effort, …)

    private static let pEffort = pat("\"output_config\":{\"effort\":\"")
    private static let pClaudeModel = pat("\"model\":\"claude-")
    private static let pSpeed = pat("\"speed\":\"")
    private static let pEntry = pat("\"entrypoint\":\"")
    private static let pPerm = pat("\"permissionMode\":\"")
    private static let pTurn = pat("\"type\":\"turn_context\"")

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

    /// Newest logs first; fills model/effort/speed/source/mode from the most recent mention of each.
    private func claudeDetails(into u: inout AIUsage, files: [(URL, Date)]) {
        typealias R = AIUsageReader
        let sorted = files.sorted { $0.1 > $1.1 }
        u.activeSessions = sorted.filter { Date().timeIntervalSince($0.1) < 600 }.count
        var model: String?, effort: String?, speed: String?, entry: String?, perm: String?
        for (f, _) in sorted.prefix(6) {
            _ = withMapped(f) { b, n in
                let lo = max(0, n - 8_000_000)
                func last(_ p: [UInt8]) -> String? { R.findLast(p, b, lo, n).flatMap { R.stringAt($0, p, b, n) } }
                if model == nil { model = last(R.pClaudeModel).map { "claude-" + $0 } }
                if effort == nil { effort = last(R.pEffort) }
                if speed == nil { speed = last(R.pSpeed) }
                if entry == nil { entry = last(R.pEntry) }
                if perm == nil { perm = last(R.pPerm) }
            }
            if model != nil, effort != nil, speed != nil, entry != nil, perm != nil { break }
        }
        if let model { u.model = Self.prettyModel(model) }
        if let effort { u.effort = effort.capitalized }
        if let speed { u.speed = speed.capitalized }
        if let ep = entry {
            u.source = ep == "claude-desktop" ? "Desktop app" : ep == "cli" ? "CLI" : ep.replacingOccurrences(of: "-", with: " ").capitalized
        }
        if let pm = perm {
            let names = ["default": "Ask", "acceptEdits": "Accept edits", "plan": "Plan", "auto": "Auto", "bypassPermissions": "Bypass"]
            u.mode = names[pm] ?? pm
        }
    }

    private func codexDetails(into u: inout AIUsage, files: [(URL, Date)]) {
        typealias R = AIUsageReader
        u.activeSessions = files.filter { Date().timeIntervalSince($0.1) < 600 }.count
        guard let file = files.max(by: { $0.1 < $1.1 })?.0 else { return }
        let obj: [String: Any]? = withMapped(file) { b, n in
            guard let i = R.findLast(R.pTurn, b, max(0, n - 4_000_000), n) else { return nil }
            var s = i
            let bytes = b.assumingMemoryBound(to: UInt8.self)
            while s > 0, bytes[s - 1] != 0x0A { s -= 1 }
            let e = memchr(b + i, 0x0A, n - i).map { b.distance(to: UnsafeRawPointer($0)) } ?? n
            return try? JSONSerialization.jsonObject(with: Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: b + s), count: e - s, deallocator: .none)) as? [String: Any]
        } ?? nil
        guard let p = obj?["payload"] as? [String: Any] else { return }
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
        var seen = Set<Int>()
        var entries: [TokenEntry] = []
        let files = recentFiles(in: ["~/.claude/projects"])
        var live = Set<String>()
        for (f, mtime) in files {
            live.insert(f.path)
            var st = claudeFiles[f.path] ?? FileState(mtime: .distantPast, offset: 0, entries: [], ids: [], limits: nil, model: "")
            if st.mtime != mtime {
                autoreleasepool {
                    _ = withMapped(f) { b, n in
                        if st.offset > n { st.offset = 0; st.entries = []; st.ids = [] }   // file was replaced
                        st.offset = Self.forEachLine(b, n, from: st.offset) { s, e in
                            if let (entry, id) = claudeEntry(b, s, e) { st.entries.append(entry); st.ids.append(id) }
                        }
                    }
                }
                st.mtime = mtime
                claudeFiles[f.path] = st
            }
            for (e, id) in zip(st.entries, st.ids) where seen.insert(id).inserted { entries.append(e) }
        }
        claudeFiles = claudeFiles.filter { live.contains($0.key) }   // forget logs older than 8 days
        var u = aggregate(entries)
        u.available = !entries.isEmpty || fm.fileExists(atPath: ("~/.claude/projects" as NSString).expandingTildeInPath)
        claudeDetails(into: &u, files: files.filter { Date().timeIntervalSince($0.1) < 2 * 86400 })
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

    private static let pTokenCount = pat("\"token_count\"")

    func readCodex() -> AIUsage {
        typealias R = AIUsageReader
        var entries: [TokenEntry] = []
        var latestLimits: (Date, [String: Any])?
        let files = recentFiles(in: ["~/.codex/sessions", "~/.codex/archived_sessions"])
        var live = Set<String>()
        for (f, mtime) in files {
            live.insert(f.path)
            var st = codexFiles[f.path] ?? FileState(mtime: .distantPast, offset: 0, entries: [], ids: [], limits: nil, model: "codex")
            if st.mtime != mtime {
                autoreleasepool {
                    _ = withMapped(f) { b, n in
                        if st.offset > n { st = FileState(mtime: .distantPast, offset: 0, entries: [], ids: [], limits: nil, model: "codex") }
                        st.offset = R.forEachLine(b, n, from: st.offset) { s, e in
                            let isTurn = R.find(R.pTurn, b, s, min(e, s + 200)) != nil
                            guard isTurn || R.find(R.pTokenCount, b, s, e) != nil,
                                  let o = try? JSONSerialization.jsonObject(with: Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: b + s), count: e - s, deallocator: .none)) as? [String: Any],
                                  let p = o["payload"] as? [String: Any] else { return }
                            if isTurn { if let m = p["model"] as? String { st.model = m }; return }
                            guard p["type"] as? String == "token_count", let date = parseDate(o["timestamp"] as? String) else { return }
                            if let info = p["info"] as? [String: Any], let last = info["last_token_usage"] as? [String: Any] {
                                func d(_ k: String) -> Double { (last[k] as? NSNumber)?.doubleValue ?? 0 }
                                let cached = d("cached_input_tokens")
                                st.entries.append(TokenEntry(date: date, input: max(0, d("input_tokens") - cached), output: d("output_tokens"),
                                                             cacheWrite: 0, cacheRead: cached, model: st.model))
                            }
                            if let rl = p["rate_limits"] as? [String: Any], rl["primary"] is [String: Any] {
                                if st.limits == nil || date > st.limits!.0 { st.limits = (date, rl) }
                            }
                        }
                    }
                }
                st.mtime = mtime
                codexFiles[f.path] = st
            }
            entries += st.entries
            if let l = st.limits, latestLimits == nil || l.0 > latestLimits!.0 { latestLimits = l }
        }
        codexFiles = codexFiles.filter { live.contains($0.key) }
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
