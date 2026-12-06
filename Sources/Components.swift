import SwiftUI
import AppKit

// Shared palette
enum Palette {
    static let cpu = Color(red: 0.30, green: 0.62, blue: 1.00)
    static let gpu = Color(red: 0.70, green: 0.45, blue: 1.00)
    static let ram = Color(red: 1.00, green: 0.66, blue: 0.20)
    static let net = Color(red: 0.25, green: 0.85, blue: 0.75)
    static let up = Color(red: 1.00, green: 0.42, blue: 0.55)
    static let disk = Color(red: 0.55, green: 0.75, blue: 0.95)
    static let claude = Color(red: 0.85, green: 0.47, blue: 0.34)
    static let chatgpt = Color(red: 0.36, green: 0.78, blue: 0.56)
    static func battery(_ pct: Int, charging: Bool) -> Color {
        if charging { return Color(red: 0.35, green: 0.85, blue: 0.40) }
        if pct <= 15 { return .red }
        if pct <= 30 { return .orange }
        return Color(red: 0.35, green: 0.85, blue: 0.40)
    }
}

/// Circular gauge with value in the middle and a caption below.
struct Ring: View {
    var value: Double            // 0…1
    var color: Color
    var title: String
    var text: String
    var size: CGFloat = 56
    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().stroke(color.opacity(0.16), lineWidth: size * 0.11)
                Circle()
                    .trim(from: 0, to: max(0.002, min(1, value)))
                    .stroke(AngularGradient(colors: [color.opacity(0.65), color], center: .center),
                            style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.6), value: value)
                Text(text)
                    .font(.system(size: size * 0.23, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .padding(.horizontal, size * 0.14)
            }
            .frame(width: size, height: size)
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
        }
    }
}

/// Filled area line chart. Values oldest → newest.
struct Sparkline: View {
    var values: [Double]
    var color: Color
    var maxValue: Double? = nil
    var lineWidth: CGFloat = 1.5
    var body: some View {
        GeometryReader { g in
            let m = max(maxValue ?? (values.max() ?? 1), 0.000_001)
            let n = max(values.count - 1, 1)
            let pts: [CGPoint] = values.enumerated().map {
                CGPoint(x: g.size.width * CGFloat($0.offset) / CGFloat(n),
                        y: g.size.height * (1 - CGFloat(min($0.element / m, 1))))
            }
            ZStack {
                Path { p in
                    guard let f = pts.first, let l = pts.last else { return }
                    p.move(to: CGPoint(x: f.x, y: g.size.height))
                    pts.forEach { p.addLine(to: $0) }
                    p.addLine(to: CGPoint(x: l.x, y: g.size.height))
                    p.closeSubpath()
                }
                .fill(LinearGradient(colors: [color.opacity(0.38), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                Path { p in
                    guard let f = pts.first else { return }
                    p.move(to: f)
                    pts.dropFirst().forEach { p.addLine(to: $0) }
                }
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// Two series on one chart sharing a scale (e.g. download vs upload).
struct DualSparkline: View {
    var a: [Double]; var aColor: Color
    var b: [Double]; var bColor: Color
    var body: some View {
        let m = max(a.max() ?? 0, b.max() ?? 0, 1)
        ZStack {
            Sparkline(values: a, color: aColor, maxValue: m)
            Sparkline(values: b, color: bColor, maxValue: m)
        }
    }
}

/// Vertical bar chart with optional labels under each bar; last bar highlighted.
struct BarChart: View {
    var values: [Double]
    var color: Color
    var labels: [String]? = nil
    var highlightLast = true
    var body: some View {
        let m = max(values.max() ?? 0, 0.000_001)
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                VStack(spacing: 3) {
                    GeometryReader { g in
                        VStack {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(color.opacity(highlightLast && i == values.count - 1 ? 1 : 0.55))
                                .frame(height: max(2, g.size.height * CGFloat(v / m)))
                        }
                    }
                    if let labels, i < labels.count {
                        Text(labels[i]).font(.system(size: 8.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
    }
}

/// Small horizontal progress bar.
struct Meter: View {
    var value: Double
    var color: Color
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.16))
                Capsule().fill(color).frame(width: max(height, g.size.width * CGFloat(min(max(value, 0), 1))))
                    .animation(.easeOut(duration: 0.5), value: value)
            }
        }
        .frame(height: height)
    }
}

/// Horizontal bar split into colored segments (values are absolute; `total` is the full width).
struct SegmentBar: View {
    var segments: [(Double, Color)]
    var total: Double
    var height: CGFloat = 10
    var body: some View {
        GeometryReader { g in
            HStack(spacing: 1.5) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, s in
                    Rectangle().fill(s.1).frame(width: max(0, g.size.width * CGFloat(s.0 / max(total, 1))))
                }
                Spacer(minLength: 0)
            }
            .background(Color.primary.opacity(0.08))
            .clipShape(Capsule())
        }
        .frame(height: height)
    }
}

/// A rounded section with an icon header.
struct Card<Content: View>: View {
    var title: String
    var icon: String
    var tint: Color
    var trailing: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(tint).font(.system(size: 12, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .semibold))
                Spacer()
                if let trailing {
                    Text(trailing).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            content
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
    }
}

/// Label above value.
struct Stat: View {
    var label: String
    var value: String
    var color: Color? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(color ?? .primary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Colored dot + label + value, for legends.
struct LegendItem: View {
    var color: Color; var label: String; var value: String
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 10, weight: .semibold)).monospacedDigit()
        }
    }
}

/// Behind-window blur for the transparent desktop widget.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var cornerRadius: CGFloat = 22
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = cornerRadius
        v.layer?.cornerCurve = .continuous
        v.layer?.masksToBounds = true
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = material
        v.layer?.cornerRadius = cornerRadius
    }
}
