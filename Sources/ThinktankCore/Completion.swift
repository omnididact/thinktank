import Foundation

/// When is the work done? A branch is complete when nothing in it is still open; a complete branch seals (folds,
/// and takes no new nodes); when every branch is complete the idea can become a version and the cycle restarts.
/// Anything Claude settled on the person's behalf counts as unfinished until they accept it.
extension Idea {
    /// Set aside, decided by the person, an option whose set already has a pick, or an example (illustration, not work).
    func resolved(_ n: ThoughtNode) -> Bool {
        if n.state == .archived { return true }
        if n.byAI { return false }
        if n.clarity == .decided { return true }
        switch n.kind {
        case .example: return true
        case .option:
            return visible.contains { $0.kind == .option && $0.parent == n.parent && $0.state == .kept && !$0.byAI }
        default: return false
        }
    }

    /// The node and everything under it that is still on the map.
    func branch(_ id: String) -> [ThoughtNode] {
        let ids = Set([id] + descendants(of: id))
        return visible.filter { ids.contains($0.id) }
    }

    func isComplete(_ id: String, issues: [Issue]? = nil) -> Bool {
        let live = branch(id)
        guard !live.isEmpty, live.allSatisfy(resolved) else { return false }
        let ids = Set(live.map(\.id))
        return !(issues ?? self.issues()).contains { $0.kind != .suggestion && (ids.contains($0.node) || ids.contains($0.because)) }
    }

    var topLevel: [ThoughtNode] { visible.filter { $0.parent == nil } }

    /// Seal every complete branch that isn't reopened, and unseal any that stopped being complete.
    /// Called at calm moments only: after a Claude turn lands, or after an action no update turn will follow.
    /// Sealing the instant a question is answered would drop what the follow-up update adds under it.
    mutating func sealComplete() {
        let issues = self.issues()
        sealed = Set(topLevel.filter { !reopened.contains($0.id) && isComplete($0.id, issues: issues) }.map(\.id))
    }

    /// Everything is settled by the person: every branch complete, no consequence left, nothing of Claude's unreviewed.
    var isComplete: Bool {
        let issues = self.issues()
        return !topLevel.isEmpty && topLevel.allSatisfy { isComplete($0.id, issues: issues) }
            && !issues.contains { $0.kind != .suggestion } && pendingAI.isEmpty
    }

    var pendingAI: [ThoughtNode] { visible.filter(\.byAI) }

    /// The top-level branch a node belongs to.
    func top(of id: String) -> String { ancestors(of: id).last ?? id }

    /// A reopened branch seals again once it has changed (gone incomplete) and been finished again.
    mutating func normalizeReopened() {
        let issues = self.issues()
        reopened = reopened.filter { node($0) != nil && isComplete($0, issues: issues) }
    }

    // MARK: Decisions. Each applies its whole rule and returns what to grow the map from (nil: leave the map alone).

    /// Answer a question or define a term.
    mutating func choose(_ id: String, _ text: String, shuffle: Bool) -> String? {
        guard let n = node(id) else { return nil }
        pick(id, text, shuffle: shuffle)
        return "\(n.title): \(text)"
    }

    /// The positive action for each kind: pick an option, accept a constraint or risk. Again on a kept node takes it back.
    /// On the AI's choice it only confirms that one.
    mutating func affirm(_ id: String) -> String? {
        guard let i = nodes.firstIndex(where: { $0.id == id }) else { return nil }
        let n = nodes[i]
        if n.byAI { nodes[i].byAI = false; return nil }
        toggleKeep(id)
        if n.state == .kept { return nil }
        guard n.kind == .risk else { return "Chose: \(n.title)" }
        setAnswer(id, "Accepted")
        return "Accepted the risk: \(n.title)"
    }

    /// Undo one of the AI's choices: the question opens again, the pick or acceptance is withdrawn.
    mutating func reject(_ id: String) -> String? {
        guard let n = node(id), n.byAI else { return nil }
        if [.question, .term].contains(n.kind) { setAnswer(id, nil) }
        else if n.state == .kept { toggleKeep(id) }
        return nil
    }

    @discardableResult
    mutating func reopen(_ id: String) -> String? {
        let t = top(of: id); reopened.insert(t); sealed.remove(t); updated = Date()
        return nil
    }

    /// Claude's choices become the person's.
    mutating func acceptAI(in scope: String? = nil) {
        let ids = scope.map { Set(branch($0).map(\.id)) }
        for i in nodes.indices where nodes[i].byAI && (ids?.contains(nodes[i].id) ?? true) { nodes[i].byAI = false }
        updated = Date()
    }

    /// Instant, no model call: every open question or term with suggestions takes the first (the model's most plausible).
    /// Marked as Claude's, so it still waits for the person's review. Returns how many it filled.
    @discardableResult
    mutating func fillSuggested(in scope: String? = nil) -> Int {
        let ids = scope.map { Set(branch($0).map(\.id)) }
        var count = 0
        for i in nodes.indices where nodes[i].state != .archived && [.question, .term].contains(nodes[i].kind)
            && nodes[i].answer == nil && !nodes[i].choices.isEmpty && (ids?.contains(nodes[i].id) ?? true) {
            nodes[i].answer = nodes[i].choices[0]
            nodes[i].byAI = true
            nodes[i].reason = "The first suggested answer"
            count += 1
        }
        if count > 0 { updated = Date() }
        return count
    }

    /// Apply Claude's settlements to existing, live nodes.
    mutating func apply(_ settle: [Settle]) {
        for s in settle {
            guard let i = nodes.firstIndex(where: { $0.id == s.id }), nodes[i].state != .archived else { continue }
            let why = s.reason.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.setAside { archive(s.id); continue }
            let answer = s.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            switch nodes[i].kind {
            case .question, .term:
                guard !answer.isEmpty else { continue }
                nodes[i].answer = answer
            case .risk:
                guard s.pick || !answer.isEmpty else { continue }
                nodes[i].state = .kept
                nodes[i].answer = answer.isEmpty ? "Accepted" : answer
            case .option, .constraint, .example:
                guard s.pick else { continue }
                nodes[i].state = .kept
            }
            nodes[i].byAI = true
            nodes[i].reason = why.isEmpty ? nil : why
        }
        updated = Date()
    }

    /// The decisions, as lines, for a version and for the next round's prompt.
    var decisionLines: [String] {
        visible.filter { $0.clarity == .decided }.map { n in
            "\(n.title): " + (n.answer ?? (n.kind == .option ? "picked" : n.kind == .example ? "kept" : "accepted"))
        }
    }

    /// Freeze the complete idea as the next version and clear the map for the next round.
    /// Refuses (returns false, no change) unless everything is settled: a version never holds unfinished work.
    @discardableResult
    mutating func commitVersion() -> Bool {
        guard isComplete else { return false }
        versions.append(Version(number: versions.count + 1, title: card?.title.isEmpty == false ? card!.title : title,
                                summary: card?.summary ?? "", decisions: decisionLines))
        nodes = []; links = []; card = nil; sealed = []; reopened = []; corrections = []; enough = false
        updated = Date()
        return true
    }
}

/// Something that can be done with one node. Menus, keys and cards all offer from `actions(for:)`.
enum NodeAction: Hashable {
    case choose, affirm, reject, clearAnswer, expand, act(Verb), fold, archive
}

extension Idea {
    /// In menu order. Branch-wide finishing is not a node's action.
    func actions(for id: String) -> [NodeAction] {
        guard let n = node(id), n.state != .archived else { return [] }
        let decision: [NodeAction] = n.byAI ? [.affirm, .reject]
            : ![.question, .term].contains(n.kind) ? [.affirm]
            : n.answer == nil ? [.choose] : [.clearAnswer]
        let verbs: [Verb] = [.alternatives, .simplify, .missing, .show]
            + (n.kind == .option ? [.compare] : []) + (n.kind == .risk ? [.mitigate] : [])
        return decision + [.expand] + verbs.map(NodeAction.act)
            + (visible.contains { $0.parent == id } ? [.fold] : []) + [.archive]
    }
}
