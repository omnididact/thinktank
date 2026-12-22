import SwiftUI

/// The one place you decide. With a node selected on the map, its card sits here; otherwise the next follow-up
/// question does. It carries only the decision: typing goes in the composer below, everything else is in ⌘K.
struct FollowUpView: View {
    @EnvironmentObject var thinker: Thinker
    @State private var hidden = false

    var body: some View {
        if let idea = thinker.idea, let id = thinker.selected, let n = idea.node(id), n.state != .archived {
            NodeCard(node: n, reason: thinker.next?.node == id ? thinker.next?.reason : nil)
                .id(n.id)
                .transition(.identity)   // a hard swap: two cards dissolving through each other looks cheap
        } else if let idea = thinker.idea, idea.turns > 0 {
            let total = thinker.questionCount
            Group {
                if idea.enough {
                    pill("Questions paused.", action: "Ask me more") { thinker.askMore() }
                } else if hidden {
                    Button { hidden = false } label: {
                        Text(total == 0 ? "Show questions" : "\(total) question\(total == 1 ? "" : "s") waiting")
                    }.buttonStyle(.plain).font(.tt(Theme.small, .medium)).foregroundStyle(.secondary).dockSection()
                } else if let q = thinker.followUp {
                    QuestionCard(question: q, total: total, parent: q.parent.flatMap { idea.node($0)?.title }, hide: { hidden = true })
                        .id(q.id)
                } else {
                    pill("No open questions.", action: "Ask me more") { thinker.askMore() }
                }
            }
            .transition(.identity)
        }
    }

    private func pill(_ text: String, action: String, run: @escaping () -> Void) -> some View {
        HStack(spacing: Theme.s) {
            Text(text).foregroundStyle(.secondary)
            Button(action, action: run).buttonStyle(.plain).foregroundStyle(Theme.accent).disabled(!thinker.canAct)
        }.font(.tt(Theme.small, .medium)).dockSection()
    }
}

/// The dock's top half; the composer is the bottom half of the same panel.
private extension View {
    func dockSection() -> some View {
        padding(.horizontal, Theme.l).padding(.top, Theme.m).padding(.bottom, Theme.s)
            .frame(width: 600, alignment: .leading)
    }
}

/// Numbered answer rows; checkboxes and Done when several can apply. Your own words go in the composer.
private struct Answers: View {
    @EnvironmentObject var thinker: Thinker
    let node: ThoughtNode
    @State private var picks: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(node.shown(shuffle: thinker.shuffleChoices).enumerated()), id: \.offset) { i, c in
                let on = picks.contains(c)
                Button {
                    if !node.multi { thinker.choose(node.id, c) }
                    else if on { picks.removeAll { $0 == c } } else { picks.append(c) }
                } label: {
                    HStack(spacing: Theme.s) {
                        if node.multi {
                            Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(on ? Theme.accent : .secondary)
                        } else {
                            Text("\(i + 1)").font(.tt(Theme.small, .semibold).monospacedDigit()).foregroundStyle(.secondary).frame(width: 12)
                        }
                        Text(c).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .font(.tt(Theme.body))
                    .padding(.horizontal, Theme.s).padding(.vertical, Theme.xs).frame(minHeight: 26)
                    .background(RoundedRectangle(cornerRadius: Theme.rChip).fill(on ? Theme.accentFill : Theme.fill))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                .help(node.multi ? "Toggle" : "Answer (\(i + 1))")
            }
            HStack {
                Text(node.choices.isEmpty ? "Type your answer below." : "Or type your own below.")
                    .font(.tt(Theme.small)).foregroundStyle(.secondary)
                Spacer()
                if node.multi && !picks.isEmpty {
                    Button("Done") { thinker.choose(node.id, picks.joined(separator: "; ")) }
                        .buttonStyle(.glow).controlSize(.small)
                }
            }.padding(.top, 2)
        }
    }
}

/// Kind, and where it came from, in one quiet line.
private struct Header<Trailing: View>: View {
    let node: ThoughtNode
    let extra: String?
    @ViewBuilder let trailing: () -> Trailing
    var body: some View {
        HStack(spacing: Theme.s - 2) {
            Glyph(node: node)
            Text(([node.kind.label] + [extra].compactMap { $0 }).joined(separator: " · ")).lineLimit(1)
            Spacer()
            trailing()
        }
        .font(.tt(Theme.small, .medium)).foregroundStyle(.secondary)
    }
}

private struct QuestionCard: View {
    @EnvironmentObject var thinker: Thinker
    let question: ThoughtNode
    let total: Int
    let parent: String?
    let hide: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s) {
            Header(node: question, extra: [total > 1 ? "\(total - 1) more after this" : nil, parent.map { "about \($0)" }]
                .compactMap { $0 }.joined(separator: " · ").nilIfEmpty) {
                Button("Skip") { thinker.skip(question.id) }.help("Come back to it later")
                Button("Enough") { thinker.enoughQuestions() }
                    .help("Stop asking. The AI keeps building from what you've said; ask for more any time.")
                Button { hide() } label: { Label("Hide questions", systemImage: "chevron.down").labelStyle(.iconOnly) }.help("Hide questions")
            }
            .buttonStyle(.plain)
            Text(question.title).font(.tt(Theme.title, .semibold)).fixedSize(horizontal: false, vertical: true)
                .onTapGesture { thinker.selected = question.id }
                .accessibilityAddTraits(.isButton).accessibilityAction { thinker.selected = question.id }.help("Show it on the map")
            if !question.detail.isEmpty {
                Text(linked(question.detail)).font(.tt(Theme.small)).foregroundStyle(.secondary).lineLimit(2)
            }
            Answers(node: question)
        }
        .dockSection()
    }
}

/// The selected node: what it is, why now, and the one-click way to settle it.
private struct NodeCard: View {
    @EnvironmentObject var thinker: Thinker
    let node: ThoughtNode
    let reason: String?   // set when "Next decision" brought you here

    /// This node's consequences, minus the one the "Next decision" reason already says.
    private var issues: [Issue] { thinker.issues.filter { $0.node == node.id && reason?.contains($0.message) != true } }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s) {
            Header(node: node, extra: [node.lens, node.cause].compactMap { $0 }.joined(separator: " · ").nilIfEmpty) {
                Button { thinker.commanding = true } label: { Text("More  ⌘K") }.help("Go deeper, alternatives, simplify…")
                Button { thinker.selected = nil } label: { Label("Back to the questions", systemImage: "xmark").labelStyle(.iconOnly) }.help("Back to the questions (Esc)")
            }
            .buttonStyle(.plain)
            if let reason {
                Text(reason).font(.tt(Theme.small, .medium)).foregroundStyle(Theme.accent)
            }
            Text(node.title).font(.tt(Theme.title, .semibold)).fixedSize(horizontal: false, vertical: true)
            if !node.detail.isEmpty {
                Text(linked(node.detail)).font(.tt(Theme.small)).foregroundStyle(.secondary).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            ForEach(issues) { i in
                Text(i.message).font(.tt(Theme.small)).foregroundStyle(i.kind == .conflict ? Theme.conflict : Theme.needs)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if can.contains(.reject) {
                aiChoice
            } else {
                decision
            }
            if let idea = thinker.idea, case let top = idea.top(of: node.id), idea.sealed.contains(top) {
                HStack(spacing: Theme.s) {
                    Label("This branch is complete", systemImage: "checkmark.seal").foregroundStyle(Theme.done)
                    Button("Reopen") { thinker.reopen(top) }.buttonStyle(.plain).foregroundStyle(Theme.accent)
                        .help("Let it grow and change again. It seals once it's complete again.")
                }.font(.tt(Theme.small, .medium))
            }
            links
        }
        .dockSection()
    }

    private var can: [NodeAction] { thinker.idea?.actions(for: node.id) ?? [] }

    /// The AI settled this for you; it stays unfinished until you keep it or change it.
    private var aiChoice: some View {
        VStack(alignment: .leading, spacing: Theme.s - 2) {
            Text("The AI chose: " + (node.answer ?? (node.kind == .option ? "pick this" : "accept this")))
                .font(.tt(Theme.body, .medium))
            if let r = node.reason { Text(r).font(.tt(Theme.small)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: Theme.s) {
                Button("Keep it") { thinker.affirm(node.id) }.buttonStyle(.glow).help("Make it your decision (K)")
                Button("Change") { thinker.rejectAI(node.id) }.help("Undo the AI's choice and decide yourself")
            }.controlSize(.small)
        }
    }

    @ViewBuilder private var decision: some View {
        if can.contains(.choose) {
            Answers(node: node)
        } else if can.contains(.clearAnswer), let a = node.answer {
            HStack {
                Label(a, systemImage: "checkmark").font(.tt(Theme.body, .medium)).foregroundStyle(Theme.done)
                Spacer()
                Button("Change") { thinker.answer(node.id, nil) }.buttonStyle(.plain).font(.tt(Theme.small)).foregroundStyle(.secondary)
            }
        } else if can.contains(.affirm) {
            switch node.kind {
            case .option: buttons(node.state == .kept ? "Unpick" : "Pick", "Not this")
            case .constraint, .risk: buttons(node.state == .kept ? "Undo" : "Accept", node.kind == .risk ? "Ignore" : "Not this")
            case .example: buttons(node.state == .kept ? "Unkeep" : "Keep", "Set aside")
            case .question, .term: EmptyView()   // answered, not affirmed
            }
        }
    }

    private func buttons(_ yes: String, _ no: String) -> some View {
        HStack(spacing: Theme.s) {
            // Already settled: taking it back is a quiet button, not the main action.
            if node.state == .kept { Button(yes) { thinker.affirm(node.id) }.help("\(yes) (K)") }
            else { Button(yes) { thinker.affirm(node.id) }.buttonStyle(.glow).help("\(yes) (K)") }
            Button(no) { thinker.archive(node.id) }.help("\(no) (F)")
        }.controlSize(.small)
    }

    @ViewBuilder private var links: some View {
        let ls = (thinker.idea?.links ?? []).filter { ($0.from == node.id || $0.to == node.id) && $0.status != .rejected }
        ForEach(ls) { l in
            let otherID = l.from == node.id ? l.to : l.from
            HStack(spacing: Theme.s - 2) {
                Text(l.from == node.id ? l.kind.verb : l.kind.passive).foregroundStyle(l.kind.color)
                Button(thinker.idea?.node(otherID)?.title ?? otherID) { thinker.selected = otherID }
                    .buttonStyle(.plain).lineLimit(1).help(l.why)
                Spacer(minLength: 0)
                if l.status == .proposed {
                    Button { thinker.setLink(l.id, .confirmed) } label: { Label("Confirm dependency", systemImage: "checkmark").labelStyle(.iconOnly) }
                        .buttonStyle(.borderless).help("Right: keep this dependency")
                    Button { thinker.setLink(l.id, .rejected) } label: { Label("Reject dependency", systemImage: "xmark").labelStyle(.iconOnly) }
                        .buttonStyle(.borderless).help("Wrong: remove it and don't suggest it again")
                }
            }
            .font(.tt(Theme.small, .medium))
        }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
