import SwiftUI

/// A node on the map: one borderless row. Mark (kind by shape, state by color), title, your answer, then small
/// marks for links, folded children and branch progress. Details show on hover; acting happens in the dock.
struct NodeView: View {
    let node: ThoughtNode
    let selected: Bool
    let far: Bool            // zoomed out: just the mark and a larger title
    let issues: [Issue]
    var links = 0
    var folded: Int? = nil
    var progress: (decided: Int, total: Int)? = nil   // top-level branches only
    var isNew = false
    var sealed = false       // a complete top-level branch, folded and closed
    @EnvironmentObject var thinker: Thinker
    @State private var hover = false

    private var issue: Issue.Kind? {
        issues.contains { $0.kind == .conflict } ? .conflict : issues.contains { $0.kind == .needsDecision } ? .needsDecision : nil
    }

    var body: some View {
        HStack(spacing: Theme.s - 2) {
            Glyph(node: node, issue: issue, size: far ? Theme.title : Theme.small)
            Text(node.name).font(.tt(far ? Theme.heading : Theme.body, far || selected ? .semibold : .medium))
                .lineLimit(1).truncationMode(.tail).layoutPriority(1)
            if !far, let a = node.answer {
                Text("→ \(a)").font(.tt(Theme.body)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if !far { marks }
        }
        // The row moves with the map, but what's inside it (an answer, a mark) cuts in, so nothing fades over the move.
        .transaction { $0.animation = nil }
        .minimumScaleFactor(0.6)
        .padding(.horizontal, Theme.s)
        .frame(height: TreeLayout.rowHeight)
        // Onboarding's pill: frosted, a brighter hairline on hover, accent fill, stroke and glow when selected.
        .background(Capsule().fill(selected ? AnyShapeStyle(Theme.accentFill) : AnyShapeStyle(.ultraThinMaterial)))
        .overlay(Capsule().stroke(selected ? Theme.accent : .white.opacity(hover ? 0.2 : 0.09), lineWidth: selected ? 1.5 : 1))
        .shadow(color: selected ? Theme.accent.opacity(0.45) : .clear, radius: 12)
        .contentShape(Capsule())
        .modifier(OptionalShimmer(on: isNew))
        .onHover { hover = $0; if $0 { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
        .onDisappear { if hover { NSCursor.pop() } }
        .help(tooltip)
        // One button to VoiceOver, with the fold mark as an action.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tooltip)
        .accessibilityValue(node.byAI ? "Chosen by the AI, not reviewed" : node.clarity == .decided ? "Decided" : "")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { thinker.selected = selected ? nil : node.id }
        .accessibilityActions {
            if thinker.idea?.actions(for: node.id).contains(.fold) == true { Button("Fold or open branch") { thinker.toggleBranch(node.id) } }
        }
    }

    @ViewBuilder private var marks: some View {
        HStack(spacing: Theme.xs + 2) {
            if node.byAI { Text("AI").foregroundStyle(Theme.accent).help("The AI chose this. Review it in the dock.") }
            if sealed, let p = progress {
                Text(p.total > 1 ? "✓ \(p.total) settled" : "✓").foregroundStyle(Theme.done).help("Complete. Reopen it from the dock or right-click.")
            } else if let p = progress, p.total > 1 {
                HStack(spacing: 3) {
                    Capsule().fill(Theme.fillStrong).frame(width: 22, height: 3)
                        .overlay(alignment: .leading) { Capsule().fill(Theme.done).frame(width: 22 * CGFloat(p.decided) / CGFloat(p.total), height: 3) }
                    Text("\(p.decided)/\(p.total)")
                }.help("\(p.decided) of \(p.total) decided in this branch")
            }
            if links > 0 { Text("⇄\(links)").help("\(links) dependenc\(links == 1 ? "y" : "ies")") }
            if let f = folded {
                Button("+\(f)") { thinker.toggleBranch(node.id) }.buttonStyle(.plain).foregroundStyle(.primary)
                    .help("Open this branch (C)")
            }
            if isNew { Circle().fill(Theme.accent).frame(width: 6, height: 6).help("Just written") }
        }
        .font(.tt(Theme.small, .medium).monospacedDigit()).foregroundStyle(.secondary)
        .lineLimit(1).fixedSize()
    }

    private var tooltip: String {
        var t = "\(node.kind.label): \(node.title)"   // the full question; the row shows the short name
        if let a = node.answer { t += "\nYour answer: \(a)" }
        if !node.detail.isEmpty { t += "\n\n\(node.detail)" }
        for i in issues { t += "\n\n\(i.message)" }
        return t
    }
}

private struct OptionalShimmer: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { if on { content.modifier(Shimmer()) } else { content } }
}
