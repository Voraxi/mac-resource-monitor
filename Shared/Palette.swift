import SwiftUI

enum Palette {
    static let cpu = Color(red: 0.30, green: 0.62, blue: 1.00)
    static let gpu = Color(red: 0.70, green: 0.45, blue: 1.00)
    static let ram = Color(red: 1.00, green: 0.66, blue: 0.20)
    static let net = Color(red: 0.25, green: 0.85, blue: 0.75)
    static let up = Color(red: 1.00, green: 0.42, blue: 0.55)
    /// AI apps share of RAM. Deliberately not a shade of the RAM orange so it stands out.
    static let ai = Color(red: 0.93, green: 0.33, blue: 0.80)
    static let disk = Color(red: 0.55, green: 0.75, blue: 0.95)
    static let diskWrite = Color(red: 0.42, green: 0.45, blue: 0.95)
    static let claude = Color(red: 0.85, green: 0.47, blue: 0.34)
    static let chatgpt = Color(red: 0.36, green: 0.78, blue: 0.56)
    static let power = Color(red: 1.00, green: 0.80, blue: 0.25)
    static func battery(_ pct: Int, charging: Bool) -> Color {
        if charging { return Color(red: 0.35, green: 0.85, blue: 0.40) }
        if pct <= 15 { return .red }
        if pct <= 30 { return .orange }
        return Color(red: 0.35, green: 0.85, blue: 0.40)
    }
}
