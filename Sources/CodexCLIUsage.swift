import Foundation

/// Live ChatGPT/Codex plan limits from Codex's own app server (`codex app-server`,
/// request `account/rateLimits/read`), the same read-only check behind Codex's `/status`.
/// Codex uses its own sign-in, so this app never reads ~/.codex/auth.json, and no model is called.
/// Without this, limits only update when Codex runs and writes them to its session logs.
enum CodexCLIUsage {
    struct Report {
        var fiveHour: RateWindow?
        var weekly: RateWindow?
        var plan: String?
        var fetchedAt = Date()
    }

    /// The Codex CLI on PATH-like locations, or the copy bundled inside the ChatGPT app.
    static var cliPath: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
                "\(home)/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
                "/opt/homebrew/bin/codex", "/usr/local/bin/codex", "\(home)/.local/bin/codex"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Starts the app server, asks once, then stops it (≈1.5 s). Completion runs on the main queue.
    static func fetch(completion: @escaping (Result<Report, Error>) -> Void) {
        func fail(_ msg: String) -> Error {
            NSError(domain: "CodexCLI", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        guard let path = cliPath else {
            completion(.failure(fail("Codex not found. Install the ChatGPT app or the Codex CLI.")))
            return
        }
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = ["app-server"]
            p.currentDirectoryURL = FileManager.default.temporaryDirectory
            let input = Pipe(), output = Pipe()
            p.standardInput = input
            p.standardOutput = output
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }
            let requests = [
                #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"resource-monitor","title":"Resource Monitor","version":"1.0"}}}"#,
                #"{"method":"initialized"}"#,
                #"{"id":2,"method":"account/rateLimits/read"}"#,
            ]
            input.fileHandleForWriting.write(Data((requests.joined(separator: "\n") + "\n").utf8))

            // Don't let a stuck server hang around.
            let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: killer)

            var buffer = Data()
            var result: Result<Report, Error> = .failure(fail("Codex didn’t report limits"))
            let reader = output.fileHandleForReading
            outer: while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }   // EOF: server exited or was killed
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: 0x0A) {
                    let line = buffer[buffer.startIndex..<nl]
                    buffer.removeSubrange(buffer.startIndex...nl)
                    guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                          obj["id"] as? Int == 2 else { continue }
                    if let r = obj["result"] as? [String: Any] {
                        result = .success(parse(r))
                    } else if let e = obj["error"] as? [String: Any] {
                        result = .failure(fail(e["message"] as? String ?? "Codex returned an error"))
                    }
                    break outer
                }
            }
            killer.cancel()
            try? input.fileHandleForWriting.close()
            if p.isRunning { p.terminate() }
            p.waitUntilExit()
            DispatchQueue.main.async { completion(result) }
        }
    }

    static func parse(_ result: [String: Any]) -> Report {
        let rl = (result["rateLimitsByLimitId"] as? [String: Any])?["codex"] as? [String: Any]
            ?? result["rateLimits"] as? [String: Any] ?? [:]
        func window(_ key: String) -> RateWindow? {
            guard let w = rl[key] as? [String: Any], let used = (w["usedPercent"] as? NSNumber)?.doubleValue else { return nil }
            let mins = (w["windowDurationMins"] as? NSNumber)?.intValue ?? (key == "primary" ? 300 : 10080)
            let resets = (w["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            return RateWindow(usedPercent: used, windowMinutes: mins, resetsAt: resets)
        }
        let plan = rl["planType"] as? String
        return Report(fiveHour: window("primary"), weekly: window("secondary"),
                      plan: plan == "unknown" ? nil : plan)
    }
}
