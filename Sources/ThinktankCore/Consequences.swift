import Foundation

/// What keeping things implies. Computed fresh from the current kept set, so un-keeping
/// a node automatically withdraws everything that rested on it (truth-maintenance, minus the bookkeeping).
struct Issue: Identifiable, Equatable {
    enum Kind: String { case needsDecision, conflict, suggestion }
    var kind: Kind
    var node: String        // the node the user should look at
    var because: String     // the kept node that caused it
    var linkID: String
    var message: String
    var id: String { "\(kind.rawValue):\(node):\(linkID)" }
}

extension Idea {
    func issues() -> [Issue] {
        var out: [Issue] = []
        func title(_ id: String) -> String { node(id)?.title ?? id }
        func decided(_ id: String) -> Bool { node(id)?.clarity == .decided }
        for l in links where l.status != .rejected {
            guard let a = node(l.from), let b = node(l.to) else { continue }
            switch l.kind {
            case .requires:
                guard a.state == .kept else { continue }
                if b.state == .archived {
                    out.append(Issue(kind: .conflict, node: b.id, because: a.id, linkID: l.id,
                                     message: "“\(a.title)” requires “\(b.title)”, which you set aside."))
                } else if !decided(b.id) {
                    out.append(Issue(kind: .needsDecision, node: b.id, because: a.id, linkID: l.id,
                                     message: "“\(a.title)” requires deciding “\(b.title)”."))
                }
            case .excludes:
                if a.state == .kept && b.state == .kept {
                    out.append(Issue(kind: .conflict, node: b.id, because: a.id, linkID: l.id,
                                     message: "“\(a.title)” and “\(b.title)” can't both hold."))
                }
            case .implies:
                if a.state == .kept && b.state == .active && !decided(b.id) {
                    out.append(Issue(kind: .suggestion, node: b.id, because: a.id, linkID: l.id,
                                     message: "“\(a.title)” suggests “\(title(b.id))”."))
                }
            }
        }
        return out
    }

    /// Morphological box: each parent with 2+ live option children is one dimension; a configuration
    /// picks one option per dimension. Kept options fix their dimension; excludes and requires prune.
    /// Returns nil when there's nothing to combine or the space is too large to enumerate.
    /// The limit stays small: this runs on every change, and past it the count isn't worth the wait.
    func combinations(limit: Int = 5_000) -> (remaining: Int, total: Int)? {
        let options = visible.filter { $0.kind == .option }
        let groups = Dictionary(grouping: options) { $0.parent ?? "root" }.values
            .filter { $0.count >= 2 }.map { $0.map(\.id).sorted() }.sorted { $0[0] < $1[0] }
        guard !groups.isEmpty else { return nil }
        let total = groups.reduce(1) { $0 * $1.count }
        guard total > 1, total <= limit else { return nil }
        let live = links.filter { $0.status != .rejected }
        let excludes = live.filter { $0.kind == .excludes }.map { Set([$0.from, $0.to]) }
        let requires = live.filter { $0.kind == .requires }
        let optionIDs = Set(options.map(\.id))
        let keptIDs = Set(kept.map(\.id))

        var remaining = 0
        var pick = [String]()
        func valid() -> Bool {
            let chosen = Set(pick)
            for g in groups {
                let fixed = g.filter { keptIDs.contains($0) }
                if !fixed.isEmpty && !fixed.contains(where: chosen.contains) { return false }
            }
            for e in excludes where e.isSubset(of: chosen) { return false }
            for r in requires where chosen.contains(r.from) && optionIDs.contains(r.to) && !chosen.contains(r.to) {
                // Only meaningful when the required node is itself a choice in the box.
                if groups.contains(where: { $0.contains(r.to) }) { return false }
            }
            return true
        }
        func walk(_ i: Int) {
            if i == groups.count { if valid() { remaining += 1 }; return }
            for o in groups[i] { pick.append(o); walk(i + 1); pick.removeLast() }
        }
        walk(0)
        return (remaining, total)
    }

    /// The single most useful thing to decide next: fix contradictions first, then what a choice forced,
    /// then the questions the model ranked as shaping everything, then the option set that rules out
    /// the most combinations, then any remaining open question or risk.
    func nextDecision() -> (node: String, reason: String)? {
        let issues = self.issues()
        if let c = issues.first(where: { $0.kind == .conflict }) { return (c.node, "Resolve a conflict: \(c.message)") }
        if let r = issues.first(where: { $0.kind == .needsDecision }) { return (r.node, "Your choice needs this: \(r.message)") }
        let open = visible.filter { $0.clarity == .open && $0.state == .active }
            .sorted { ($0.importance, depth(of: $0.id), $0.turn, $0.id) < ($1.importance, depth(of: $1.id), $1.turn, $1.id) }
        if let q = open.first(where: { $0.importance <= 2 && [.question, .term].contains($0.kind) }) {
            return (q.id, "This question shapes the rest of the idea.")
        }
        let keptIDs = Set(kept.map(\.id))
        let sets = Dictionary(grouping: visible.filter { $0.kind == .option }) { $0.parent ?? "root" }
            .filter { $0.value.count >= 2 && !$0.value.contains { keptIDs.contains($0.id) } }
        if let (parent, options) = sets.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }) {
            let target = parent == "root" ? options.sorted { $0.id < $1.id }[0].id : parent
            return (target, "Pick one of \(options.count) options; that rules out \(options.count - 1) of every \(options.count) combinations.")
        }
        if let q = open.first { return (q.id, q.kind == .risk ? "Accept, mitigate or ignore this risk." : "Still open.") }
        return nil
    }

    /// The follow-up questions to put in front of the person, best first: what a choice forced, then what the
    /// model ranked most important, newest first among equals so the latest answers lead the conversation.
    func followUps(skipping skipped: Set<String> = [], issues: [Issue]? = nil) -> [ThoughtNode] {
        let forced = Set((issues ?? self.issues()).filter { $0.kind == .needsDecision }.map(\.node))
        return visible.filter { [.question, .term].contains($0.kind) && $0.answer == nil && $0.state == .active && !skipped.contains($0.id) }
            .sorted { a, b in
                (forced.contains(a.id) ? 0 : 1, a.importance, -a.turn, depth(of: a.id), a.id)
                    < (forced.contains(b.id) ? 0 : 1, b.importance, -b.turn, depth(of: b.id), b.id)
            }
    }

    /// Share of model-proposed links the user has judged correct (nil until any are judged).
    var linkAccuracy: (confirmed: Int, judged: Int)? {
        let judged = links.filter { $0.source == "model" && $0.status != .proposed }
        guard !judged.isEmpty else { return nil }
        return (judged.filter { $0.status == .confirmed }.count, judged.count)
    }
}
