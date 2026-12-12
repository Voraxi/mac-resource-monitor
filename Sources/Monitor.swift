import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif
import AppKit
import Darwin
import Combine

/// Central observable store. Samples system stats every `refreshInterval` seconds
/// and AI usage logs every 60 s (off the main thread).
final class Monitor: ObservableObject {
    static let shared = Monitor()
    /// Samples kept for the Dashboard window (~6 min at 2 s). Compact views show `recent(_:)`.
    static let historyLength = 180
    static let recentLength = 60
    static func recent(_ a: [Double]) -> [Double] { Array(a.suffix(recentLength)) }

    private(set) var cpu = CPUStats()
    private(set) var gpu = 0.0
    private(set) var memory = MemoryStats()
    private(set) var battery = BatteryStats()
    private(set) var net = NetStats()
    private(set) var disk = DiskStats()
    private(set) var uptime: TimeInterval = 0
    private(set) var thermal: ProcessInfo.ThermalState = .nominal
    @Published var claude = AIUsage()
    @Published var codex = AIUsage()
    @Published var claudeLimits = LimitInfo(status: "Click Connect to load your Claude limits")
    @Published var aiApps: [AIAppMemory] = []
    @Published var exams: [Exam] = []
    @Published var examsError: String?
    var examWatcher: DispatchSourceFileSystemObject?
    private var tickCount = 0
    private var limitsTimer: Timer?

    var claudeLimitsEnabled: Bool { UserDefaults.standard.bool(forKey: "claudeLimitsEnabled") }

    /// Token kept in memory only (never written anywhere). Read from the Keychain at most once per
    /// launch silently, or when the user clicks Connect / Try Again.
    private var claudeToken: String?
    private var limitsInFlight = false {
        didSet { if !limitsInFlight { let w = limitsWaiters; limitsWaiters = []; w.forEach { $0() } } }
    }
    private var limitsWaiters: [() -> Void] = []

    /// Live ChatGPT/Codex limits from Codex's app server (see CodexCLIUsage).
    @Published private(set) var codexLive: CodexCLIUsage.Report?
    private var codexInFlight = false

    func refreshCodexLimits(done: (() -> Void)? = nil) {
        guard !codexInFlight, CodexCLIUsage.cliPath != nil else { done?(); return }
        codexInFlight = true
        CodexCLIUsage.fetch { [weak self] result in
            guard let self else { return }
            self.codexInFlight = false
            if case .success(let r) = result, r.fiveHour != nil || r.weekly != nil { self.codexLive = r }
            done?()
        }
    }

    /// True while a refresh the user asked for (the ↻ button) is running.
    @Published private(set) var aiRefreshing = false

    /// Refresh button: re-read the Claude and Codex logs and re-check Claude's plan limits now.
    /// Never prompts (the Keychain fallback stays silent); Connect / Try Again remain the only prompting paths.
    func refreshAIUsageNow() {
        guard !aiRefreshing else { return }
        aiRefreshing = true
        let group = DispatchGroup()
        group.enter(); refreshAI { group.leave() }
        refreshClaudeLimits()
        if limitsInFlight { group.enter(); limitsWaiters.append { group.leave() } }
        group.enter(); refreshCodexLimits { group.leave() }
        // Keep the spinner up briefly so a fast refresh still reads as "done".
        group.enter(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { group.leave() }
        group.notify(queue: .main) { [weak self] in self?.aiRefreshing = false }
    }

    /// True when limits can only load after a click (not opted in, no token, or token rejected).
    var claudeNeedsClick: Bool { ClaudeCLIUsage.cliPath == nil && (!claudeLimitsEnabled || (claudeToken == nil && !limitsInFlight && !claudeLimits.hasData)) }

    /// User clicked Connect / Try Again — the only path that may show macOS's Keychain prompt.
    func connectClaudeLimits() {
        UserDefaults.standard.set(true, forKey: "claudeLimitsEnabled")
        claudeToken = nil
        refreshClaudeLimits(userInitiated: true)
    }

    /// Latest `claude /usage` report (session/week %, requests, what's driving usage).
    @Published var claudeReport: ClaudeUsageReport?

    /// Periodic refresh. Preferred source: the Claude Code CLI's `/usage` (no Keychain access,
    /// no prompts, no tokens spent). Fallback when the CLI isn't installed: the Keychain token
    /// (only read silently, or interactively after a click).
    func refreshClaudeLimits(userInitiated: Bool = false) {
        guard !limitsInFlight else { return }
        if ClaudeCLIUsage.cliPath != nil {
            limitsInFlight = true
            if !claudeLimits.hasData { claudeLimits = LimitInfo(status: "Checking…") }
            ClaudeCLIUsage.fetch { [weak self] result in
                guard let self else { return }
                self.limitsInFlight = false
                switch result {
                case .success(let r):
                    self.claudeReport = r
                    self.claudeLimits = LimitInfo(
                        fiveHour: r.session.map { RateWindow(usedPercent: $0.usedPercent, windowMinutes: 300, resetsAt: $0.resetsAt) },
                        weekly: r.week.map { RateWindow(usedPercent: $0.usedPercent, windowMinutes: 10080, resetsAt: $0.resetsAt) },
                        status: nil, asOf: r.fetchedAt)
                case .failure(let e):
                    if !self.claudeLimits.hasData { self.claudeLimits = LimitInfo(status: e.localizedDescription) }
                }
            }
            return
        }
        guard claudeLimitsEnabled else { claudeToken = nil; claudeLimits = LimitInfo(status: "Install the Claude Code CLI to show limits"); return }
        limitsInFlight = true
        if userInitiated && !claudeLimits.hasData { claudeLimits = LimitInfo(status: "Checking…") }
        let cached = claudeToken
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var token = cached, err: String?
            if token == nil { (token, err) = ClaudeLimitsClient.readToken(interactive: userInitiated) }
            guard let token else {
                DispatchQueue.main.async {
                    self?.claudeLimits = LimitInfo(status: err)
                    self?.limitsInFlight = false
                }
                return
            }
            ClaudeLimitsClient.fetchUsage(token: token) { info, expired in
                guard let self else { return }
                self.claudeToken = expired ? nil : token
                // Keep showing the last good numbers through a transient network error.
                if info.hasData || expired || !self.claudeLimits.hasData { self.claudeLimits = info }
                self.limitsInFlight = false
            }
        }
    }

    // Histories (oldest → newest), always `historyLength` long
    private(set) var cpuHistory = Monitor.blank
    private(set) var gpuHistory = Monitor.blank
    private(set) var memHistory = Monitor.blank
    private(set) var downHistory = Monitor.blank
    private(set) var upHistory = Monitor.blank
    private(set) var powerHistory = Monitor.blank   // system load W
    private(set) var batteryHistory = Monitor.blank // battery %
    private(set) var diskReadHistory = Monitor.blank
    private(set) var diskWriteHistory = Monitor.blank

    static var blank: [Double] { Array(repeating: 0, count: historyLength) }

    private let cpuSampler = CPUSampler()
    private let netSampler = NetSampler()
    private let diskSampler = DiskSampler()
    private let aiReader = AIUsageReader()
    private let aiQueue = DispatchQueue(label: "ai-usage", qos: .utility)
    private var timer: Timer?
    private var aiTimer: Timer?

    var refreshInterval: Double {
        let v = UserDefaults.standard.double(forKey: "refreshInterval")
        return v > 0 ? v : 2
    }

    func start() {
        loadExams()
        watchExams()
        _ = cpuSampler.sample(); _ = netSampler.sample(); _ = diskSampler.sample()
        tick()
        reschedule()
        refreshAI()
        aiTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.refreshAI() }
        aiTimer?.tolerance = 10   // let macOS coalesce wake-ups (energy)
        refreshClaudeLimits()
        // Limits change slowly; poll gently to stay well clear of any API rate limiting.
        refreshCodexLimits()
        limitsTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            self?.refreshClaudeLimits()
            self?.refreshCodexLimits()
        }
        limitsTimer?.tolerance = 30
    }

    func reschedule() {
        timer?.invalidate()
        let t = Timer(timeInterval: refreshInterval, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = refreshInterval * 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refreshAI(completion: (() -> Void)? = nil) {
        aiQueue.async { [weak self] in
            guard let self else { return }
            // Parsing creates many short-lived Foundation objects: drain them right away,
            // then hand freed large buffers back to macOS so the footprint stays small.
            let (c, x) = autoreleasepool { (self.aiReader.readClaude(), self.aiReader.readCodex()) }
            malloc_zone_pressure_relief(nil, 0)
            DispatchQueue.main.async { self.claude = c; self.codex = x; completion?() }
        }
    }

    private func push(_ arr: inout [Double], _ v: Double) {
        arr.append(v)
        if arr.count > Self.historyLength { arr.removeFirst(arr.count - Self.historyLength) }
    }

    /// All live stats change together, so announce one change per tick instead of ~17
    /// (each @Published setter would invalidate every view observing the monitor).
    func tick() {
        objectWillChange.send()
        cpu = cpuSampler.sample()
        gpu = sampleGPU()
        memory = sampleMemory()
        battery = sampleBattery()
        net = netSampler.sample()
        disk = diskSampler.sample()
        tickCount &+= 1
        if tickCount % 5 == 1 { aiApps = AIAppsSampler.sample() }
        uptime = systemUptime()
        thermal = ProcessInfo.processInfo.thermalState

        push(&cpuHistory, cpu.total)
        push(&gpuHistory, gpu)
        push(&memHistory, memory.usedFraction)
        push(&downHistory, net.down)
        push(&upHistory, net.up)
        push(&powerHistory, battery.systemLoad)
        push(&batteryHistory, Double(battery.percent))
        push(&diskReadHistory, disk.read)
        push(&diskWriteHistory, disk.write)
        let items = menuBarItems
        if MenuBarModel.shared.items != items { MenuBarModel.shared.items = items }
    }

    var thermalText: String {
        switch thermal {
        case .nominal: return "Cool"
        case .fair: return "Warm"
        case .serious: return "Hot"
        case .critical: return "Critical"
        @unknown default: return "—"
        }
    }

    /// Compact readout shown in the menu bar (symbol + value), driven by the mb* toggles.
    var menuBarItems: [MenuBarItem] {
        let d = UserDefaults.standard
        var items: [MenuBarItem] = []
        if d.bool(forKey: "mbCPU") { items.append(.init(symbol: "cpu", value: Fmt.pct(cpu.total), name: "CPU")) }
        if d.bool(forKey: "mbGPU") { items.append(.init(symbol: "square.stack.3d.up", value: Fmt.pct(gpu), name: "GPU")) }
        if d.bool(forKey: "mbRAM") { items.append(.init(symbol: "memorychip", value: Fmt.pct(memory.usedFraction), name: "Memory")) }
        if d.bool(forKey: "mbNet") {
            items.append(.init(symbol: nil, value: "↓\(Fmt.shortRate(net.down)) ↑\(Fmt.shortRate(net.up))", name: "Network"))
        }
        if d.bool(forKey: "mbBattery"), battery.present {
            items.append(.init(symbol: battery.isCharging ? "bolt.fill" : "battery.75percent", value: "\(battery.percent)%", name: "Battery"))
        }
        if d.bool(forKey: "mbPower"), battery.present {
            items.append(.init(symbol: "powerplug", value: String(format: "%.0fW", battery.systemLoad), name: "Power"))
        }
        if d.bool(forKey: "mbExam"), let exam = ExamSchedule.next(exams, now: ExamClock.now) {
            items.append(.init(symbol: "graduationcap", value: ExamSchedule.shortLabel(exam, now: ExamClock.now),
                               name: "Next exam, \(exam.code)"))
        }
        return items
    }
}

enum Defaults {
    static func register() {
        UserDefaults.standard.register(defaults: [
            "refreshInterval": 2.0,
            "showDockIcon": true,
            "claudeLimitsEnabled": false,
            "mbCPU": true, "mbGPU": false, "mbRAM": true, "mbNet": false, "mbBattery": true, "mbPower": false, "mbExam": true,
        ])
    }
}

// MARK: - Exams

extension Monitor {
    /// Re-reads exams.json (seeding it on first run) and refreshes the widgets.
    func loadExams() {
        let r = ExamStore.load()
        exams = r.exams
        examsError = r.error
        if WidgetSnapshot.groupID != nil {
            makeSnapshot().save()
            #if canImport(WidgetKit)
            WidgetCenter.shared.reloadTimelines(ofKind: "Exams")
            #endif
        }
    }

    /// Reloads when exams.json changes. Watches the folder, because most editors save by
    /// writing a new file and renaming it over the old one.
    func watchExams() {
        let dir = ExamStore.fileURL.deletingLastPathComponent()
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
        src.setEventHandler { [weak self] in self?.loadExams() }
        src.setCancelHandler { close(fd) }
        src.resume()
        examWatcher = src
    }

    /// Opens exams.json in the user's default editor for JSON.
    func editExams() {
        _ = ExamStore.load()   // make sure it exists
        NSWorkspace.shared.open(ExamStore.fileURL)
    }
}
