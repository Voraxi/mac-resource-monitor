import Foundation

/// A small, self-contained picture of the Mac's state that the app writes and the
/// WidgetKit extension reads. It lives in the shared App Group container, so the
/// sandboxed widgets never need IOKit, the Keychain or the network.
struct WidgetSnapshot: Codable {
    struct AIApp: Codable, Hashable {
        var name: String
        var bytes: Double
    }

    struct Battery: Codable {
        var percent: Int
        var state: String            // "Charging", "On battery", ...
        var isCharging: Bool
        var pluggedIn: Bool
        var minutesRemaining: Int?
        var health: Double           // 0…1
        var cycles: Int
        var temperature: Double      // °C
        var systemLoad: Double       // W used by the Mac
        var batteryPower: Double     // W, + charging / − draining
        var adapterIn: Double        // W from the charger
    }

    struct Limits: Codable {
        var fiveHourLeft: Double?    // percent left, 0…100
        var weeklyLeft: Double?
        var fiveHourReset: Date?
        var weeklyReset: Date?
        var status: String?          // why limits are missing, if they are
        var hasData: Bool { fiveHourLeft != nil || weeklyLeft != nil }
    }

    /// What's running for one AI service, from its local logs.
    struct AIDetail: Codable {
        var model: String?
        var effort: String?
        var speed: String?
        var source: String?
        var mode: String?
        var activeSessions: Int
        var todayTokens: Double
        var todayOutput: Double
        var weekTokens: Double
        var daily: [Double]          // 7 days, oldest → today
        var sessionTokens: Double    // current 5-hour block (Claude)
        var sessionEnds: Date?
        var lastActivity: Date?
        var plan: String?
    }

    var date: Date
    var cpu: Double                  // 0…1
    var gpu: Double
    var cpuHistory: [Double]         // last ~60 samples, 0…1
    var memHistory: [Double]
    var memUsed: Double              // bytes
    var memTotal: Double
    var memPressure: Int             // 1 normal, 2 warning, 4 critical
    var aiMemory: Double             // bytes used by AI apps (part of memUsed)
    var aiApps: [AIApp]
    var battery: Battery?
    var claude: Limits
    var chatgpt: Limits
    var diskFree: Double
    var diskTotal: Double
    var claudeInfo: AIDetail?        // optional so older snapshots still decode
    var chatgptInfo: AIDetail?
    var exams: [Exam]?              // from exams.json; optional so older snapshots still decode

    var memFraction: Double { memTotal > 0 ? memUsed / memTotal : 0 }
    var aiFraction: Double { memTotal > 0 ? aiMemory / memTotal : 0 }

    // MARK: Storage

    /// App Group shared by the app and the widget extension. Set per target in Info.plist
    /// from `$(TeamIdentifierPrefix)` so it matches the signing team.
    static var groupID: String? {
        (Bundle.main.object(forInfoDictionaryKey: "RMAppGroupID") as? String)
            .flatMap { $0.isEmpty || $0.contains("$(") || $0.hasPrefix(".") ? nil : $0 }
    }

    static var fileURL: URL? {
        guard let id = groupID,
              let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) else { return nil }
        return dir.appendingPathComponent("snapshot.json")
    }

    func save() {
        guard let url = Self.fileURL else { return }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        if let data = try? enc.encode(self) { try? data.write(to: url, options: .atomic) }
    }

    static func load() -> WidgetSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return try? dec.decode(WidgetSnapshot.self, from: data)
    }

    // MARK: Preview data (widget gallery)

    private static let previewWave: [Double] = (0..<60).map { (i: Int) -> Double in
        let x = Double(i)
        let wave: Double = 0.1 * sin(x / 6)
        let jitter: Double = Double(i % 7) / 100
        return 0.15 + wave + jitter
    }

    static let preview = WidgetSnapshot(
        date: Date(), cpu: 0.21, gpu: 0.12,
        cpuHistory: previewWave,
        memHistory: Array(repeating: 0.78, count: 60),
        memUsed: 14.4 * 1_073_741_824, memTotal: 18 * 1_073_741_824, memPressure: 1,
        aiMemory: 8.5 * 1_073_741_824,
        aiApps: [AIApp(name: "Claude", bytes: 4.7 * 1_073_741_824),
                 AIApp(name: "Claude Code", bytes: 1.8 * 1_073_741_824),
                 AIApp(name: "ChatGPT", bytes: 1.6 * 1_073_741_824),
                 AIApp(name: "Codex", bytes: 0.4 * 1_073_741_824)],
        battery: Battery(percent: 89, state: "Charging", isCharging: true, pluggedIn: true, minutesRemaining: 44,
                         health: 0.91, cycles: 433, temperature: 32.8, systemLoad: 20.5, batteryPower: 30.3, adapterIn: 50.8),
        claude: Limits(fiveHourLeft: 72, weeklyLeft: 88, fiveHourReset: Date().addingTimeInterval(2 * 3600),
                       weeklyReset: Date().addingTimeInterval(3 * 86400)),
        chatgpt: Limits(fiveHourLeft: 100, weeklyLeft: 98, fiveHourReset: nil,
                        weeklyReset: Date().addingTimeInterval(3 * 86400)),
        diskFree: 40 * 1_000_000_000, diskTotal: 494 * 1_000_000_000,
        claudeInfo: AIDetail(model: "Opus 5.5", effort: "High", speed: "Standard", source: "Desktop app", mode: "Auto",
                             activeSessions: 2, todayTokens: 49_700_000, todayOutput: 412_000, weekTokens: 96_000_000,
                             daily: [4e6, 9e6, 0, 12e6, 6e6, 15e6, 49.7e6], sessionTokens: 31_000_000,
                             sessionEnds: Date().addingTimeInterval(2.2 * 3600), lastActivity: Date(), plan: nil),
        chatgptInfo: AIDetail(model: "GPT-6.1 Sol", effort: "Medium", speed: nil, source: "Codex", mode: "Ask when needed",
                              activeSessions: 0, todayTokens: 225_000, todayOutput: 18_000, weekTokens: 1_900_000,
                              daily: [2e5, 4e5, 1e5, 6e5, 2e5, 1.7e5, 2.25e5], sessionTokens: 0, sessionEnds: nil,
                              lastActivity: Date().addingTimeInterval(-16 * 3600), plan: "plus"),
        exams: try? ExamStore.decode(Data(ExamStore.seed.utf8)))
}
