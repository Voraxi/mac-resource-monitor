import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Writes a WidgetSnapshot for the WidgetKit extension every 30 s and asks the system to
/// refresh the widgets every 5 min (WidgetKit budgets reloads, so more often wouldn't help).
extension Monitor {
    func makeSnapshot() -> WidgetSnapshot {
        let b = battery
        func limits(_ l: LimitInfo) -> WidgetSnapshot.Limits {
            WidgetSnapshot.Limits(
                fiveHourLeft: l.fiveHour.map { max(0, 100 - $0.usedPercent) },
                weeklyLeft: l.weekly.map { max(0, 100 - $0.usedPercent) },
                fiveHourReset: l.fiveHour?.resetsAt, weeklyReset: l.weekly?.resetsAt, status: l.status)
        }
        let split = memorySplit
        func detail(_ u: AIUsage) -> WidgetSnapshot.AIDetail {
            .init(model: u.model, effort: u.effort, speed: u.speed, source: u.source, mode: u.mode,
                  activeSessions: u.activeSessions, todayTokens: u.today, todayOutput: u.todayOutput,
                  weekTokens: u.week, daily: u.daily, sessionTokens: u.blockTokens, sessionEnds: u.blockEnds,
                  lastActivity: u.lastActivity, plan: u.plan)
        }
        return WidgetSnapshot(
            date: Date(), cpu: cpu.total, gpu: gpu,
            cpuHistory: Monitor.recent(cpuHistory), memHistory: Monitor.recent(memHistory),
            memUsed: memory.used, memTotal: memory.total, memPressure: memory.pressureLevel,
            aiMemory: split.ai, aiApps: aiApps.map { .init(name: $0.name, bytes: $0.bytes) },
            battery: b.present ? .init(percent: b.percent, state: b.stateText, isCharging: b.isCharging,
                                       pluggedIn: b.externalConnected, minutesRemaining: b.minutesRemaining,
                                       health: b.health, cycles: b.cycleCount, temperature: b.temperature,
                                       systemLoad: b.systemLoad, batteryPower: b.batteryPower,
                                       adapterIn: b.systemPowerIn) : nil,
            claude: limits(claudeLimits), chatgpt: limits(chatgptLimits),
            diskFree: disk.free, diskTotal: disk.total,
            claudeInfo: detail(claude), chatgptInfo: detail(codex),
            exams: exams)
    }

    func startWidgetSnapshots() {
        guard WidgetSnapshot.groupID != nil else { return } // plain swiftc build has no App Group
        var lastReload = Date.distantPast
        func write() {
            makeSnapshot().save()
            #if canImport(WidgetKit)
            if Date().timeIntervalSince(lastReload) >= 300 {
                lastReload = Date()
                WidgetCenter.shared.reloadAllTimelines()
            }
            #endif
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { write() }
        let t = Timer(timeInterval: 30, repeats: true) { _ in write() }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
    }
}
