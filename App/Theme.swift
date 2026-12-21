import SwiftUI

/// The whole visual vocabulary. Views use these values, never their own numbers.
/// Color means state only (accent = selected or next, orange = needs a decision, red = conflict, green = decided);
/// what kind a node is shows by the shape of its mark.
enum Theme {
    // Surfaces, darkest to lightest, and the one hairline.
    static let bg = Color(red: 0.055, green: 0.06, blue: 0.075)
    static let panel = Color(red: 0.09, green: 0.1, blue: 0.12)
    static let raised = Color(red: 0.13, green: 0.14, blue: 0.17)
    static let stroke = Color.white.opacity(0.1)
    static let fill = Color.white.opacity(0.06)     // hover, chips, quiet buttons
    static let fillStrong = Color.white.opacity(0.11)

    // State colors: the only hues in the app.
    static let accent = Color.accentColor
    static let accentFill = Color.accentColor.opacity(0.18)   // selected rows, picked answers, chips
    static let needs = Color.orange
    static let conflict = Color(red: 1.0, green: 0.42, blue: 0.42)
    static let done = Color(red: 0.35, green: 0.82, blue: 0.5)

    // Type: five sizes.
    static let small: CGFloat = 11, body: CGFloat = 13, title: CGFloat = 15, heading: CGFloat = 20, display: CGFloat = 28
    // Spacing: steps of 4.
    static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24
    // Corners: three radii. Chips and rows are 24–26 tall, so rChip makes them pills, as in onboarding.
    static let rChip: CGFloat = 13, rCard: CGFloat = 16, rPanel: CGFloat = 20
    /// Big titles: bold and tightly tracked, the onboarding voice.
    static let tracking: CGFloat = -0.6
    // Fixed chrome heights.
    static let toolbarH: CGFloat = 40, statusH: CGFloat = 26
}

extension Font {
    static func tt(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}

extension View {
    /// The one shadow, only for things that float over the map.
    func floating() -> some View { shadow(color: .black.opacity(0.4), radius: 16, y: 6) }
    /// A frosted card over the aurora, with the hairline: the surface of every panel, popover and card.
    func card(_ r: CGFloat = Theme.rCard, fill: AnyShapeStyle = AnyShapeStyle(.ultraThinMaterial)) -> some View {
        background(RoundedRectangle(cornerRadius: r).fill(fill)).overlay(RoundedRectangle(cornerRadius: r).stroke(Theme.stroke))
    }
}

/// The primary action: a gradient pill with a soft glow, the small sibling of onboarding's BigButton.
struct GlowButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent
    var ink: Color = .white
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.tt(Theme.small, .semibold)).foregroundStyle(ink)
            .padding(.horizontal, Theme.m).frame(minHeight: 24)
            .background(Capsule().fill(tint.gradient))
            .shadow(color: tint.opacity(enabled ? 0.4 : 0), radius: 10, y: 2)
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .contentShape(Capsule())
    }
}

extension ButtonStyle where Self == GlowButtonStyle {
    static var glow: GlowButtonStyle { GlowButtonStyle() }
    static func glow(_ tint: Color, ink: Color = .white) -> GlowButtonStyle { GlowButtonStyle(tint: tint, ink: ink) }
}

extension NodeKind {
    var label: String { rawValue.capitalized }
    /// Shape names a kind; filled means decided.
    var shape: String {
        switch self {
        case .question: return "circle"
        case .option: return "diamond"
        case .constraint: return "square"
        case .term: return "hexagon"
        case .risk: return "triangle"
        case .example: return "seal"
        }
    }
}

extension LinkKind {
    var color: Color {
        switch self {
        case .requires: return Theme.needs
        case .excludes: return Theme.conflict
        case .implies: return .secondary
        }
    }
    var verb: String { rawValue }
    /// The same link read from its other end: "required by".
    var passive: String {
        switch self { case .requires: return "required by"; case .excludes: return "excluded by"; case .implies: return "implied by" }
    }
}

/// A node's mark: its kind by shape, its state by fill and color.
struct Glyph: View {
    let node: ThoughtNode
    var issue: Issue.Kind? = nil
    var size: CGFloat = Theme.small
    var body: some View {
        let decided = node.clarity == .decided
        let color: Color = issue == .conflict ? Theme.conflict : issue == .needsDecision ? Theme.needs
            : decided ? Theme.done : .secondary
        Image(systemName: node.kind.shape + (decided ? ".fill" : ""))
            .font(.system(size: size * 0.85, weight: .semibold)).foregroundStyle(color)
            .frame(width: size + 2, height: size + 2)
            .help(node.kind.label + (decided ? ", decided" : ""))
            .accessibilityLabel(node.kind.label + (issue == .conflict ? ", conflict" : issue == .needsDecision ? ", needs a decision" : decided ? ", decided" : ""))
    }
}

/// Text with its bare URLs made clickable.
func linked(_ s: String) -> AttributedString {
    var a = AttributedString(s)
    guard let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return a }
    for m in d.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
        if let r = Range(m.range, in: a), let url = m.url { a[r].link = url }
    }
    return a
}

/// Quadratic edge whose endpoints animate, so branches glide when the layout changes.
struct EdgeShape: Shape {
    var from: CGPoint
    var to: CGPoint
    var bow: CGFloat = 0.12
    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
        get { AnimatablePair(from.animatableData, to.animatableData) }
        set { from.animatableData = newValue.first; to.animatableData = newValue.second }
    }
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: from)
        let mid = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        let dx = to.x - from.x, dy = to.y - from.y
        p.addQuadCurve(to: to, control: CGPoint(x: mid.x - dy * bow, y: mid.y + dx * bow))
        return p
    }
}

/// Horizontal S-curve for tree edges (side of parent to side of child); endpoints animate with the layout.
struct TreeEdge: Shape {
    var from: CGPoint
    var to: CGPoint
    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
        get { AnimatablePair(from.animatableData, to.animatableData) }
        set { from.animatableData = newValue.first; to.animatableData = newValue.second }
    }
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let mx = (from.x + to.x) / 2
        p.move(to: from)
        p.addCurve(to: to, control1: CGPoint(x: mx, y: from.y), control2: CGPoint(x: mx, y: to.y))
        return p
    }
}

struct Pulse: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false
    func body(content: Content) -> some View {
        content.opacity(on || reduceMotion ? 1 : 0.45)
            .onAppear { if !reduceMotion { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { on = true } } }
    }
}

/// One expanding, fading ring around a node: a decision landing, or a consequence it reached.
struct RippleRing: View {
    let color: Color
    var delay = 0.0
    @State private var on = false
    var body: some View {
        Capsule().stroke(color, lineWidth: 2)
            .shadow(color: color, radius: 8)
            .scaleEffect(on ? 1.25 : 1).opacity(on ? 0 : 0.9)
            .onAppear { withAnimation(.easeOut(duration: 0.9).delay(delay)) { on = true } }
    }
}

/// A slow light sweep across a row that is still being written.
struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var x: CGFloat = -0.6
    func body(content: Content) -> some View {
        content.overlay {
            if !reduceMotion {
                GeometryReader { g in
                    LinearGradient(colors: [.clear, .white.opacity(0.22), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: g.size.width * 0.5).offset(x: x * g.size.width)
                }
                .clipShape(Capsule()).allowsHitTesting(false)
                .onAppear { withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { x = 1.1 } }
            }
        }
    }
}

/// A spark that runs from a just-decided node back along its branch to the idea, one edge after another.
struct PathSpark: View {
    let edges: [(CGPoint, CGPoint)]   // (parent end, child end), ordered from the decided node up to the idea
    var body: some View {
        ZStack {
            ForEach(edges.indices, id: \.self) { i in SparkEdge(from: edges[i].0, to: edges[i].1, delay: 0.15 + Double(i) * 0.2) }
        }
    }
}

private struct SparkEdge: View {
    let from: CGPoint, to: CGPoint, delay: Double
    @State private var t: CGFloat = 1.3   // head position along the edge: 1 = the child end, 0 = the parent end
    var body: some View {
        TreeEdge(from: from, to: to)
            .trim(from: min(1, max(0, t - 0.3)), to: min(1, max(0, t)))
            .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .shadow(color: Theme.accent, radius: 6)
            .onAppear { withAnimation(.easeIn(duration: 0.25).delay(delay)) { t = 0 } }
    }
}
