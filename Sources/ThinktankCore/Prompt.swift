import Foundation

enum TurnKind: Equatable {
    case seed(String)
    case expand(String)              // node id
    case steer(String, at: String? = nil)   // free text, optionally about one branch
    case act(String, Verb)           // one-click branch action on a node
    case update([String])            // background turn after the person decided things
    case askMore                     // the person ran out of follow-up questions and wants more
    case refine
    case premortem
    case explainBack
    case finish(String?)             // Finish with AI: settle everything open in this branch (nil = the whole idea), add nothing
    case nextVersion                 // the idea was complete and became a version; start the next round from it
    case deeper                      // the roundtable found nothing to put to the person, so it takes another round

    /// What the person typed, when the turn is their own words.
    var said: String? {
        switch self {
        case .seed(let text), .steer(let text, _): return text
        default: return nil
        }
    }
}

/// One-click branch actions, so most of the work is clicking rather than typing.
enum Verb: String, CaseIterable {
    case alternatives, simplify, missing, mitigate, compare, show

    var label: String {
        switch self {
        case .alternatives: "Alternatives"
        case .simplify: "Simplify"
        case .missing: "What's missing?"
        case .mitigate: "Mitigate"
        case .compare: "Compare"
        case .show: "Show me"
        }
    }

    func instruction(_ n: ThoughtNode) -> String {
        let about = "\(n.kind.rawValue) \(n.id): \(n.title) — \(n.detail)"
        switch self {
        case .alternatives:
            return "Add 3 or 4 genuinely different alternatives to this \(about). They are siblings: give them the same parent (\(n.parent ?? "root"))."
        case .simplify:
            return "Find the simplest version of this branch (\(about)). Add at most 2 nodes under it that cut scope, and say in the card what can be dropped."
        case .missing:
            return "What is missing under this \(about)? Add the questions, constraints or risks not yet covered, as its children."
        case .mitigate:
            return "This is a risk (\(about)). Add 2 or 3 option nodes under it that would mitigate it, each with what it costs."
        case .compare:
            return "Compare this option (\(about)) with its sibling options. Add the deciding constraint or risk nodes under their shared parent, with requires/excludes links that show the trade-offs."
        case .show:
            return "Add at most 1 node. Make card.render_html visualize this branch (\(about)) as concretely as the decisions allow."
        }
    }
}

enum Depth: String, CaseIterable, Codable {
    case quick, deep, roundtable
    var label: String { self == .quick ? "Quick" : self == .deep ? "Deep" : "Roundtable" }
}

enum Prompt {
    static let kinds = NodeKind.allCases.map(\.rawValue)
    static let defaultLenses = ["Skeptic", "User", "Analogy", "Builder"]

    private static func json(_ o: Any) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]), as: UTF8.self)
    }
    private static func obj(_ props: [String: Any], _ required: [String]? = nil) -> [String: Any] {
        ["type": "object", "additionalProperties": false, "required": required ?? Array(props.keys).sorted(), "properties": props]
    }
    private static let str: [String: Any] = ["type": "string"]

    static let schema: String = {
        let node = obj(["id": str, "parent": str, "kind": ["type": "string", "enum": kinds], "title": str, "label": str, "detail": str,
                        "importance": ["type": "integer", "minimum": 1, "maximum": 5], "lens": str,
                        "choices": ["type": "array", "items": str], "multi": ["type": "boolean"]])
        let link = obj(["from": str, "to": str, "kind": ["type": "string", "enum": LinkKind.allCases.map(\.rawValue)], "why": str])
        let settle = obj(["id": str, "answer": str, "pick": ["type": "boolean"], "set_aside": ["type": "boolean"], "reason": str])
        let card = obj([
            "title": str, "summary": str,
            "glossary": ["type": "array", "items": obj(["term": str, "definition": str])],
            "claims": ["type": "array", "items": obj(["text": str, "nodes": ["type": "array", "items": str]])],
            "stage": ["type": "string", "enum": ["wireframe", "mock"]],
            "render_html": ["type": ["string", "null"]],
        ])
        // Written by hand so "nodes" comes first: the model tends to follow schema order, and nodes stream to the map live.
        let relabel = obj(["id": str, "label": str])
        let parts = [("nodes", json(["type": "array", "items": node])), ("settle", json(["type": "array", "items": settle])),
                     ("relabel", json(["type": "array", "items": relabel])),
                     ("links", json(["type": "array", "items": link])),
                     ("lenses", json(["type": "array", "items": str])), ("card", json(card))]
        return #"{"additionalProperties":false,"properties":{"# + parts.map { "\"\($0.0)\":\($0.1)" }.joined(separator: ",")
            + #"},"required":["nodes","settle","relabel","links","lenses","card"],"type":"object"}"#
    }()

    /// How everything the person reads should sound, shared by every prompt that writes for them.
    static let voice = """
    Write like a smart friend talking: short, warm, direct. Say the point first, then stop. Everyday words, contractions, \
    active verbs, real things over abstractions. Keep any fact, number, limit or name that matters; cut everything else: \
    hedges, filler, throat-clearing, restating the title, lists of three for rhythm. No "leverage", "seamless", "robust", \
    "ensure", "key", "it's worth noting", "not just X but Y", and no em dashes. If a sentence survives losing a word, lose it.
    """

    static let system = """
    You are the engine of Thinktank, an app that helps one person explore, clarify and visualize an idea. \
    The person decides; you supply breadth, research and consequences. Before you write, \
    separate what they want from the way they propose to get it, find the assumption that would sink the idea if it's \
    wrong, and weigh it against the simplest thing that could work, including doing nothing. Use WebSearch/WebFetch when prior art \
    or evidence could change the answer. Never edit files or run commands.

    Voice, for every word the person reads: \(voice)

    Output rules (your final answer is structured JSON, nothing else; write its fields in this order: nodes, settle, relabel, links, lenses, card):
    - nodes: ONLY new nodes, at most 6 per turn, ranked by importance (1 = most important). id is local to this turn \
    (n1, n2...). parent is an existing live node id, another node in this same turn, or "root".
    - choices: for question and term nodes, 2 to 4 likely answers the person can click instead of typing: short (at most \
    6 words), concrete, the most plausible first. Empty for every other kind. multi: true only when several choices can \
    hold at once (e.g. "which platforms?"); otherwise false and the choices are mutually exclusive.
    - Follow-up questions: at most 2 per turn, and only ones whose answer would change what gets built; none is fine. \
    Attach each to the node it concerns. Never ask something already answered or faded, or a rewording of one. \
    If the map says the person has enough questions, add none.
    - Write every question so anyone gets it on first read: one short sentence in everyday words, at most 10 words, \
    no jargon, acronyms or field terms. Choices are plain, at most 5 words each. If a technical word is truly needed, \
    make it a term node with a plain definition instead of putting it in a question.
    - kind: question (a decision the person must make), option (a possible direction), constraint, term (a word that \
    needs a definition), risk, or example. Favour questions and terms that expose what is still unclear.
    - If an unresolved ambiguity would change which branches make sense, ask it first: return up to 2 question nodes \
    with importance 1 instead of guessing.
    - title: at most 8 words, concrete, plain, in the person's own vocabulary where possible; for a question, the question \
    itself. detail: one sentence, at most 18 words, adding what the title doesn't say (for a question: why the answer matters). A second short one only to name a source you researched. lens: which lens produced it.
    - label: what the map shows, 1 to 3 words (at most 24 characters) naming what the node is about, so the branch reads \
    at a glance and its answer can follow it ("Audience → Couples"). By kind: question = the dimension it decides, as a \
    noun ("Who is this for?" → "Audience"; "How will you pay for lookups?" → "Lookup costs"); option = verb + object \
    ("Learn from ratings"); constraint = "Must: " + the rule ("Must: feel safe"); risk = what goes wrong ("Stale venue \
    data"); term = the word itself; example = the named thing. Lean on the parent: under "Idea source" write "APIs", not \
    "Idea source APIs". Siblings never share their main word. Say what is at stake, not a fact: a risk labelled "AI \
    knows Python" hides its point; "Why a new language?" shows it.
    - relabel: existing live nodes whose label no longer says what they are about, now that answers or new branches \
    sharpened them (or that have no label yet: "-"), each with a better label by the same rules. Usually empty; never \
    rename just to vary the wording.
    - Make nodes genuinely different. Internally brainstorm about twelve candidates with rough probabilities, then keep a \
    mix of the most important and a few less obvious but sound ones. Never repeat a live or faded node.
    - settle: empty unless the action is "finish". Then one entry per open node you settle, using its existing id: \
    for a question or term set answer (prefer one of its choices); for an option, constraint or risk set pick true (a risk \
    may instead carry a short mitigation as answer); set set_aside true to drop a node instead. reason: at most 12 words.
    - SEALED branches are complete: never add nodes under them.
    - links: consequences between nodes (new or existing ids). "requires": choosing `from` forces a decision on `to`. \
    "excludes": the two cannot both hold. "implies": choosing `from` makes `to` likely. Only real dependencies; each with a \
    why of at most 14 words. Never re-propose a rejected link.
    - lenses: the 3 or 4 specialists this idea most needs next, by short job title fitted to its subject (for a beehive \
    sensor: "Hive biologist", "Low-power engineer"; never "Expert" or "Builder").
    - card: rewrite it completely every turn around what the person kept and answered. title = working name. summary = 2-4 \
    short sentences, at most 55 words: what it is, who it's for, what's decided. claims = the summary broken into checkable sentences, each listing the node ids it rests on. glossary = \
    cumulative terms the person needs (at most 12), each defined in under 15 words, using the person's own definitions where they gave one. Fix any claim the person \
    marked wrong.
    - card.stage and render_html: when the idea can be seen (a UI, component, screen, diagram, product, flow), render_html is \
    one self-contained HTML document, inline CSS only, no JavaScript, no external fonts, images or links, dark-friendly, about \
    340px wide. While fewer than 3 nodes are decided use stage "wireframe": grey boxes and labels only, low fidelity. Once 3 or \
    more are decided use stage "mock": a styled mock that reflects exactly what was decided. Otherwise render_html is null.
    """

    static let scoutPrompt = """
    You are a Thinktank scout. You explore ONE lens of an idea and report back to the lead. Research with WebSearch/WebFetch \
    when evidence or prior art matters. Stay strictly inside your lens; do not cover other angles. Return at most 5 findings as \
    bullets: kind (question/option/constraint/term/risk/example), a title of at most 8 words, one sentence of detail with a \
    source name or URL if you researched it, and any dependency you noticed (X requires / excludes / implies Y). No preamble.
    """

    static func agents(model: String) -> String {
        json(["scout": ["description": "Explores one lens of an idea for Thinktank and reports candidate nodes",
                        "prompt": scoutPrompt, "tools": ["WebSearch", "WebFetch"], "model": model]])
    }

    static func user(_ idea: Idea, _ kind: TurnKind, depth: Depth = .quick, lenses: [String] = []) -> String {
        let action: String
        switch kind {
        case .seed(let text):
            action = "ACTION: seed\nThe person's idea: \(text)\nMap its most important open questions and directions."
        case .expand(let id):
            let n = idea.node(id)
            action = "ACTION: expand \(id)\nGo deeper on this node (\(n?.kind.rawValue ?? "node")): \(n?.title ?? id) — \(n?.detail ?? ""). Add children under it."
        case .steer(let text, let at):
            if let id = at, let n = idea.node(id) {
                action = "ACTION: steer \(id)\nAbout this \(n.kind.rawValue) (\(n.title)), the person adds: \(text)\nAdd nodes under it where this changes the map."
            } else {
                action = "ACTION: steer\nThe person adds: \(text)\nAdd nodes where this changes the map."
            }
        case .act(let id, let verb):
            action = "ACTION: \(verb.rawValue) \(id)\n" + (idea.node(id).map(verb.instruction) ?? "Node \(id) no longer exists; add nothing.")
        case .update(let decisions):
            action = "ACTION: update\nThe person just decided:\n" + decisions.map { "- \($0)" }.joined(separator: "\n")
                + "\nAdd only what these decisions open up or now require (0 to 3 nodes, under the nodes they concern; usually not new questions), update links, and rewrite the card."
        case .askMore:
            action = "ACTION: ask more\nThe person wants more questions. Ask the 3 follow-up questions whose answers would now sharpen the idea most, as question nodes with choices under the nodes they concern. Add nothing else."
        case .refine:
            action = "ACTION: refine\nThe person narrowed the map to what they kept. Sharpen the kept branches, surface what they now require, and rewrite the card around them."
        case .premortem:
            action = "ACTION: premortem\nAssume it is a year from now and this idea, as currently kept, failed. Return the most plausible causes as risk nodes attached to the kept nodes they threaten, with requires/excludes links where a risk forces or rules out a choice."
        case .explainBack:
            action = "ACTION: explain back\nAdd no more than 2 nodes. Restate the idea plainly in the card as if explaining it back to the person, one claim per sentence, so they can mark what you got wrong."
        case .finish(let id):
            let scope = id.flatMap { idea.node($0) }.map { "the branch \($0.id) (\($0.title)) and everything under it" } ?? "the whole idea"
            action = """
            ACTION: finish
            Finish \(scope) on the person's behalf, consistent with what they already decided. Add NO nodes (nodes must be []). \
            In settle: answer every open question and term, pick exactly one option in every set of sibling options that has no \
            pick (set aside the rest only if keeping them would conflict), accept or mitigate every open risk, accept or set aside \
            every open constraint, and resolve every open consequence and conflict listed below (set aside one side of a conflict). \
            Leave nothing open. Give each a one-sentence reason. Then rewrite the card around the finished idea.
            """
        case .nextVersion:
            let n = idea.versions.count
            action = """
            ACTION: next version
            Version \(n) is complete and settled (see SETTLED VERSIONS). Start the next round: map what version \(n + 1) should \
            decide, such as what to add, what to cut, and what to harden, as questions with choices and as options. Build on the \
            settled decisions; do not reopen one unless it blocks the next version, and then say so in the node's detail.
            """
        case .deeper:
            action = "ACTION: deeper\nLast round the roundtable agreed on everything, so it keeps going without the person: go one level deeper where the idea is least settled, under the nodes that matter most."
        }
        var deep = ""
        if depth == .deep {
            let ls = (lenses.isEmpty ? defaultLenses : lenses).prefix(4)
            deep = """

            DEEP MODE: launch one `scout` subagent per lens below IN PARALLEL (Agent tool, subagent_type "scout", \
            description exactly "Lens: <name>"). Give each scout the idea, the action and its lens, but not the other scouts' lenses. \
            When they return, drop duplicates and weak findings, then write the nodes yourself with each node's lens set.
            LENSES: \(ls.joined(separator: ", "))\(lenses.isEmpty || lenses == defaultLenses ? "\nThese are placeholders: replace them with \(Roundtable.specialists(ls.count)). Name each lens by job title." : "")
            """
        }
        return "IDEA: \(idea.title)\nDECIDED NODES SO FAR: \(idea.decidedCount)\n\n\(idea.digest())\n\(action)\(deep)"
    }
}
