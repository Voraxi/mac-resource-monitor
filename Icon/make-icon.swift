// Renders the app icon (1024×1024 PNG) following the macOS icon grid:
// an 824 pt continuous-corner body centered on a 1024 canvas, with a soft drop shadow.
// Concept: a monotone gauge: one white 240° arc, part filled, with a needle.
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
    // Monotone: one white mark on graphite. A single 240° gauge arc (track + filled part)
    // and a needle. No color, no ticks, no text.
    let ink = Color.white
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.20), Color(white: 0.07)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: 185, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.02)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 3)
                )
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.35), radius: 18, y: 10)

            ZStack {
                Segment(from: 150, to: 390, radius: 250)
                    .stroke(ink.opacity(0.18), style: StrokeStyle(lineWidth: 64, lineCap: .round))
                Segment(from: 150, to: 318, radius: 250)
                    .stroke(ink, style: StrokeStyle(lineWidth: 64, lineCap: .round))
                Needle(angle: 318, length: 168, base: 44).fill(ink)
                Circle().fill(ink).frame(width: 64, height: 64)
            }
            .frame(width: 1024, height: 1024)
            .offset(y: 56)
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
