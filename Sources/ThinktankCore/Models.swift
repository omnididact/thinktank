import Foundation

enum NodeKind: String, Codable, CaseIterable {
    case question, option, constraint, term, risk, example

    // The model occasionally invents a kind; degrade instead of failing the whole turn.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = NodeKind(rawValue: raw) ?? .option
    }
}

enum NodeState: String, Codable { case active, kept, archived }

/// How settled a part of the idea is. Open items are what the map is really about.
enum Clarity: Equatable { case open, decided, candidate }

struct ThoughtNode: Identifiable, Codable, Equatable {
    var id: String
    var parent: String?          // nil = attached to the composer
    var kind: NodeKind
    var title: String
    var label: String?           // 1-3 words naming what the node is about, for the map; title stays the full question
    var detail: String
    var state: NodeState = .active
    var turn: Int
    var importance: Int = 3      // 1 = most important, 5 = least (model's rank)
    var lens: String?
    var answer: String?          // the user's own answer/definition for a question or term
    var choices: [String] = []   // the model's likely answers, so a question can be settled with one click
    var multi = false            // several choices can be true at once
    var cause: String?           // what the person did that brought this node in ("You decided: …")
    var shownAt: Int?            // answer-order test: where the picked choice sat in the shuffled order
    var byAI = false             // Claude settled this (Finish with AI, suggested answers); not done until the person accepts
    var reason: String?          // Claude's one-line why, for a node it settled

    init(id: String, parent: String?, kind: NodeKind, title: String, detail: String,
         state: NodeState = .active, turn: Int, importance: Int = 3, lens: String? = nil, choices: [String] = [], multi: Bool = false) {
        self.id = id; self.parent = parent; self.kind = kind; self.title = title; self.detail = detail
        self.state = state; self.turn = turn; self.importance = importance; self.lens = lens; self.choices = choices
        self.multi = multi
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        parent = try c.decodeIfPresent(String.self, forKey: .parent)
        kind = try c.decode(NodeKind.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
        state = try c.decodeIfPresent(NodeState.self, forKey: .state) ?? .active
        turn = try c.decodeIfPresent(Int.self, forKey: .turn) ?? 0
        importance = try c.decodeIfPresent(Int.self, forKey: .importance) ?? 3
        lens = try c.decodeIfPresent(String.self, forKey: .lens)
        answer = try c.decodeIfPresent(String.self, forKey: .answer)
        choices = try c.decodeIfPresent([String].self, forKey: .choices) ?? []
        multi = try c.decodeIfPresent(Bool.self, forKey: .multi) ?? false
        cause = try c.decodeIfPresent(String.self, forKey: .cause)
        shownAt = try c.decodeIfPresent(Int.self, forKey: .shownAt)
        byAI = try c.decodeIfPresent(Bool.self, forKey: .byAI) ?? false
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
    }

    /// What the map shows: the short label when the model gave a usable one, else the full title.
    var name: String { Self.usable(label) ?? title }

    /// The prompt asks for 1-3 words; models often add a fourth ("Must: run while awake", 7 of 56 in a test on real
    /// maps), and up to 4 words / 26 characters still fits a row untruncated. Anything longer falls back to the title.
    static func usable(_ label: String?) -> String? {
        guard let l = label?.trimmingCharacters(in: .whitespacesAndNewlines), !l.isEmpty, l.count <= 26,
              l.split(separator: " ").count <= 4 else { return nil }
        return l
    }

    /// Choices in display order. Shuffled, the order is fixed per node (seeded from its id) so it never jumps
    /// between redraws or launches; the model's order (most plausible first) stays in `choices`.
    func shown(shuffle: Bool) -> [String] {
        guard shuffle, choices.count > 1 else { return choices }
        var h: UInt64 = 0xcbf29ce484222325   // FNV-1a: Swift's hashValue changes every launch
        for b in id.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        var out = choices
        for i in stride(from: out.count - 1, to: 0, by: -1) {
            h = h &+ 0x9e3779b97f4a7c15   // SplitMix64 step
            var z = h; z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9; z = (z ^ (z >> 27)) &* 0x94d049bb133111eb; z ^= z >> 31
            out.swapAt(i, Int(z % UInt64(i + 1)))
        }
        return out
    }

    var clarity: Clarity {
        if state == .kept || !(answer ?? "").isEmpty { return .decided }
        switch kind {
        case .question, .term, .constraint, .risk: return .open
        case .option, .example: return .candidate
        }
    }
}

enum LinkKind: String, Codable, CaseIterable {
    case requires   // keeping `from` means `to` must be decided too
    case implies    // keeping `from` suggests `to`
    case excludes   // `from` and `to` can't both be kept (symmetric)

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = LinkKind(rawValue: raw) ?? .implies
    }
}

enum LinkStatus: String, Codable { case proposed, confirmed, rejected }

struct Link: Codable, Equatable, Identifiable {
    var from: String
    var to: String
    var kind: LinkKind
    var why: String
    var source = "model"         // "model" or "user"
    var status: LinkStatus = .proposed
    var id: String { "\(from)>\(kind.rawValue)>\(to)" }
}

struct GlossaryEntry: Codable, Equatable, Identifiable {
    var term: String
    var definition: String
    var id: String { term }
}

/// One sentence of the concept card and the nodes it rests on, so the card can be traced and corrected.
struct Claim: Codable, Equatable, Identifiable {
    var text: String
    var nodes: [String]
    var id: String { text }

    init(text: String, nodes: [String] = []) { self.text = text; self.nodes = nodes }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        nodes = try c.decodeIfPresent([String].self, forKey: .nodes) ?? []
    }
}

struct Card: Codable, Equatable {
    var title: String
    var summary: String
    var glossary: [GlossaryEntry]
    var renderHTML: String?
    var claims: [Claim]
    var stage: String?           // "wireframe" while the idea is loose, "mock" once enough is decided

    enum CodingKeys: String, CodingKey { case title, summary, glossary, claims, stage, renderHTML = "render_html" }

    init(title: String, summary: String, glossary: [GlossaryEntry] = [], renderHTML: String? = nil,
         claims: [Claim] = [], stage: String? = nil) {
        self.title = title; self.summary = summary; self.glossary = glossary; self.renderHTML = renderHTML
        self.claims = claims; self.stage = stage
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        glossary = try c.decodeIfPresent([GlossaryEntry].self, forKey: .glossary) ?? []
        claims = try c.decodeIfPresent([Claim].self, forKey: .claims) ?? []
        let html = try c.decodeIfPresent(String.self, forKey: .renderHTML)
        renderHTML = (html?.isEmpty ?? true) ? nil : html
        let s = try c.decodeIfPresent(String.self, forKey: .stage)
        stage = (s?.isEmpty ?? true) ? nil : s
    }
}

/// What the model returns each turn: only NEW nodes and links, plus the full replacement card.
struct NewNode: Codable, Equatable {
    var id: String
    var parent: String
    var kind: NodeKind
    var title: String
    var label: String?
    var detail: String
    var importance: Int
    var lens: String?
    var choices: [String]
    var multi: Bool

    init(id: String, parent: String, kind: NodeKind, title: String, label: String? = nil, detail: String = "", importance: Int = 3,
         lens: String? = nil, choices: [String] = [], multi: Bool = false) {
        self.id = id; self.parent = parent; self.kind = kind; self.title = title; self.label = label; self.detail = detail
        self.importance = importance; self.lens = lens; self.choices = choices; self.multi = multi
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        parent = try c.decodeIfPresent(String.self, forKey: .parent) ?? "root"
        kind = try c.decodeIfPresent(NodeKind.self, forKey: .kind) ?? .option
        title = try c.decode(String.self, forKey: .title)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
        importance = min(5, max(1, try c.decodeIfPresent(Int.self, forKey: .importance) ?? 3))
        let l = try c.decodeIfPresent(String.self, forKey: .lens)
        lens = (l?.isEmpty ?? true) ? nil : l
        let cs = try c.decodeIfPresent([String].self, forKey: .choices) ?? []
        choices = Array(cs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(4))
        multi = try c.decodeIfPresent(Bool.self, forKey: .multi) ?? false
    }
}

struct NewLink: Codable, Equatable {
    var from: String
    var to: String
    var kind: LinkKind
    var why: String
}

/// Claude settling an existing node (Finish with AI): answer it, pick it, or set it aside, with a reason.
struct Settle: Codable, Equatable {
    var id: String
    var answer: String = ""
    var pick = false
    var setAside = false
    var reason: String = ""
    enum CodingKeys: String, CodingKey { case id, answer, pick, setAside = "set_aside", reason }

    init(id: String, answer: String = "", pick: Bool = false, setAside: Bool = false, reason: String = "") {
        self.id = id; self.answer = answer; self.pick = pick; self.setAside = setAside; self.reason = reason
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        answer = try c.decodeIfPresent(String.self, forKey: .answer) ?? ""
        pick = try c.decodeIfPresent(Bool.self, forKey: .pick) ?? false
        setAside = try c.decodeIfPresent(Bool.self, forKey: .setAside) ?? false
        reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
    }
}

/// One seat's turn to speak in a solo roundtable.
struct SeatSays: Codable, Equatable { var seat: String; var to: String? = nil; var says: String }

/// A sharper map name for a node already on the map.
struct Relabel: Codable, Equatable { var id: String; var label: String }

struct TurnResult: Codable, Equatable {
    var nodes: [NewNode]
    var settle: [Settle] = []
    var relabel: [Relabel] = []
    var table: [SeatSays] = []   // a solo roundtable's conversation: what each seat said
    var says = ""                // a roundtable seat's line, and who it answers
    var to = ""
    var links: [NewLink]
    var lenses: [String]
    var card: Card

    init(nodes: [NewNode], settle: [Settle] = [], links: [NewLink] = [], lenses: [String] = [], card: Card) {
        self.nodes = nodes; self.settle = settle; self.links = links; self.lenses = lenses; self.card = card
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        nodes = try c.decodeIfPresent([NewNode].self, forKey: .nodes) ?? []
        settle = try c.decodeIfPresent([Settle].self, forKey: .settle) ?? []
        relabel = try c.decodeIfPresent([Relabel].self, forKey: .relabel) ?? []
        table = try c.decodeIfPresent([SeatSays].self, forKey: .table) ?? []
        says = try c.decodeIfPresent(String.self, forKey: .says) ?? ""
        to = try c.decodeIfPresent(String.self, forKey: .to) ?? ""
        links = try c.decodeIfPresent([NewLink].self, forKey: .links) ?? []
        lenses = try c.decodeIfPresent([String].self, forKey: .lenses) ?? []
        card = try c.decode(Card.self, forKey: .card)
    }
}

struct Idea: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var created = Date()
    var updated = Date()
    var sessionID: String?
    var nodes: [ThoughtNode] = []
    var links: [Link] = []
    var card: Card?
    var turns = 0
    var lenses: [String] = []        // lenses the model suggested last; the user can edit before a deep run
    var corrections: [String] = []   // card claims the user marked wrong, fed back to the model
    var origin: String?              // e.g. the bridge question this idea was spun out of
    var enough = false               // the person has had enough questions; turns add none until they ask
    var sealed: Set<String> = []     // complete top-level branches, folded and closed to new nodes (see Completion.swift)
    var reopened: Set<String> = []   // complete branches the person reopened; they seal again once complete after a change
    var versions: [Version] = []     // each time the whole idea was complete, what it settled into
    var table: [TableMessage] = []   // what the roundtable said, round by round
    var cast: [CastRole] = []        // the specialists picked for this idea, in seat order
    var context: [String] = []       // project folders or files the person pointed it at (local paths; never shared)

    init(title: String) { self.title = title }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        updated = try c.decodeIfPresent(Date.self, forKey: .updated) ?? created
        sessionID = try c.decodeIfPresent(String.self, forKey: .sessionID)
        nodes = try c.decodeIfPresent([ThoughtNode].self, forKey: .nodes) ?? []
        links = try c.decodeIfPresent([Link].self, forKey: .links) ?? []
        card = try c.decodeIfPresent(Card.self, forKey: .card)
        turns = try c.decodeIfPresent(Int.self, forKey: .turns) ?? 0
        lenses = try c.decodeIfPresent([String].self, forKey: .lenses) ?? []
        corrections = try c.decodeIfPresent([String].self, forKey: .corrections) ?? []
        origin = try c.decodeIfPresent(String.self, forKey: .origin)
        enough = try c.decodeIfPresent(Bool.self, forKey: .enough) ?? false
        sealed = try c.decodeIfPresent(Set<String>.self, forKey: .sealed) ?? []
        reopened = try c.decodeIfPresent(Set<String>.self, forKey: .reopened) ?? []
        versions = try c.decodeIfPresent([Version].self, forKey: .versions) ?? []
        table = try c.decodeIfPresent([TableMessage].self, forKey: .table) ?? []
        cast = try c.decodeIfPresent([CastRole].self, forKey: .cast) ?? []
        context = try c.decodeIfPresent([String].self, forKey: .context) ?? []
    }

    /// A copy safe to hand to someone else: no local paths, no session.
    var shareable: Idea { var i = self; i.context = []; i.sessionID = nil; return i }
}

/// A specialist at the roundtable: the job title, and what they know that matters for this idea.
struct CastRole: Codable, Equatable { var role: String; var brief: String = "" }

/// One line of the roundtable's conversation: a seat making its case, or the chair's verdict.
struct TableMessage: Codable, Equatable, Identifiable {
    var id = UUID()
    var round: Int
    var role: Speaker
    var model: String         // who played it
    var text: String
    var proposals: [String] = []
    var name: String? = nil   // the seat's character, e.g. "Vera"
    var to: String? = nil     // who it answers: a name, "you", or nil for the table
    var answersThePerson: Bool { to?.lowercased() == "you" }
}

/// Who said a line at the table. Saved as a plain name ("You", "Chair" or the seat's specialty), as ideas always were.
enum Speaker: Equatable, Sendable, Codable {
    case you, chair, seat(String)
    init(_ name: String) { self = name == "You" ? .you : name == "Chair" ? .chair : .seat(name) }
    var name: String {
        switch self {
        case .you: return "You"
        case .chair: return "Chair"
        case .seat(let role): return role
        }
    }
    init(from d: Decoder) throws { self.init(try d.singleValueContainer().decode(String.self)) }
    func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(name) }
}

/// A complete idea, frozen: the next round of the map builds on it.
struct Version: Codable, Equatable, Identifiable {
    var number: Int
    var date = Date()
    var title: String
    var summary: String
    var decisions: [String]   // "Who sends from it?: My team"
    var id: Int { number }
}

/// Answer-order test result: of the picks made with shuffled choices, how many were the model's top choice
/// and how many were simply the one shown first. Agreement shows in `top`; position bias in `first`.
struct AnswerOrderTally: Equatable {
    var picks = 0, top = 0, first = 0
    var chance = 0.0   // the share a random pick would hit, averaged over the questions

    init(_ ideas: [Idea]) {
        var sum = 0.0
        for n in ideas.flatMap(\.nodes) {
            guard let at = n.shownAt, let a = n.answer, !n.choices.isEmpty else { continue }
            picks += 1; sum += 1 / Double(n.choices.count)
            if a == n.choices[0] { top += 1 }
            if at == 0 { first += 1 }
        }
        chance = picks == 0 ? 0 : sum / Double(picks)
    }
}
