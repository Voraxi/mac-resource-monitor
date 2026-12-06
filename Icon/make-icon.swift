// Renders the app icon (1024×1024 PNG) following the macOS icon grid:
// an 824 pt continuous-corner body centered on a 1024 canvas, with a soft drop shadow.
// Concept: a gauge — a 240° dial split into the app's three stat colors (CPU blue,
// memory amber, battery green) with a white needle: "your Mac's vitals at a glance".
// Usage: swiftc Icon/make-icon.swift -o mkicon && ./mkicon Icon/AppIcon-1024.png
import SwiftUI
import AppKit

/// A thick arc segment; angles in degrees, 0° = east, clockwise (screen coordinates).
struct Segment: Shape {
    var from: Double, to: Double, radius: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: radius,
                 startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
        return p
    }
}

/// Tapered needle pointing at `angle` from the center.
struct Needle: Shape {
    var angle: Double, length: CGFloat, base: CGFloat
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let a = angle * .pi / 180, n = a + .pi / 2
        let tip = CGPoint(x: c.x + cos(a) * length, y: c.y + sin(a) * length)
        let tail = CGPoint(x: c.x - cos(a) * base * 0.5, y: c.y - sin(a) * base * 0.5)
        let l = CGPoint(x: c.x + cos(n) * base / 2, y: c.y + sin(n) * base / 2)
        let r = CGPoint(x: c.x - cos(n) * base / 2, y: c.y - sin(n) * base / 2)
        var p = Path()
        p.move(to: tail); p.addLine(to: l); p.addLine(to: tip); p.addLine(to: r); p.closeSubpath()
        return p
    }
}

struct IconView: View {
    let blue = Color(red: 0.22, green: 0.56, blue: 1.00)
    let amber = Color(red: 1.00, green: 0.64, blue: 0.18)
    let green = Color(red: 0.30, green: 0.84, blue: 0.44)
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.17, green: 0.20, blue: 0.28),
                                              Color(red: 0.05, green: 0.06, blue: 0.10)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: 185, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.02)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 3)
                )
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.35), radius: 18, y: 10)

            ZStack {
                // 240° dial opening at the bottom, split into three stat colors.
                // Butt caps where segments meet; round caps only on the two outer ends.
                Segment(from: 150, to: 226, radius: 270).stroke(blue, style: StrokeStyle(lineWidth: 84, lineCap: .butt))
                Segment(from: 232, to: 308, radius: 270).stroke(amber, style: StrokeStyle(lineWidth: 84, lineCap: .butt))
                Segment(from: 314, to: 390, radius: 270).stroke(green, style: StrokeStyle(lineWidth: 84, lineCap: .butt))
                Circle().fill(blue).frame(width: 84, height: 84).offset(x: 270 * cos(150 * .pi / 180), y: 270 * sin(150 * .pi / 180))
                Circle().fill(green).frame(width: 84, height: 84).offset(x: 270 * cos(30 * .pi / 180), y: 270 * sin(30 * .pi / 180))
                // Five tick marks inside the dial
                ForEach(0..<5) { i in
                    Segment(from: 150 + Double(i) * 60 - 1, to: 150 + Double(i) * 60 + 1, radius: 186)
                        .stroke(Color.white.opacity(0.4), style: StrokeStyle(lineWidth: 32, lineCap: .round))
                }
                Needle(angle: 322, length: 232, base: 62).fill(Color.white)
                Circle().fill(Color.white).frame(width: 104, height: 104)
                Circle().fill(Color(red: 0.08, green: 0.09, blue: 0.14)).frame(width: 38, height: 38)
            }
            .frame(width: 1024, height: 1024)
            .offset(y: 66)
        }
        .frame(width: 1024, height: 1024)
    }
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"
MainActor.assumeIsolated {
    let r = ImageRenderer(content: IconView())
    r.scale = 1
    guard let cg = r.cgImage else { fatalError("render failed") }
    let rep = NSBitmapImageRep(cgImage: cg)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
    print("wrote \(out) \(cg.width)x\(cg.height)")
}
