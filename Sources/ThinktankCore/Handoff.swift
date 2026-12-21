import Foundation

/// What you walk away with: a folder you can hand to any AI (or person) to build the idea. PROMPT.md turns the map into
/// instructions (decisions become requirements, open questions become things to ask first); BRIEF.md and brief.html
/// carry the full reasoning; the idea file reopens it in Thinktank.
enum Handoff {
    static func prompt(_ idea: Idea) -> String {
        let live = idea.visible
        let title = idea.card?.title.isEmpty == false ? idea.card!.title : idea.title
        let decided = live.filter { $0.clarity == .decided }
        let confirmed = decided.filter { !$0.byAI }
        func item(_ n: ThoughtNode) -> String {
            var s = "- **\(n.name)**"
            if let a = n.answer, n.kind != .risk || a != "Accepted" { s += ": \(a)" }
            if n.name != n.title { s += " (\(n.title))" }
            return s + (n.detail.isEmpty ? "" : " — \(n.detail)")
        }
        func section(_ head: String, _ nodes: [ThoughtNode], empty: String? = nil) -> String {
            if nodes.isEmpty { return empty.map { "## \(head)\n\n\($0)\n\n" } ?? "" }
            return "## \(head)\n\n" + nodes.map(item).joined(separator: "\n") + "\n\n"
        }
        let open = live.filter { $0.clarity == .open }
        var md = "# Build brief: \(title)\n\n"
        md += "You are picking up an idea that was worked through in Thinktank. The person made the decisions below: treat them "
            + "as requirements, not suggestions. Where something is open, ask before you assume.\n\n"
        md += "## Goal\n\n\(idea.card?.summary.isEmpty == false ? idea.card!.summary : title)\n\n"
        md += section("Requirements (decided)", confirmed.filter { ![.constraint, .risk].contains($0.kind) },
                      empty: "_Nothing decided yet: start by asking the open questions._")
        md += section("Constraints", confirmed.filter { $0.kind == .constraint })
        md += section("Risks to plan for", confirmed.filter { $0.kind == .risk } + live.filter { $0.kind == .risk && $0.clarity != .decided })
        md += section("Assumed by an AI, not yet confirmed by the person (confirm before relying on them)", decided.filter(\.byAI))
        md += section("Open questions (ask the person before building what they affect)", open, empty: "_None: everything was decided._")
        let issues = idea.issues().filter { $0.kind != .suggestion }
        if !issues.isEmpty { md += "## Unresolved consequences\n\n" + issues.map { "- \($0.message)" }.joined(separator: "\n") + "\n\n" }
        md += section("Out of scope (the person set these aside; do not build them)", idea.archived)
        if let g = idea.card?.glossary, !g.isEmpty {
            md += "## Terms (use them exactly this way)\n\n" + g.map { "- **\($0.term)**: \($0.definition)" }.joined(separator: "\n") + "\n\n"
        }
        md += """
        ## How to start

        1. Restate the goal and the requirements in your own words, and list anything ambiguous.
        2. Ask the open questions and confirm the AI assumptions above before building the parts they affect.
        3. Propose the smallest first version that meets every requirement and constraint, then build it.
        4. Check the result against each requirement, constraint and risk, and say plainly which you could not meet.

        BRIEF.md has the full reasoning, dependencies and sources\(idea.card?.renderHTML != nil ? "; render.html is a visual mock of what was decided" : "").

        """
        return md
    }

    /// Every file in the handoff folder, by name. `ideaFile` is the reopenable idea, passed in from the app's encoder.
    static func files(_ idea: Idea, brief: String, html: String, ideaFile: Data?) -> [String: Data] {
        var out = ["PROMPT.md": Data(prompt(idea).utf8), "BRIEF.md": Data(brief.utf8), "brief.html": Data(html.utf8)]
        if let r = idea.card?.renderHTML { out["render.html"] = Data((Brief.csp + r).utf8) }
        if let f = ideaFile { out["idea.thinktank"] = f }
        return out
    }
}

/// What goes out when you share, chosen each time. Local paths and the AI session never go out (see `Idea.shareable`).
struct ShareOptions: Equatable {
    var render = true
    var sources = true
    var setAside = false
    var conversation = false
    var connections = false   // names your other ideas, so it is off until you ask for it
}

extension Idea {
    /// The idea as it will be shared under these choices.
    func redacted(_ o: ShareOptions) -> Idea {
        var i = shareable
        if !o.render { i.card?.renderHTML = nil }
        if !o.conversation { i.table = [] }
        if !o.setAside {
            let gone = Set(i.archived.map(\.id))
            i.nodes.removeAll { gone.contains($0.id) }
            i.links.removeAll { gone.contains($0.from) || gone.contains($0.to) }
            for k in i.card?.claims.indices ?? 0..<0 { i.card?.claims[k].nodes.removeAll { gone.contains($0) } }
        }
        if !o.sources {
            func strip(_ s: String) -> String { Brief.urlsIn(s).reduce(s) { $0.replacingOccurrences(of: $1, with: "") } }
            for k in i.nodes.indices { i.nodes[k].detail = strip(i.nodes[k].detail); i.nodes[k].reason = i.nodes[k].reason.map(strip) }
            for k in i.links.indices { i.links[k].why = strip(i.links[k].why) }
            if let s = i.card?.summary { i.card?.summary = strip(s) }
        }
        return i
    }
}
