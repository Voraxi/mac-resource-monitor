import SwiftUI
import AppKit

// MARK: - Palette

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

// MARK: - Type scale (macOS: 13 pt default, 10 pt minimum — typography.md)

extension Font {
    /// Card / section titles
    static let rmTitle = Font.system(size: 13, weight: .semibold)
    /// Primary numbers
    static let rmValue = Font.system(size: 13, weight: .semibold, design: .rounded)
    /// Large headline numbers
    static func rmHero(_ size: CGFloat = 22) -> Font { .system(size: size, weight: .bold, design: .rounded) }
    /// Secondary labels
    static let rmLabel = Font.system(size: 11, weight: .medium)
    /// Captions, footnotes (never below 10 pt)
    static let rmCaption = Font.system(size: 10)
}

// MARK: - HUD (desktop widget) text contrast

private struct HUDKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True inside the dark desktop widget, where `.secondary` is too faint over arbitrary wallpapers.
    var isHUD: Bool {
        get { self[HUDKey.self] }
        set { self[HUDKey.self] = newValue }
    }
}

/// Secondary / tertiary text styles that stay ≥ 4.5:1 on the widget's dark material.
struct SecondaryText: ViewModifier {
    @Environment(\.isHUD) private var hud
    var tertiary = false
    func body(content: Content) -> some View {
        if hud {
            content.foregroundStyle(Color.white.opacity(tertiary ? 0.6 : 0.74))
        } else if tertiary {
            content.foregroundStyle(.tertiary)
        } else {
            content.foregroundStyle(.secondary)
        }
    }
}

extension View {
    func secondaryText() -> some View { modifier(SecondaryText()) }
    func tertiaryText() -> some View { modifier(SecondaryText(tertiary: true)) }
}

// MARK: - Ring gauge

/// Circular gauge with value in the middle and a caption below.
struct Ring: View {
    var value: Double            // 0…1
    var color: Color
    var title: String
    var text: String
    var size: CGFloat = 56
    var symbol: String? = nil    // optional SF Symbol shown before the title (e.g. bolt for charging)
    var slice: Double? = nil     // optional highlighted part of value (AI apps share of RAM)
    var sliceColor: Color = Palette.ai
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().stroke(color.opacity(0.18), lineWidth: size * 0.11)
                Circle()
                    .trim(from: 0, to: max(0.002, min(1, value)))
                    .stroke(AngularGradient(colors: [color.opacity(0.65), color], center: .center),
                            style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: value)
                if let slice, slice > 0.005 {
                    Circle()
                        .trim(from: 0, to: min(slice, value))
                        .stroke(sliceColor, style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: slice)
                }
                Text(text)
                    .font(.system(size: max(11, size * 0.24), weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .padding(.horizontal, size * 0.14)
            }
            .frame(width: size, height: size)
            if !title.isEmpty {
                HStack(spacing: 3) {
                    if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
                    Text(title)
                }
                .font(.rmLabel)
                .lineLimit(1)
                .secondaryText()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.isEmpty ? "Gauge" : title)
        .accessibilityValue(text)
    }
}

// MARK: - Line charts

/// Faint baseline + two gridlines, so a chart without axes still has a sense of scale.
struct ChartGrid: View {
    var body: some View {
        GeometryReader { g in
            Path { p in
                for f in [1.0 / 3.0, 2.0 / 3.0] {
                    let y = g.size.height * f
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: g.size.width, y: y))
                }
            }
            .stroke(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
            Path { p in
                p.move(to: CGPoint(x: 0, y: g.size.height - 0.25))
                p.addLine(to: CGPoint(x: g.size.width, y: g.size.height - 0.25))
            }
            .stroke(Color.primary.opacity(0.18), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

/// Filled area line chart. Values oldest → newest.
struct Sparkline: View {
    var values: [Double]
    var color: Color
    var maxValue: Double? = nil
    var lineWidth: CGFloat = 1.5
    var showGrid = true
    /// Accessibility description, e.g. "CPU usage history".
    var label: String = "History"
    /// Formats values for the accessibility summary (default: percent of `maxValue` or raw).
    var format: ((Double) -> String)? = nil

    var body: some View {
        ZStack {
            if showGrid { ChartGrid() }
            SparklineShape(values: values, color: color, maxValue: maxValue, lineWidth: lineWidth)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(summary)
    }

    private var summary: String {
        let f = format ?? { v in maxValue == 1 ? Fmt.pct(v) : String(format: "%.1f", v) }
        return "now \(f(values.last ?? 0)), peak \(f(values.max() ?? 0))"
    }
}

private struct SparklineShape: View {
    var values: [Double]
    var color: Color
    var maxValue: Double?
    var lineWidth: CGFloat
    var body: some View {
        GeometryReader { g in
            let m = max(maxValue ?? (values.max() ?? 1), 0.000_001)
            let n = max(values.count - 1, 1)
            let inset = lineWidth / 2
            let h = g.size.height - inset
            let pts: [CGPoint] = values.enumerated().map {
                CGPoint(x: g.size.width * CGFloat($0.offset) / CGFloat(n),
                        y: inset + h * (1 - CGFloat(min(max($0.element, 0) / m, 1))))
            }
            ZStack {
                Path { p in
                    guard let f = pts.first, let l = pts.last else { return }
                    p.move(to: CGPoint(x: f.x, y: g.size.height))
                    pts.forEach { p.addLine(to: $0) }
                    p.addLine(to: CGPoint(x: l.x, y: g.size.height))
                    p.closeSubpath()
                }
                .fill(LinearGradient(colors: [color.opacity(0.34), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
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
    var label: String = "History"
    var aName: String = "first"
    var bName: String = "second"
    var format: (Double) -> String = { Fmt.rate($0) }

    /// Shared top of scale, exposed so callers can print a "peak" caption.
    static func scale(_ a: [Double], _ b: [Double]) -> Double { max(a.max() ?? 0, b.max() ?? 0, 1) }

    var body: some View {
        let m = Self.scale(a, b)
        ZStack {
            ChartGrid()
            SparklineShape(values: a, color: aColor, maxValue: m, lineWidth: 1.5)
            SparklineShape(values: b, color: bColor, maxValue: m, lineWidth: 1.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(aName) now \(format(a.last ?? 0)), \(bName) now \(format(b.last ?? 0)), peak \(format(m))")
    }
}

// MARK: - Bar chart

/// Vertical bar chart with optional labels under each bar; last bar highlighted.
struct BarChart: View {
    var values: [Double]
    var color: Color
    var labels: [String]? = nil
    var highlightLast = true
    var label: String = "Bar chart"
    var format: (Double) -> String = { Fmt.tokens($0) }

    var body: some View {
        let m = max(values.max() ?? 0, 0.000_001)
        VStack(spacing: 3) {
            ZStack(alignment: .bottom) {
                ChartGrid()
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                        GeometryReader { g in
                            VStack {
                                Spacer(minLength: 0)
                                UnevenRoundedRectangle(topLeadingRadius: 2.5, topTrailingRadius: 2.5)
                                    .fill(color.opacity(highlightLast && i == values.count - 1 ? 1 : 0.55))
                                    .frame(height: v > 0 ? max(2, g.size.height * CGFloat(v / m)) : 0)
                            }
                        }
                    }
                }
            }
            if let labels {
                HStack(spacing: 3) {
                    ForEach(Array(labels.prefix(values.count).enumerated()), id: \.offset) { _, l in
                        Text(l).font(.rmCaption).tertiaryText().lineLimit(1).frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(summary)
    }

    private var summary: String {
        let total = values.reduce(0, +)
        guard let i = values.indices.max(by: { values[$0] < values[$1] }) else { return "no data" }
        let at = labels.flatMap { i < $0.count ? " on \($0[i])" : nil } ?? ""
        return "total \(format(total)), highest \(format(values[i]))\(at)"
    }
}

// MARK: - Bars

/// Small horizontal progress bar.
struct Meter: View {
    var value: Double
    var color: Color
    var height: CGFloat = 6
    var label: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.18))
                Capsule().fill(color).frame(width: max(height, g.size.width * CGFloat(min(max(value, 0), 1))))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: value)
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label ?? "Level")
        .accessibilityValue(Fmt.pct(value))
        .accessibilityHidden(label == nil)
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
        .accessibilityHidden(true) // the legend next to it carries the values
    }
}

// MARK: - Layout pieces

enum Metrics {
    static let cardPadding: CGFloat = 12
    static let cardSpacing: CGFloat = 10
    static let cardRadius: CGFloat = 12
    static let widgetRadius: CGFloat = 22
}

/// A rounded section with an icon header.
struct Card<Content: View>: View {
    var title: String
    var icon: String
    var tint: Color
    var trailing: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(tint).font(.system(size: 12, weight: .semibold))
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(title).font(.rmTitle)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let trailing {
                    Text(trailing).font(.rmLabel).secondaryText().monospacedDigit().lineLimit(1)
                }
            }
            content
        }
        .padding(Metrics.cardPadding)
        .background(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).fill(Color.primary.opacity(0.05)))
        .accessibilityElement(children: .contain)
    }
}

/// Label above value.
struct Stat: View {
    var label: String
    var value: String
    var color: Color? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.rmLabel).secondaryText().lineLimit(1)
            Text(value).font(.rmValue).monospacedDigit()
                .foregroundStyle(color ?? .primary).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Colored dot + label + value, for legends.
struct LegendItem: View {
    var color: Color; var label: String; var value: String
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(label).font(.rmLabel).secondaryText()
            Text(value).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Borderless icon button with a 24 pt hit area, hover highlight, tooltip and accessibility label.
struct IconButton: View {
    var symbol: String
    var help: String
    var action: () -> Void
    var body: some View {
        Button(action: action) { HoverIcon(symbol: symbol) }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(help)
    }
}

/// The visual part of `IconButton`, reusable inside other controls (e.g. SettingsLink).
struct HoverIcon: View {
    var symbol: String
    @State private var hovering = false
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(hovering ? Color.primary : Color.secondary)
            .frame(width: 26, height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.1 : 0)))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// Behind-window blur for the transparent desktop widget.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var cornerRadius: CGFloat = Metrics.widgetRadius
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
