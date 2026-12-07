import SwiftUI

// Small, purposeful motion (HIG motion.md: brief, cancellable, optional).
// Every effect here is skipped when Reduce Motion is on.

/// Fade + rise in the first time a view appears, briefly staggered by `index`.
/// Plays once per view lifetime (HIG motion.md: avoid motion on frequent interactions such
/// as reopening the panel); total ≤ 0.3 s including stagger. Skipped with Reduce Motion.
struct AppearIn: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        let visible = shown || reduceMotion
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible ? 0 : 6)
            .onAppear {
                guard !reduceMotion, !shown else { return }
                withAnimation(.spring(response: 0.28, dampingFraction: 0.9).delay(Double(min(index, 6)) * 0.02)) {
                    shown = true
                }
            }
    }
}

/// Digits roll to the new value instead of jumping.
struct NumericRoll<V: Equatable>: ViewModifier {
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .identity : .numericText())
            .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: value)
    }
}

/// Slight lift on pointer hover, for clickable tiles.
struct HoverLift: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover = false
    func body(content: Content) -> some View {
        content
            .scaleEffect(hover && !reduceMotion ? 1.012 : 1)
            .shadow(color: .black.opacity(hover ? 0.18 : 0), radius: hover ? 10 : 0, y: hover ? 4 : 0)
            .animation(.spring(response: 0.28, dampingFraction: 0.8), value: hover)
            .onHover { hover = $0 }
    }
}

extension View {
    func appearIn(_ index: Int) -> some View { modifier(AppearIn(index: index)) }
    func numericRoll<V: Equatable>(_ value: V) -> some View { modifier(NumericRoll(value: value)) }
    func hoverLift() -> some View { modifier(HoverLift()) }
}

/// Power-flow arrow: chevrons light up in sequence in the direction energy moves.
/// Uses an SF Symbol effect, which Core Animation runs, so it costs almost no CPU.
struct FlowChevrons: View {
    var pointsRight = true
    var active: Bool
    var color: Color = .primary
    var size: CGFloat = 12
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var onScreen = false   // repeating effects pause while the panel/window is hidden

    var body: some View {
        Image(systemName: pointsRight ? "chevron.right.2" : "chevron.left.2")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(active ? color : Color.primary.opacity(0.18))
            .symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeating,
                          isActive: active && onScreen && !reduceMotion)
            .onAppear { onScreen = true }
            .onDisappear { onScreen = false }
            .accessibilityHidden(true)
    }
}
