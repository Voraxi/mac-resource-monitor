import Foundation

// MARK: - Formatting

enum Fmt {
    static func bytes(_ b: Double, decimals: Int = 1) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = b, i = 0
        while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
        return i == 0 ? "\(Int(v)) B" : String(format: "%.\(decimals)f %@", v, units[i])
    }
    static func gib(_ b: Double) -> String { String(format: "%.1f GB", b / 1_073_741_824) }
    static func rate(_ b: Double) -> String { bytes(b) + "/s" }
    static func shortRate(_ b: Double) -> String {
        let units = ["B", "K", "M", "G"]
        var v = b, i = 0
        while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
        return v < 10 && i > 0 ? String(format: "%.1f%@", v, units[i]) : "\(Int(v))\(units[i])"
    }
    static func pct(_ f: Double) -> String { "\(Int((f * 100).rounded()))%" }
    static func duration(minutes m: Int) -> String { m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m" }
    static func duration(_ s: TimeInterval) -> String {
        let m = Int(s) / 60
        return m >= 1440 ? "\(m / 1440)d \(m % 1440 / 60)h" : duration(minutes: m)
    }
    static func tokens(_ n: Double) -> String {
        if n >= 1_000_000_000 { return String(format: "%.2fB", n / 1e9) }
        if n >= 1_000_000 { return String(format: "%.1fM", n / 1e6) }
        if n >= 1_000 { return String(format: "%.1fK", n / 1e3) }
        return "\(Int(n))"
    }
}
