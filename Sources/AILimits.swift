import Foundation
import Security
import SwiftUI

/// Plan usage windows for one AI service (5-hour and 7-day), as "% used".
struct LimitInfo {
    var fiveHour: RateWindow?
    var weekly: RateWindow?
    var status: String?      // shown when limits are unavailable (not connected, expired…)
    var asOf: Date?
    var hasData: Bool { fiveHour != nil || weekly != nil }
}

/// Fetches Claude plan limits the same way Claude Code's `/usage` does:
/// reads Claude Code's OAuth sign-in from the login Keychain (macOS asks the user to allow it)
/// and calls Anthropic's usage endpoint. Opt-in via the "claudeLimitsEnabled" setting.
/// Read-only: the token is never refreshed, stored elsewhere, logged, or sent anywhere else.
enum ClaudeLimitsClient {
    static let keychainService = "Claude Code-credentials"
    static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    /// Reads the access token. With `interactive: false` macOS is told never to show its
    /// Keychain password prompt — the read just fails unless access was already "Always Allow"ed.
    /// Call it with `interactive: true` ONLY in response to a click.
    static func readToken(interactive: Bool) -> (token: String?, error: String?) {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if !interactive { q[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail }
        var out: CFTypeRef?
        if !interactive { SecKeychainSetUserInteractionAllowed(false) }
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if !interactive { SecKeychainSetUserInteractionAllowed(true) }
        if !interactive && (status == errSecInteractionNotAllowed || status == errSecAuthFailed) {
            return (nil, "Click Connect to load your Claude limits")
        }
        if status == errSecItemNotFound { return (nil, "No Claude Code sign-in in Keychain") }
        if status == errSecUserCanceled || status == errSecAuthFailed { return (nil, "Keychain access was not allowed") }
        guard status == errSecSuccess else {
            let msg = (SecCopyErrorMessageString(status, nil) as String?) ?? "unknown"
            return (nil, "Keychain error \(status): \(msg)")
        }
        guard let data = out as? Data else { return (nil, "Keychain returned no data") }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, "Sign-in data isn't JSON (\(data.count) bytes)")
        }
        // Report key *names* only (never values) so a format change is diagnosable.
        guard let oauth = json["claudeAiOauth"] as? [String: Any] else {
            // Claude Code inside the Claude desktop app signs in through the app, so its Keychain
            // entry only holds MCP logins. A one-time `/login` in the Claude Code CLI adds the token.
            return (nil, "Claude Code is signed in through the Claude desktop app, which doesn't share its sign-in. Install the Claude Code CLI, run claude in Terminal and sign in once, then click Try Again.")
        }
        guard let token = oauth["accessToken"] as? String else {
            return (nil, "No access token (keys: \(oauth.keys.sorted().joined(separator: ", ")))")
        }
        if let exp = (oauth["expiresAt"] as? NSNumber)?.doubleValue, exp / 1000 < Date().timeIntervalSince1970 {
            return (nil, "Sign-in expired — run claude in Terminal once to refresh it")
        }
        return (token, nil)
    }

    /// Calls Anthropic's usage endpoint with an already-read token. `expired` is true on 401/403.
    static func fetchUsage(token: String, completion: @escaping (_ info: LimitInfo, _ expired: Bool) -> Void) {
        var req = URLRequest(url: endpoint, timeoutInterval: 15)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("ResourceMonitor/1.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, resp, error in
            var info = LimitInfo()
            var expired = false
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if error != nil {
                info.status = "Offline — couldn't reach Anthropic"
            } else if code == 401 || code == 403 {
                expired = true
                info.status = "Sign-in expired — run claude in Terminal once, then click Try Again"
            } else if code != 200 {
                info.status = "Usage unavailable (HTTP \(code))"
            } else if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                info.fiveHour = window(json["five_hour"], minutes: 300)
                info.weekly = window(json["seven_day"], minutes: 10080)
                info.asOf = Date()
                if !info.hasData { info.status = "No limit data for this plan" }
            }
            DispatchQueue.main.async { completion(info, expired) }
        }.resume()
    }

    private static func window(_ any: Any?, minutes: Int) -> RateWindow? {
        guard let d = any as? [String: Any], let used = (d["utilization"] as? NSNumber)?.doubleValue else { return nil }
        var resets: Date?
        if let s = d["resets_at"] as? String {
            let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            resets = f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
        }
        return RateWindow(usedPercent: used, windowMinutes: minutes, resetsAt: resets)
    }
}

extension Monitor {
    /// ChatGPT plan limits: live from Codex's app server, or from Codex's logs when those are newer.
    var chatgptLimits: LimitInfo {
        if let live = codexLive, live.fetchedAt >= (codex.rateLimitsAsOf ?? .distantPast) {
            return LimitInfo(fiveHour: live.fiveHour, weekly: live.weekly, asOf: live.fetchedAt)
        }
        var l = LimitInfo(fiveHour: codex.primary, weekly: codex.secondary, asOf: codex.rateLimitsAsOf)
        if !l.hasData { l.status = codex.available ? "Run Codex once to report limits" : "No Codex logs found" }
        return l
    }
}

// MARK: - Shared view

/// "Usage left" for Claude and ChatGPT: 5-hour and 7-day windows, each as % remaining
/// with a meter and reset countdown. Used in the panel, widget and dashboard.
struct AILimitsView: View {
    @EnvironmentObject var m: Monitor
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            LimitBlock(name: "Claude", color: Palette.claude, info: m.claudeLimits, compact: compact,
                       connectAction: m.claudeNeedsClick ? { m.connectClaudeLimits() } : nil)
            LimitBlock(name: "ChatGPT", color: Palette.chatgpt, info: m.chatgptLimits, compact: compact, connectAction: nil)
        }
    }
}

private struct LimitBlock: View {
    var name: String
    var color: Color
    var info: LimitInfo
    var compact: Bool
    var connectAction: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(name).font(.system(size: compact ? 11 : 12, weight: .semibold))
                Spacer()
                if let a = info.asOf, !compact {
                    Text("as of \(a.formatted(.relative(presentation: .named)))")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            if connectAction != nil && compact {
                // The desktop widget can't host buttons (its whole surface drags the window).
                Text("Connect from the menu bar panel or Settings").font(.system(size: 10.5)).foregroundStyle(.secondary)
            } else if let connectAction {
                HStack {
                    Text(info.status ?? "Show your Claude plan limits").font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(UserDefaults.standard.bool(forKey: "claudeLimitsEnabled") ? "Try Again" : "Connect…", action: connectAction).controlSize(.small)
                        .help("Reads Claude Code's sign-in from your Keychain (macOS will ask) to fetch your 5-hour and 7-day usage from Anthropic.")
                }
            } else if info.hasData {
                HStack(spacing: 12) {
                    LimitMeter(label: "5-hour", window: info.fiveHour, color: color, compact: compact)
                    LimitMeter(label: "7-day", window: info.weekly, color: color, compact: compact)
                }
            } else {
                Text(info.status ?? "Loading…").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct LimitMeter: View {
    var label: String
    var window: RateWindow?
    var color: Color
    var compact: Bool

    private var left: Double { max(0, 100 - (window?.usedPercent ?? 0)) }
    private var tint: Color { left <= 10 ? .red : left <= 30 ? .orange : color }
    private var resetText: String {
        guard let r = window?.resetsAt else { return "" }
        let s = r.timeIntervalSinceNow
        if s <= 0 { return "reset" }
        let m = Int(s / 60)
        return m >= 1440 ? "resets \(r.formatted(.dateTime.weekday(.abbreviated).hour()))" : "resets in \(Fmt.duration(minutes: m))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(window == nil ? "—" : "\(Int(left.rounded()))% left")
                    .font(.system(size: compact ? 11 : 12, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(tint)
            }
            Meter(value: left / 100, color: tint, height: compact ? 5 : 6)
            if !compact || window != nil {
                Text(resetText).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) limit")
        .accessibilityValue(window == nil ? "unavailable" : "\(Int(left.rounded())) percent left, \(resetText)")
    }
}
