import Foundation
import SwiftUI
import Darwin

/// Memory used by AI apps, grouped per app (all helper/child processes summed).
/// Uses each process's physical footprint — the same "Memory" number Activity Monitor shows.
struct AIAppMemory: Identifiable {
    var id: String { name }
    var name: String
    var bytes: Double
    var processes: Int
    var color: Color
}

enum AIAppsSampler {
    private struct Rule { let name: String; let color: Color; let match: (_ path: String, _ exe: String) -> Bool }

    // Order matters: first match wins (Claude Code runs from inside Claude's support folder).
    private static let rules: [Rule] = [
        Rule(name: "Claude Code", color: Color(red: 0.93, green: 0.58, blue: 0.42)) { p, e in
            p.contains("/claude-code") || p.contains("/.claude/") || e == "claude" },
        Rule(name: "Claude", color: Palette.claude) { p, _ in p.contains("/Claude.app/") },
        Rule(name: "Codex", color: Color(red: 0.20, green: 0.62, blue: 0.45)) { p, e in
            p.contains("/Codex.app/") || e == "codex" || p.contains("/.codex/") },
        Rule(name: "ChatGPT", color: Palette.chatgpt) { p, _ in
            p.contains("/ChatGPT.app/") || p.contains("/ChatGPT Classic.app/") },
        Rule(name: "Gemini", color: Color(red: 0.45, green: 0.55, blue: 1.0)) { p, _ in p.contains("/Gemini.app/") },
        Rule(name: "Ollama", color: Color(white: 0.75)) { p, e in p.contains("/Ollama.app/") || e == "ollama" },
        Rule(name: "LM Studio", color: Color(red: 0.6, green: 0.5, blue: 0.95)) { p, _ in p.contains("/LM Studio.app/") },
    ]

    /// pid → index into `rules` (-1 = not an AI app). A process's executable never changes,
    /// so each pid's path is looked up once instead of on every scan (~800 processes).
    private static var classified: [pid_t: Int] = [:]
    private static let lock = NSLock()

    static func sample() -> [AIAppMemory] {
        lock.lock(); defer { lock.unlock() }
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        var totals = [(Double, Int)](repeating: (0, 0), count: rules.count)
        var pathBuf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var next: [pid_t: Int] = [:]
        next.reserveCapacity(n)
        for pid in pids.prefix(n) where pid > 0 {
            let idx: Int
            if let known = classified[pid] {
                idx = known
            } else {
                guard proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count)) > 0 else { continue }
                let path = String(cString: pathBuf)
                let exe = (path as NSString).lastPathComponent
                idx = rules.firstIndex(where: { $0.match(path, exe) }) ?? -1
            }
            next[pid] = idx                       // drops pids that exited
            guard idx >= 0 else { continue }
            var info = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard ok == 0 else { continue }
            totals[idx].0 += Double(info.ri_phys_footprint)
            totals[idx].1 += 1
        }
        classified = next
        return rules.indices.compactMap { i in
            guard totals[i].0 > 0 else { return nil }
            return AIAppMemory(name: rules[i].name, bytes: totals[i].0, processes: totals[i].1, color: rules[i].color)
        }
        .sorted { $0.bytes > $1.bytes }
    }
}

/// "AI apps" breakdown: one stacked bar of each app's share of RAM, then a row per app.
struct AIAppsMemoryView: View {
    @EnvironmentObject var m: Monitor
    var showTitle = true

    var body: some View {
        let apps = m.aiApps
        let total = apps.reduce(0) { $0 + $1.bytes }
        VStack(alignment: .leading, spacing: 8) {
            if showTitle {
                HStack(alignment: .firstTextBaseline) {
                    Label("AI apps", systemImage: "sparkles").font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(apps.isEmpty ? "none running" : "\(Fmt.gib(total)) · \(Fmt.pct(total / m.memory.total)) of RAM")
                        .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if apps.isEmpty {
                Text("No AI apps are using memory right now.").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                SegmentBar(segments: apps.map { ($0.bytes, $0.color) }, total: m.memory.total, height: 8)
                    .accessibilityLabel("AI apps memory")
                    .accessibilityValue("\(Fmt.gib(total)) of \(Fmt.gib(m.memory.total))")
                ForEach(apps) { app in
                    HStack(spacing: 8) {
                        Circle().fill(app.color).frame(width: 7, height: 7)
                        Text(app.name).font(.system(size: 12))
                        Text("\(app.processes) process\(app.processes == 1 ? "" : "es")")
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        Spacer()
                        Text(Fmt.gib(app.bytes)).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text(Fmt.pct(app.bytes / m.memory.total))
                            .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                            .frame(width: 34, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// Main RAM split with AI apps carved out. Process footprints include compressed pages, so the
/// AI total is taken proportionally out of app memory and compressed memory; totals stay consistent.
struct MemorySplit {
    var ai = 0.0, otherApps = 0.0, wired = 0.0, compressed = 0.0, cached = 0.0, free = 0.0, total = 0.0
    var aiFraction: Double { total > 0 ? ai / total : 0 }
}

extension Monitor {
    var aiMemoryTotal: Double { aiApps.reduce(0) { $0 + $1.bytes } }
    var memorySplit: MemorySplit {
        let mem = memory
        let pool = max(0, mem.app) + mem.compressed
        let ai = min(aiMemoryTotal, pool)
        let fromApp = pool > 0 ? ai * max(0, mem.app) / pool : 0
        return MemorySplit(ai: ai, otherApps: max(0, mem.app) - fromApp, wired: mem.wired,
                           compressed: mem.compressed - (ai - fromApp), cached: mem.cached, free: mem.free, total: mem.total)
    }
}
