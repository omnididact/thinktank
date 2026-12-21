import SwiftUI

/// ⌘F: type part of a node's title or detail, Return or click to jump there (its branch opens on the way).
struct SearchPanel: View {
    @EnvironmentObject var thinker: Thinker
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let hits = matches
        VStack(alignment: .leading, spacing: Theme.xs) {
            HStack(spacing: Theme.s) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find a node…", text: $query).textFieldStyle(.plain).font(.tt(Theme.title))
                    .focused($focused)
                    .onSubmit { if let n = hits.first { go(n) } }
                    .onExitCommand { thinker.searching = false }
                Button { thinker.searching = false } label: { Label("Close", systemImage: "xmark.circle.fill").labelStyle(.iconOnly) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Close (Esc)")
            }
            .padding(.bottom, hits.isEmpty ? 0 : Theme.xs)
            ForEach(hits) { n in
                Button { go(n) } label: {
                    HStack(spacing: 7) {
                        Glyph(node: n)
                        Text(n.name).lineLimit(1)
                        Spacer(minLength: 0)
                        if n.state == .archived { Text("set aside").foregroundStyle(.secondary) }
                    }
                    .font(.tt(Theme.body)).padding(.vertical, Theme.xs).padding(.horizontal, Theme.s - 2).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if !query.isEmpty && hits.isEmpty { Text("No node matches.").font(.tt(Theme.body)).foregroundStyle(.secondary) }
        }
        .padding(Theme.m)
        .frame(width: 420)
        .card(Theme.rCard)
        .floating()
        .onAppear { focused = true }
    }

    /// Title matches first, then detail and answer matches; live nodes before set-aside ones.
    private var matches: [ThoughtNode] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, let nodes = thinker.idea?.nodes else { return [] }
        let hit = nodes.filter { ($0.title + " " + ($0.label ?? "") + " " + $0.detail + " " + ($0.answer ?? "")).localizedCaseInsensitiveContains(q) }
        return Array(hit.sorted {
            ($0.state == .archived ? 1 : 0, $0.title.localizedCaseInsensitiveContains(q) ? 0 : 1) <
            ($1.state == .archived ? 1 : 0, $1.title.localizedCaseInsensitiveContains(q) ? 0 : 1)
        }.prefix(8))
    }

    private func go(_ n: ThoughtNode) {
        if n.state == .archived { thinker.restore(n.id) }
        thinker.selected = n.id
        thinker.searching = false
    }
}

/// `?` or ⌘/: every shortcut in one place.
struct ShortcutsView: View {
    @Environment(\.dismiss) private var dismiss
    private let groups: [(String, [(String, String)])] = [
        ("Map", [("Two-finger scroll", "Move around"), ("Pinch, ⌘-scroll", "Zoom"), ("⌘= / ⌘- / ⌘0", "Zoom in, out, whole map"),
                 ("Double-click canvas", "Whole map"), ("⌘F or /", "Find a node"), ("Arrows", "Move between nodes"),
                 ("N", "Next decision"), ("Esc", "Deselect")]),
        ("Selected node", [("1–4", "Pick an answer"), ("K", "Pick / accept"), ("F or Delete", "Set aside"), ("E", "Go deeper"),
                           ("A", "Alternatives"), ("C", "Fold or open the branch"), ("Return", "Type about it"), ("⌘K or right-click", "More actions")]),
        ("Ideas", [("⌘Z / ⌘⇧Z", "Undo / redo"), ("⌘N", "New idea"), ("⌘O", "Open an idea file"), ("⌘⇧S", "Export the idea file"),
                   ("⌘⇧H", "Hand off to AI"), ("⌥⌘S", "Share"), ("⌘⇧C", "Copy brief for AI"), ("⌘⇧E", "Export HTML"), ("⌘T", "Connections"), ("⌘,", "Settings")]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.l) {
            HStack {
                Text("Keyboard shortcuts").font(.tt(Theme.display, .bold)).tracking(Theme.tracking)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.glow).keyboardShortcut(.defaultAction)
            }
            HStack(alignment: .top, spacing: Theme.xl) {
                ForEach(groups, id: \.0) { g in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(g.0).font(.tt(Theme.small, .semibold)).foregroundStyle(.secondary)
                        ForEach(g.1, id: \.0) { k in
                            HStack(alignment: .firstTextBaseline) {
                                Text(k.0).font(.tt(Theme.body, .medium)).frame(width: 130, alignment: .leading)
                                Text(k.1).font(.tt(Theme.body)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .padding(Theme.xl)
        .fixedSize()   // the sheet proposes no useful width: without this the descriptions wrap to nothing
        .background(Theme.bg)
    }
}
