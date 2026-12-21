import SwiftUI

/// The brief as it grows, against the right edge of the window: what it is, what you decided, what to check, and
/// what's still open. When nothing is left to decide it says so and offers the one thing to do next.
struct ThoughtBubbleView: View {
    @EnvironmentObject var thinker: Thinker
    @State private var tab = Tab.brief
    enum Tab: String, CaseIterable { case brief = "Brief", glossary = "Glossary", render = "Render", table = "Table" }

    var body: some View {
        let idea = thinker.idea
        VStack(alignment: .leading, spacing: Theme.m) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().controlSize(.small)

            if tab == .table {
                TableTranscript()
            } else if let idea, let card = idea.card {
                if !idea.versions.isEmpty {
                    Text("Version \(idea.versions.count + 1) · building on v\(idea.versions.count)")
                        .font(.tt(Theme.small, .medium)).foregroundStyle(.secondary)
                }
                Text(card.title.isEmpty ? idea.title : card.title).font(.tt(Theme.display, .bold)).tracking(Theme.tracking).lineLimit(2)
                progress(idea)
                switch tab {
                case .brief: brief(card, idea)
                case .glossary: glossary(card, idea)
                case .render: render(card)
                case .table: EmptyView()
                }
            } else {
                Text("No brief yet. It appears after the first turn.").font(.tt(Theme.body)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.l)
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: thinker.tableLive, initial: true) { _, live in if live { tab = .table } }
        // A floating frosted panel, like onboarding's cards, not a sidebar wall.
        .card(Theme.rPanel)
        .floating()
        .padding(.top, Theme.toolbarH).padding([.trailing, .bottom], Theme.m)
    }

    /// Three states, in order: everything settled (make a version), the AI's choices waiting, or still open (finish it).
    @ViewBuilder private func progress(_ idea: Idea) -> some View {
        let d = idea.decidedCount, o = idea.openCount, pending = idea.pendingAI
        if idea.isComplete {
            box(Theme.done) {
                Text("Complete").font(.tt(Theme.body, .semibold)).foregroundStyle(Theme.done)
                Text("Nothing is left open. Hand it off to an AI to build, or save it as version \(idea.versions.count + 1) and start the next round from it.")
                    .font(.tt(Theme.small)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Theme.s) {
                    // The payoff first: what you take away. Making a version restarts the cycle.
                    Button { Export.handoff(thinker) } label: { Label("Hand off to AI", systemImage: "shippingbox") }
                        .buttonStyle(.glow)
                        .help("A folder with PROMPT.md for any AI, the full brief, a shareable page and the idea file")
                    Button("Make version \(idea.versions.count + 1)") { thinker.makeVersion() }
                        .buttonStyle(.glow(Theme.done, ink: .black)).disabled(!thinker.canAct)
                }.controlSize(.small)
            }
        } else if !pending.isEmpty {
            box(Theme.accent) {
                Text("The AI decided \(pending.count) thing\(pending.count == 1 ? "" : "s")").font(.tt(Theme.body, .semibold))
                Text("They count as open until you keep them. Review each, or accept them all.")
                    .font(.tt(Theme.small)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Theme.s) {
                    Button("Accept all") { thinker.acceptAI() }.buttonStyle(.glow)
                    Button("Review") { thinker.selected = pending.first?.id }
                }.controlSize(.small)
            }
        } else {
            VStack(alignment: .leading, spacing: Theme.s) {
                HStack(spacing: Theme.s) {
                    GeometryReader { g in
                        Capsule().fill(Theme.fillStrong)
                            .overlay(alignment: .leading) { Capsule().fill(Theme.done).frame(width: d + o == 0 ? 0 : g.size.width * CGFloat(d) / CGFloat(d + o)) }
                    }.frame(height: 4)
                    Text("\(d) of \(d + o) decided").font(.tt(Theme.small).monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                }
                HStack(spacing: Theme.m) {
                    Button { thinker.finishWithAI() } label: { Label("Finish with AI", systemImage: "sparkles") }
                        .buttonStyle(.glow).disabled(!thinker.canAct)
                        .help("The AI settles everything still open and adds nothing new. You review its choices.")
                    Button("Accept suggested answers") { thinker.fillSuggested() }
                        .buttonStyle(.plain).font(.tt(Theme.small, .medium)).foregroundStyle(Theme.accent)
                        .help("Instant: each open question takes its first suggestion, for you to review.")
                }
            }
        }
    }

    private func box<C: View>(_ tint: Color, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: Theme.s) { c() }
            .padding(Theme.m).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.rCard).fill(tint.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: Theme.rCard).stroke(tint.opacity(0.3)))
    }

    private func brief(_ card: Card, _ idea: Idea) -> some View {
        let decided = idea.visible.filter { $0.clarity == .decided }
        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.l) {
                Text(card.summary).font(.tt(Theme.body)).lineSpacing(5).textSelection(.enabled)
                if !decided.isEmpty {
                    section("Decided") {
                        Grid(alignment: .topLeading, horizontalSpacing: Theme.s, verticalSpacing: Theme.s - 2) {
                            ForEach(decided) { n in
                                GridRow {
                                    Text(n.title).foregroundStyle(.secondary)
                                    HStack(alignment: .firstTextBaseline, spacing: Theme.xs + 2) {
                                        Text(n.answer ?? (n.kind == .option ? "Picked" : n.kind == .example ? "Kept" : "Accepted")).foregroundStyle(.primary)
                                        if n.byAI { Text("AI").font(.tt(Theme.small, .medium)).foregroundStyle(Theme.accent).help("The AI chose this. Keep it or change it.") }
                                    }
                                }
                                .onTapGesture { thinker.selected = n.id }
                            }
                        }.font(.tt(Theme.body))
                    }
                }
                if !card.claims.isEmpty {
                    section("Check each claim") { ForEach(card.claims) { c in ClaimRow(claim: c, wrong: idea.corrections.contains(c.text)) } }
                }
                if let next = thinker.next, let n = idea.node(next.node) {
                    section("Still open · \(idea.openCount)") {
                        Button { thinker.nextDecision() } label: { Text("Next: \(n.title)").multilineTextAlignment(.leading) }
                            .buttonStyle(.plain).font(.tt(Theme.body)).foregroundStyle(Theme.accent)
                    }
                }
                if !idea.versions.isEmpty {
                    section("Earlier versions") {
                        ForEach(idea.versions.reversed()) { v in
                            Text("v\(v.number) · \(v.title)").font(.tt(Theme.body)).help(v.decisions.joined(separator: "\n"))
                        }
                    }
                }
                HStack(spacing: Theme.m) {
                    Button("Explain it back") { thinker.explainBack() }
                    Button("Pre-mortem") { thinker.premortem() }
                }
                .buttonStyle(.plain).font(.tt(Theme.small, .medium)).foregroundStyle(Theme.accent).disabled(!thinker.canAct)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: Theme.s - 2) {
            Text(title).font(.tt(Theme.small, .semibold)).foregroundStyle(.secondary)
            c()
        }
    }

    private func glossary(_ card: Card, _ idea: Idea) -> some View {
        let mine = idea.visible.filter { $0.kind == .term && $0.answer != nil }
        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.m) {
                if card.glossary.isEmpty && mine.isEmpty { Text("No terms yet.").foregroundStyle(.secondary) }
                ForEach(mine) { n in term("\(n.title) · yours", n.answer ?? "") }
                ForEach(card.glossary) { g in term(g.term, g.definition) }
            }.font(.tt(Theme.body)).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func term(_ t: String, _ d: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t).fontWeight(.semibold)
            Text(d).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func render(_ card: Card) -> some View {
        if let html = card.renderHTML {
            Text(card.stage == "wireframe" ? "Wireframe · sharpens as you decide" : "Mock · reflects what you decided")
                .font(.tt(Theme.small)).foregroundStyle(.secondary)
            HTMLView(html: html).clipShape(RoundedRectangle(cornerRadius: Theme.rCard)).frame(maxHeight: .infinity)
        } else {
            Text("Nothing to see yet. A render appears when the idea becomes something visible, like a screen or a component.")
                .foregroundStyle(.secondary).font(.tt(Theme.body))
        }
    }
}

/// A claim; the thumb says it's wrong (the next turn fixes it). Click to see what it rests on.
private struct ClaimRow: View {
    @EnvironmentObject var thinker: Thinker
    let claim: Claim
    let wrong: Bool
    @State private var hover = false
    var body: some View {
        HStack(alignment: .top, spacing: Theme.s - 2) {
            Text(claim.text).font(.tt(Theme.body)).strikethrough(wrong).foregroundStyle(wrong ? .secondary : .primary)
                .onTapGesture { if let first = claim.nodes.first { thinker.selected = first } }
            Spacer(minLength: 0)
            if !wrong {   // always there for VoiceOver; quiet until you hover
                Button { thinker.markWrong(claim) } label: { Label("Mark as wrong", systemImage: "hand.thumbsdown").labelStyle(.iconOnly) }
                    .buttonStyle(.borderless).opacity(hover ? 1 : 0.35).help("That's wrong: the next turn will fix it")
            }
        }
        .onHover { hover = $0 }
    }
}
