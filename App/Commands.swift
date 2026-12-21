import SwiftUI

/// Everything you can do that isn't the decision itself. Shown in the ⌘K bar and on a node's right-click menu,
/// so the dock card only has to carry the decision.
struct Command: Identifiable {
    let title: String
    var key: String? = nil
    var enabled = true
    let run: () -> Void
    var id: String { title }
}

/// Commands for a node, or for the whole idea when `node` is nil.
@MainActor func commands(_ t: Thinker, for node: String?) -> [Command] {
    guard let idea = t.idea else { return [] }
    if let id = node, let n = idea.node(id) {
        let folds = idea.visible.contains { $0.parent == id }
        return [
            Command(title: "Go deeper", key: "E", enabled: t.canAct) { t.expand(id) },
            Command(title: Verb.alternatives.label, key: "A", enabled: t.canAct) { t.act(id, .alternatives) },
            Command(title: Verb.simplify.label, enabled: t.canAct) { t.act(id, .simplify) },
            Command(title: Verb.missing.label, enabled: t.canAct) { t.act(id, .missing) },
            Command(title: Verb.show.label, enabled: t.canAct) { t.act(id, .show) },
        ]
        + (n.kind == .option ? [Command(title: "Compare", enabled: t.canAct) { t.act(id, .compare) }] : [])
        + (n.kind == .risk ? [Command(title: "Mitigate", enabled: t.canAct) { t.act(id, .mitigate) }] : [])
        + (folds ? [Command(title: "Fold or open branch", key: "C") { t.toggleBranch(id) }] : [])
        + [Command(title: "Set aside", key: "F") { t.archive(id) }]
        + finishing(t, idea, branch: idea.top(of: id))
    }
    return finishing(t, idea, branch: nil) + [
        Command(title: "Next decision", key: "N", enabled: t.next != nil) { t.nextDecision() },
        Command(title: "Find a node", key: "⌘F") { t.searching = true },
        Command(title: "Ask me more questions", enabled: t.canAct) { t.askMore() },
        Command(title: "Narrow to kept", enabled: t.canAct && !idea.kept.isEmpty) { t.narrow() },
        Command(title: "Explain it back", enabled: t.canAct) { t.explainBack() },
        Command(title: "Pre-mortem", enabled: t.canAct) { t.premortem() },
        Command(title: "Hand off to AI…", key: "⌘⇧H") { Export.handoff(t) },
        Command(title: "Share…", key: "⌥⌘S") { t.sharing = true },
        Command(title: "Copy brief for AI", key: "⌘⇧C") { Export.copyMarkdown(t) },
    ]
}

/// Getting to done, for one branch or the whole idea.
@MainActor private func finishing(_ t: Thinker, _ idea: Idea, branch: String?) -> [Command] {
    let scope = branch.map { Set(idea.branch($0).map(\.id)) }
    let inScope = { (n: ThoughtNode) in scope?.contains(n.id) ?? true }
    let pending = idea.pendingAI.filter(inScope).count
    let what = branch == nil ? "" : " in this branch"
    if let b = branch, idea.sealed.contains(b) {
        return [Command(title: "Reopen branch") { t.reopen(b) }]
    }
    var out: [Command] = []
    if branch == nil, idea.isComplete {
        out.append(Command(title: "Make version \(idea.versions.count + 1)", enabled: t.canAct) { t.makeVersion() })
    }
    if pending > 0 { out.append(Command(title: "Accept the AI’s \(pending) choice\(pending == 1 ? "" : "s")\(what)") { t.acceptAI(branch) }) }
    if branch.map({ !idea.isComplete($0) }) ?? !idea.isComplete {
        out.append(Command(title: branch == nil ? "Finish with AI" : "Finish this branch with AI", enabled: t.canAct) { t.finishWithAI(branch) })
        out.append(Command(title: "Accept suggested answers\(what)") { t.fillSuggested(branch) })
    }
    return out
}

/// Right-click on a node: the same commands, for that node.
struct NodeCommands: View {
    @EnvironmentObject var thinker: Thinker
    let id: String
    var body: some View {
        ForEach(commands(thinker, for: id)) { c in Button(c.title, action: c.run).disabled(!c.enabled) }
    }
}

/// ⌘K: type to filter, Return runs the first match, Esc closes.
struct CommandBar: View {
    @EnvironmentObject var thinker: Thinker
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let all = commands(thinker, for: thinker.selected).filter { $0.enabled }
        let hits = query.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(query) }
        VStack(alignment: .leading, spacing: Theme.xs) {
            TextField(thinker.selected.flatMap { thinker.idea?.node($0)?.title }.map { "Do something with “\($0)”…" } ?? "Do something…",
                      text: $query)
                .textFieldStyle(.plain).font(.tt(Theme.title))
                .focused($focused)
                .onSubmit { if let c = hits.first { run(c) } }
                .onExitCommand { thinker.commanding = false }
                .padding(.bottom, Theme.xs)
            ForEach(hits) { c in
                Button { run(c) } label: {
                    HStack {
                        Text(c.title)
                        Spacer()
                        if let k = c.key { Text(k).foregroundStyle(.secondary) }
                    }
                    .font(.tt(Theme.body)).padding(.vertical, Theme.xs).padding(.horizontal, Theme.s - 2).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if hits.isEmpty { Text("No command matches.").font(.tt(Theme.body)).foregroundStyle(.secondary) }
        }
        .padding(Theme.m)
        .frame(width: 420)
        .card(Theme.rCard)
        .floating()
        .onAppear { focused = true }
    }

    private func run(_ c: Command) { thinker.commanding = false; c.run() }
}
