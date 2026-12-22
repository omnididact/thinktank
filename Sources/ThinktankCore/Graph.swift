import Foundation

extension String {
    /// Cut to fit a menu label or chip: macOS menus ignore line limits, and `fixedSize` ignores max widths.
    func clipped(_ n: Int) -> String { count > n ? prefix(n - 1).trimmingCharacters(in: .whitespaces) + "…" : self }
}

extension Idea {
    var visible: [ThoughtNode] { nodes.filter { $0.state != .archived } }
    var archived: [ThoughtNode] { nodes.filter { $0.state == .archived } }
    var kept: [ThoughtNode] { nodes.filter { $0.state == .kept } }
    var name: String { title.isEmpty ? "Untitled" : title }   // how the idea is shown everywhere
    /// The AI's choices count as open until the person keeps them.
    var decidedCount: Int { visible.filter { $0.clarity == .decided && !$0.byAI }.count }
    var openCount: Int { visible.filter { $0.clarity == .open || $0.byAI }.count }

    func node(_ id: String) -> ThoughtNode? { nodes.first { $0.id == id } }

    func children(of id: String?) -> [ThoughtNode] { nodes.filter { $0.parent == id } }

    func descendants(of id: String) -> [String] {
        var out: [String] = [], queue = [id]
        while let cur = queue.popLast() {
            for n in nodes where n.parent == cur { out.append(n.id); queue.append(n.id) }
        }
        return out
    }

    /// Decided vs all visible nodes in a top-level branch (the node and everything under it).
    func progress(of id: String) -> (decided: Int, total: Int) {
        let ids = Set([id] + descendants(of: id))
        let live = visible.filter { ids.contains($0.id) }
        return (live.filter { $0.clarity == .decided && !$0.byAI }.count, live.count)
    }

    func ancestors(of id: String) -> [String] {
        var out: [String] = [], cur = node(id)?.parent
        while let p = cur, !out.contains(p) { out.append(p); cur = node(p)?.parent }
        return out
    }

    func depth(of id: String) -> Int { ancestors(of: id).count }

    /// New ids are local to a turn ("n1"); prefix them so turns never collide.
    /// A reference resolves to a same-turn node, then an existing node, else nil.
    /// Sealed (complete) branches take no new nodes, and `addNodes: false` (Finish with AI) takes none at all:
    /// that is what keeps finished work finished, whatever the model writes.
    mutating func merge(_ turn: TurnResult, cause: String? = nil, addNodes: Bool = true) {
        turns += 1
        let prefix = "t\(turns)-"
        let existing = Set(nodes.map(\.id))
        let closed = sealed
        var dropped = Set<String>()
        var changed = true
        while changed {   // until stable, so a child listed before its dropped parent goes too
            changed = false
            for n in turn.nodes where !dropped.contains(n.id) {
                let intoSealed = existing.contains(n.parent) && closed.contains(top(of: n.parent))
                if !addNodes || dropped.contains(n.parent) || intoSealed { dropped.insert(n.id); changed = true }
            }
        }
        let local = Set(turn.nodes.map(\.id)).subtracting(dropped)
        func resolve(_ ref: String) -> String? {
            local.contains(ref) ? prefix + ref : existing.contains(ref) ? ref : nil
        }
        for n in turn.nodes where !dropped.contains(n.id) {
            let id = prefix + n.id
            guard !existing.contains(id) else { continue }
            var parent = resolve(n.parent)
            if parent == id { parent = nil }
            var node = ThoughtNode(id: id, parent: parent, kind: n.kind, title: n.title, detail: n.detail,
                                   turn: turns, importance: n.importance, lens: n.lens, choices: n.choices, multi: n.multi)
            node.cause = cause
            node.label = n.label
            nodes.append(node)
        }
        for l in turn.links {
            guard let f = resolve(l.from), let t = resolve(l.to), f != t else { continue }
            let link = Link(from: f, to: t, kind: l.kind, why: l.why)
            // Never resurrect a link the user rejected, and never duplicate one.
            if links.contains(where: { $0.id == link.id }) { continue }
            links.append(link)
        }
        apply(turn.settle)
        for r in turn.relabel {
            if let i = nodes.firstIndex(where: { $0.id == r.id }), ThoughtNode.usable(r.label) != nil { nodes[i].label = r.label }
        }
        normalizeReopened()
        sealComplete()   // a turn just landed: a calm moment
        if !turn.lenses.isEmpty { lenses = Array(turn.lenses.prefix(6)) }
        var card = turn.card
        card.claims = card.claims.map { c in Claim(text: c.text, nodes: c.nodes.compactMap(resolve)) }
        self.card = card
        updated = Date()
    }

    mutating func toggleKeep(_ id: String) {
        guard let i = nodes.firstIndex(where: { $0.id == id }) else { return }
        switch nodes[i].state {
        case .active: nodes[i].state = .kept
        case .kept:
            nodes[i].state = .active
            if nodes[i].kind == .risk { nodes[i].answer = nil }   // accepting a risk also answered it
        case .archived: return
        }
        nodes[i].byAI = false; nodes[i].reason = nil
        updated = Date()
    }

    mutating func archive(_ id: String) {
        let ids = Set([id] + descendants(of: id))
        for i in nodes.indices where ids.contains(nodes[i].id) { nodes[i].state = .archived }
        updated = Date()
    }

    /// Restoring also revives ancestors, otherwise the node would float with no parent.
    mutating func restore(_ id: String) {
        let ids = Set([id] + descendants(of: id) + ancestors(of: id))
        for i in nodes.indices where ids.contains(nodes[i].id) && nodes[i].state == .archived {
            nodes[i].state = .active
        }
        updated = Date()
    }

    mutating func setAnswer(_ id: String, _ text: String?) {
        guard let i = nodes.firstIndex(where: { $0.id == id }) else { return }
        let t = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        nodes[i].answer = (t?.isEmpty ?? true) ? nil : t
        nodes[i].shownAt = nil
        nodes[i].byAI = false; nodes[i].reason = nil   // the person's own answer
        updated = Date()
    }

    /// Answer, and in the answer-order test note where a single picked choice was shown.
    mutating func pick(_ id: String, _ text: String, shuffle: Bool) {
        setAnswer(id, text)
        guard shuffle, let i = nodes.firstIndex(where: { $0.id == id }), !nodes[i].multi else { return }
        nodes[i].shownAt = nodes[i].shown(shuffle: true).firstIndex(of: text)
    }

    mutating func setLink(_ id: String, _ status: LinkStatus) {
        guard let i = links.firstIndex(where: { $0.id == id }) else { return }
        links[i].status = status
        updated = Date()
    }

    mutating func addLink(from: String, to: String, kind: LinkKind, why: String) {
        let l = Link(from: from, to: to, kind: kind, why: why, source: "user", status: .confirmed)
        links.removeAll { $0.id == l.id }
        links.append(l)
        updated = Date()
    }

    /// Fades everything that is neither kept, answered nor on the path to something kept.
    /// Returns how many nodes were archived; 0 (and no change) when nothing is kept.
    @discardableResult
    mutating func narrow() -> Int {
        let anchors = nodes.filter { $0.state == .kept || ($0.answer != nil && $0.state != .archived) }.map(\.id)
        guard nodes.contains(where: { $0.state == .kept }) else { return 0 }
        let stay = Set(anchors + anchors.flatMap { ancestors(of: $0) })
        var count = 0
        for i in nodes.indices where nodes[i].state == .active && !stay.contains(nodes[i].id) {
            nodes[i].state = .archived; count += 1
        }
        if count > 0 { updated = Date() }
        return count
    }

    /// Several ideas as one map: each idea's branches hang off the shared composer, ids prefixed per idea
    /// ("i1-", "i2-") so they never collide with each other or with later turns ("t5-…").
    static func combine(_ ideas: [Idea]) -> Idea {
        var out = Idea(title: String(ideas.map(\.title).joined(separator: " + ").prefix(80)))
        out.origin = "Combined from: " + ideas.map(\.title).joined(separator: "; ")
        for (k, src) in ideas.enumerated() {
            let p = "i\(k + 1)-"
            for var n in src.nodes {
                n.id = p + n.id; n.parent = n.parent.map { p + $0 }; n.cause = "From “\(src.title)”"
                out.nodes.append(n)
            }
            for var l in src.links { l.from = p + l.from; l.to = p + l.to; out.links.append(l) }
            out.corrections += src.corrections
        }
        out.turns = ideas.map(\.turns).max() ?? 0
        return out
    }

    /// Compact text view of the whole idea for the model, so a lost session never loses the map.
    func digest() -> String {
        func line(_ n: ThoughtNode) -> String {
            var s = "\(n.id) | \(n.parent ?? "root") | \(n.kind.rawValue) | \(n.state.rawValue) | \(n.label ?? "-") | \(n.title)"
            if let a = n.answer { s += n.byAI ? " | ANSWER YOU PROPOSED (not yet accepted): \(a)" : " | USER ANSWER: \(a)" }
            else if n.byAI { s += " | YOU PICKED THIS (not yet accepted)" }
            return s
        }
        let live = visible.map(line).joined(separator: "\n")
        let faded = archived.map { "\($0.id) | \($0.title)" }.joined(separator: "\n")
        let ls = links.filter { $0.status != .rejected }
            .map { "\($0.from) \($0.kind.rawValue) \($0.to) (\($0.status.rawValue)) — \($0.why)" }.joined(separator: "\n")
        let rejected = links.filter { $0.status == .rejected }.map { "\($0.from) \($0.kind.rawValue) \($0.to)" }.joined(separator: "\n")
        var out = "LIVE NODES (id | parent | kind | state | label | title):\n\(live.isEmpty ? "(none)" : live)\n\n"
        out += "FADED NODES (the user set these aside; do not revisit):\n\(faded.isEmpty ? "(none)" : faded)\n\n"
        out += "LINKS:\n\(ls.isEmpty ? "(none)" : ls)\n"
        if !rejected.isEmpty { out += "\nLINKS THE USER REJECTED (do not propose again):\n\(rejected)\n" }
        let issues = self.issues()
        if !issues.isEmpty { out += "\nOPEN CONSEQUENCES:\n" + issues.map { "- \($0.message)" }.joined(separator: "\n") + "\n" }
        if !corrections.isEmpty { out += "\nTHE USER SAID THESE CARD CLAIMS ARE WRONG (fix them):\n" + corrections.map { "- \($0)" }.joined(separator: "\n") + "\n" }
        if let o = origin { out += "\nTHIS IDEA WAS SPUN OUT OF: \(o)\n" }
        let closed = sealed
        if !closed.isEmpty { out += "\nSEALED BRANCHES (complete; add nothing under them): " + closed.sorted().joined(separator: ", ") + "\n" }
        for v in versions {
            out += "\nSETTLED VERSIONS — v\(v.number): \(v.title). \(v.summary)\n" + v.decisions.map { "- \($0)" }.joined(separator: "\n") + "\n"
        }
        if enough { out += "\nTHE PERSON HAS ENOUGH QUESTIONS: add no question or term nodes this turn.\n" }
        return out
    }
}
