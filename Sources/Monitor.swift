import Foundation
import Combine

/// Central observable store. Samples system stats every `refreshInterval` seconds
/// and AI usage logs every 60 s (off the main thread).
final class Monitor: ObservableObject {
    static let shared = Monitor()
    /// Samples kept for the Dashboard window (~6 min at 2 s). Compact views show `recent(_:)`.
    static let historyLength = 180
    static let recentLength = 60
    static func recent(_ a: [Double]) -> [Double] { Array(a.suffix(recentLength)) }

    @Published var cpu = CPUStats()
    @Published var gpu = 0.0
    @Published var memory = MemoryStats()
    @Published var battery = BatteryStats()
    @Published var net = NetStats()
    @Published var disk = DiskStats()
    @Published var uptime: TimeInterval = 0
    @Published var thermal: ProcessInfo.ThermalState = .nominal
    @Published var claude = AIUsage()
    @Published var codex = AIUsage()
    @Published var claudeLimits = LimitInfo(status: "Click Connect to load your Claude limits")
    @Published var aiApps: [AIAppMemory] = []
    private var limitsTimer: Timer?

    var claudeLimitsEnabled: Bool { UserDefaults.standard.bool(forKey: "claudeLimitsEnabled") }

    /// Token kept in memory only (never written anywhere). Read from the Keychain at most once per
    /// launch silently, or when the user clicks Connect / Try Again.
    private var claudeToken: String?
    private var limitsInFlight = false

    /// True when limits can only load after a click (not opted in, no token, or token rejected).
    var claudeNeedsClick: Bool { !claudeLimitsEnabled || (claudeToken == nil && !limitsInFlight && !claudeLimits.hasData) }

    /// User clicked Connect / Try Again — the only path that may show macOS's Keychain prompt.
    func connectClaudeLimits() {
        UserDefaults.standard.set(true, forKey: "claudeLimitsEnabled")
        claudeToken = nil
        refreshClaudeLimits(userInitiated: true)
    }

    /// Periodic refresh. Without a cached token it only tries a silent Keychain read (no prompt).
    func refreshClaudeLimits(userInitiated: Bool = false) {
        guard claudeLimitsEnabled else { claudeToken = nil; claudeLimits = LimitInfo(status: "Not connected"); return }
        guard !limitsInFlight else { return }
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
    @Published var cpuHistory = Monitor.blank
    @Published var gpuHistory = Monitor.blank
    @Published var memHistory = Monitor.blank
    @Published var downHistory = Monitor.blank
    @Published var upHistory = Monitor.blank
    @Published var powerHistory = Monitor.blank   // system load W
    @Published var batteryHistory = Monitor.blank // battery %
    @Published var diskReadHistory = Monitor.blank
    @Published var diskWriteHistory = Monitor.blank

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
        _ = cpuSampler.sample(); _ = netSampler.sample(); _ = diskSampler.sample()
        tick()
        reschedule()
        refreshAI()
        aiTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.refreshAI() }
        refreshClaudeLimits()
        // Limits change slowly; poll gently to stay well clear of any API rate limiting.
        limitsTimer = Timer.scheduledTimer(withTimeInterval: 180, repeats: true) { [weak self] _ in self?.refreshClaudeLimits() }
    }

    func reschedule() {
        timer?.invalidate()
        let t = Timer(timeInterval: refreshInterval, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refreshAI() {
        aiQueue.async { [weak self] in
            guard let self else { return }
            let c = self.aiReader.readClaude()
            let x = self.aiReader.readCodex()
            DispatchQueue.main.async { self.claude = c; self.codex = x }
        }
    }

    private func push(_ arr: inout [Double], _ v: Double) {
        arr.append(v)
        if arr.count > Self.historyLength { arr.removeFirst(arr.count - Self.historyLength) }
    }

    func tick() {
        cpu = cpuSampler.sample()
        gpu = sampleGPU()
        memory = sampleMemory()
        battery = sampleBattery()
        net = netSampler.sample()
        disk = diskSampler.sample()
        aiApps = AIAppsSampler.sample()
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

    /// Text shown in the menu bar, driven by the mb* toggles.
    var menuBarText: String {
        let d = UserDefaults.standard
        var parts: [String] = []
        if d.bool(forKey: "mbCPU") { parts.append("CPU \(Fmt.pct(cpu.total))") }
        if d.bool(forKey: "mbGPU") { parts.append("GPU \(Fmt.pct(gpu))") }
        if d.bool(forKey: "mbRAM") { parts.append("RAM \(Fmt.pct(memory.usedFraction))") }
        if d.bool(forKey: "mbNet") { parts.append("↓\(Fmt.shortRate(net.down)) ↑\(Fmt.shortRate(net.up))") }
        if d.bool(forKey: "mbBattery"), battery.present {
            parts.append("\(battery.isCharging ? "⚡" : "")\(battery.percent)%")
        }
        if d.bool(forKey: "mbPower"), battery.present { parts.append(String(format: "%.0fW", battery.systemLoad)) }
        return parts.isEmpty ? "◉" : parts.joined(separator: "  ")
    }
}

enum Defaults {
    static func register() {
        UserDefaults.standard.register(defaults: [
            "refreshInterval": 2.0,
            "showWidget": true,
            "showDockIcon": true,
            "claudeLimitsEnabled": false,
            "widgetLocked": false,
            "widgetOnTop": false,
            "widgetStyle": "detailed", // "compact" | "detailed"
            "widgetShowAI": true,
            "mbCPU": true, "mbGPU": false, "mbRAM": true, "mbNet": false, "mbBattery": true, "mbPower": false,
        ])
    }
}
