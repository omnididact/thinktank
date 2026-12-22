import Foundation

/// One thinker at the roundtable: a role (which also becomes the lens of the nodes it raises) and the model that plays it.
struct Seat: Identifiable, Equatable, Codable {
    var role: String
    var model: String
    var effort: String = ""
    var brief: String = ""   // what this specialist knows that matters here
    var id: String { role }
    /// Nobody picked yet: a specialist is chosen for the idea when the table meets.
    var isOpen: Bool { role.range(of: #"^Specialist [0-9]+$"#, options: .regularExpression) != nil }   // only `open`'s own names: "Specialist nurse" is a person
    static func open(_ i: Int) -> String { "Specialist \(i + 1)" }
}

/// Roundtable: several thinkers argue the idea out in turn, a chair weighs them, and only where they genuinely split
/// does the person decide. A solo cast is one model holding the table in one call; a mixed table gives each seat its
/// own model (the gain in multi-model discussion comes from different models, not copies of one).
enum Roundtable {
    static let roles: [(name: String, brief: String)] = [
        ("Skeptic", "You hunt for what is wrong, missing or risky, and argue against the direction the others would favour."),
        ("User advocate", "You speak for the people who will use it: what they need, what they fear, what they would never do."),
        ("Builder", "You think about how it actually gets made: the simplest version that works, its cost, and the order of work."),
        ("Wildcard", "You bring the unexpected: an analogy from another field, a reframing, the option nobody listed."),
    ]
    static func brief(_ role: String) -> String {
        roles.first { $0.name == role }?.brief ?? "You bring the expertise of a \(role): what someone in that role sees that others miss."
    }

    /// Who a table of this size needs: one seat is a generalist in the idea's field, and each extra seat narrows them all.
    static func specialists(_ n: Int) -> String {
        switch n {
        case ...1: return "one generalist who knows the whole field this idea belongs to"
        case 2, 3: return "the \(n) main disciplines this idea needs, each covering a broad part of its field"
        case 4: return "4 specialists, each owning a different hard part of this exact idea"
        default: return "\(n) narrow specialists, each owning one precise problem inside this exact idea, as narrow as real job titles get"
        }
    }

    static let castSystem = "You pick who should sit at a roundtable about an idea. Answer only with the JSON asked for."
    static let castSchema = #"{"additionalProperties":false,"properties":{"seats":{"items":{"additionalProperties":false,"properties":{"brief":{"type":"string"},"role":{"type":"string"}},"required":["role","brief"],"type":"object"},"type":"array"}},"required":["seats"],"type":"object"}"#

    static func castPrompt(_ digest: String, seats: [Seat]) -> String {
        let open = seats.filter(\.isOpen).count, taken = seats.filter { !$0.isOpen }.map(\.role)
        return """
        \(digest)

        A table of \(seats.count) needs \(specialists(seats.count)).\(taken.isEmpty ? "" : " Already seated: \(taken.joined(separator: ", ")).")
        Pick \(open) \(open == 1 ? "person" : "people") to seat. Choose by what could make or break this idea, in its own \
        subject, not by a stock team: a bakery needs a baker before it needs a developer. No overlaps, and no "Expert", \
        "Skeptic", "Strategist" or "Visionary".\(open > 1 ? " Put first whoever is best placed to say why it would fail." : "")
        role: a real job title, 1 to 3 words, at most 28 characters. brief: "You know…", one sentence of at most 22 words, on \
        what they've learned the hard way that matters here. No statistics: nobody has checked them.
        """
    }

    /// Fills the open seats with specialists picked for the idea. If that call fails, the suggested angles sit in.
    static func fill(_ seats: [Seat], digest: String, lenses: [String], base: ThinkRequest, runner: Thinking) async throws -> [Seat] {
        guard seats.contains(where: \.isOpen) else { return seats }
        let ask = castAsk(base, digest: digest, seats: seats)
        var picked: [CastRole] = []
        do { picked = try ask.decode(try await runner.run(ask.request) { _ in }) } catch { try Task.checkCancellation() }
        picked += cast(for: lenses, count: seats.count).map { CastRole(role: $0) }
        picked += (0..<seats.count).map { CastRole(role: "Generalist \($0 + 1)") }   // more seats than names
        var out = seats
        for i in out.indices where out[i].isOpen {
            while let p = picked.first {
                picked.removeFirst()
                let name = p.role.trimmingCharacters(in: .whitespacesAndNewlines)
                if name.isEmpty || out.contains(where: { $0.role.caseInsensitiveCompare(name) == .orderedSame }) { continue }
                out[i].role = name; out[i].brief = p.brief
                break
            }
        }
        return out
    }

    private static func castAsk(_ base: ThinkRequest, digest: String, seats: [Seat]) -> Ask<[CastRole]> {
        struct Cast: Decodable { var seats: [CastRole] }
        var r = base
        r.purpose = .cast; r.system = castSystem; r.schema = castSchema; r.prompt = castPrompt(digest, seats: seats)
        r.resume = nil; r.deep = false; r.dirs = []
        return Ask(request: r) { try StreamParser.decode(Cast.self, $0).seats }
    }

    /// The stand-in table when nobody could be picked: the angles suggested for this idea, padded with the defaults.
    static func cast(for lenses: [String], count: Int = 4) -> [String] {
        var out = count == 1 ? ["Generalist"] : ["Skeptic"]
        for l in lenses + roles.map(\.name) + ["Domain expert", "Newcomer"] where out.count < count {
            let t = l.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty, !out.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) { out.append(t) }
        }
        return out
    }

    /// The chair's verdict, in one line for the transcript, from what it actually returned.
    static func verdict(_ t: TurnResult) -> String {
        let splits = t.nodes.filter { $0.kind == .question }.map { "“\($0.title)”" }
        let agreed = t.nodes.filter { $0.kind != .question }.map { $0.label ?? $0.title }
        var s = agreed.isEmpty ? "" : "Agreed: \(agreed.joined(separator: ", ")). "
        if !t.settle.isEmpty { s += "Settled \(t.settle.count) question\(t.settle.count == 1 ? "" : "s"), yours to check. " }
        s += splits.isEmpty ? "Nothing left to fight over." : "Split on \(splits.joined(separator: " and ")). Your call."
        return s
    }

    static let maxRounds = 2   // default: automatic rounds before the table must hand back to the person

    /// The table hands back to the person once it has something for them to decide: a split (a new question) or an
    /// agreed answer to review. Otherwise it takes another round, up to the limit.
    static func keepsGoing(_ turn: TurnResult, round: Int, limit: Int) -> Bool {
        round < limit && turn.settle.isEmpty && !turn.nodes.contains { $0.kind == .question }
    }

    // MARK: Seating

    /// Who sits now. Specialists stay the ones picked for this idea (`cast`), else the ones already seated; seats nobody
    /// was picked for yet are open until the table meets. Models follow the ready providers unless the person `recast` one.
    static func seating(_ count: Int, cast: [CastRole], seated: [Seat], recast: Bool,
                        current: String, ready: [ProviderStatus], free: [ModelOption]) -> [Seat] {
        let who = cast.count == count ? cast : seated.count == count ? seated.map { CastRole(role: $0.role, brief: $0.brief) }
            : (0..<count).map { CastRole(role: Seat.open($0)) }
        var out = defaultSeats(current: current, ready: ready, roles: who.map(\.role), free: free)
        for i in out.indices {
            out[i].brief = who[i].brief
            if recast, seated.count == out.count { out[i].model = seated[i].model; out[i].effort = seated[i].effort }
        }
        return out
    }

    /// The specialists to save with the idea: none until every seat is somebody.
    static func castRoles(_ seats: [Seat]) -> [CastRole] {
        seats.contains(where: \.isOpen) ? [] : seats.map { CastRole(role: $0.role, brief: $0.brief) }
    }

    /// Who chairs: a solo table is one call on its seats' model; a mixed one is chaired by the picked model.
    static func chairModel(_ seats: [Seat], picked: String) -> String { isSolo(seats) ? seats.first?.model ?? picked : picked }

    /// Seats over the providers that can run now. Several cloud providers: a mixed table, the current model in the first
    /// seat. One provider: a solo cast on the current model. Local models join only when nothing else can.
    static func defaultSeats(current: String, ready: [ProviderStatus], roles names: [String] = roles.map(\.name), free: [ModelOption] = []) -> [Seat] {
        if !free.isEmpty {   // free models only: a mixed table across different free models
            return names.enumerated().map { i, name in Seat(role: name, model: free[i % free.count].id, effort: effort(for: free[i % free.count])) }
        }
        let cloud = ready.filter { !$0.provider.isLocal }
        let pool = cloud.count >= 2 ? cloud : []
        let mine = Provider.parse(current).provider
        let ordered = pool.filter { $0.provider == mine } + pool.filter { $0.provider != mine }
        return names.enumerated().map { i, name in
            guard !ordered.isEmpty else { return Seat(role: name, model: current) }
            let p = ordered[i % ordered.count]
            let m = p.provider == mine ? (p.models.first { $0.id == current } ?? p.models[0]) : p.models[0]
            return Seat(role: name, model: m.id, effort: effort(for: m))
        }
    }

    static func effort(for m: ModelOption) -> String {
        m.defaultEffort ?? (m.efforts.contains("medium") ? "medium" : m.efforts.first ?? "")
    }

    static func isSolo(_ seats: [Seat]) -> Bool { Set(seats.map(\.model)).count <= 1 }
    /// What one round costs, shown before it runs.
    static func calls(_ seats: [Seat], crosstalk: Bool = true) -> Int {
        (isSolo(seats) ? 1 : seats.count * (crosstalk ? 2 : 1) + 1) + (seats.contains(where: \.isOpen) ? 1 : 0)   // laps, the chair, and picking who sits
    }

    // MARK: Characters

    /// A seat is a person, not a job title: a name and a way of talking, the same in every round.
    struct Persona: Equatable { let name: String; let voice: String }
    static let names = ["Vera", "Sam", "Bo", "Juno", "Iris", "Theo", "Nadia", "Ravi", "Milo", "Ada", "Kofi", "Lena", "Omar", "Tess", "Hugo", "Mei"]
    static let voices = [
        "dry and blunt; always asks what breaks first",
        "warm; makes the point with a short story about a real person",
        "fast and practical; talks in steps, costs and what to cut",
        "playful; jumps to an analogy from a completely different field",
        "precise; wants a number or a concrete example before agreeing",
        "calm; zooms out to what it is really for",
    ]
    private static let fixed: [String: (Int, Int)] = ["Skeptic": (0, 0), "User advocate": (1, 1), "Builder": (2, 2), "Wildcard": (3, 3)]

    /// Characters for a table, by role. The four standing roles always get the same names; other specialties get a
    /// stable one from their name, never two alike at one table.
    static func personas(_ roles: [String]) -> [String: Persona] {
        var used = Set<String>(), out: [String: Persona] = [:]
        for role in roles.sorted(by: { fixed[$0] != nil && fixed[$1] == nil }) {
            let h = hash(role)
            var n = fixed[role]?.0 ?? (h % names.count)
            while used.contains(names[n]) { n = (n + 1) % names.count }
            used.insert(names[n])
            out[role] = Persona(name: names[n], voice: voices[fixed[role]?.1 ?? (h / 7 % voices.count)])
        }
        return out
    }

    private static func hash(_ s: String) -> Int {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.lowercased().utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return Int(h % 1_000_003)
    }

    // MARK: Prompts

    static let talkRules = """
    Talk like a person in a lively group chat, not a report: one or two short sentences, 25 words at most, first \
    person, in your own voice. Make one point. Fragments are fine. \(Prompt.voice) Use names. Disagree openly when you disagree, and don't wrap up, summarize \
    or be polite about it.
    """

    /// The last part of the conversation, so callbacks and grudges carry over between rounds.
    static func history(_ table: [TableMessage], limit: Int = 12) -> String {
        let lines = table.suffix(limit).map { m -> String in
            let who: String
            switch m.role {
            case .you: who = "The person"
            case .chair: who = "Chair"
            case .seat(let role): who = "\(m.name ?? role) (\(role))"
            }
            return "- \(who)\(m.to.map { " → \($0)" } ?? ""): \(m.text)"
        }
        return lines.isEmpty ? "" : "\n\nEARLIER AT THE TABLE (call back to it when it helps):\n" + lines.joined(separator: "\n")
    }

    private static func who(_ seat: Seat, _ p: Persona, _ seats: [Seat]) -> String {
        "You are \(p.name), the \(seat.role). \(brief(seat)) \(argues(seat, seats))Your voice: \(p.voice)."
    }
    private static func brief(_ s: Seat) -> String { s.brief.isEmpty ? brief(s.role) : s.brief }
    /// Someone must argue against: the first seat, from its own expertise.
    private static func argues(_ seat: Seat, _ seats: [Seat]) -> String {
        seats.count > 1 && seat == seats[0] ? "At this table you argue against the direction the others favour, using what you know. " : ""
    }

    private static func room(_ seats: [Seat], _ cast: [String: Persona], except: String? = nil) -> String {
        seats.filter { $0.role != except }.map { "\(cast[$0.role]?.name ?? $0.role) (\($0.role))" }.joined(separator: ", ")
    }

    private static func heard(_ said: String?) -> String {
        guard let said, !said.isEmpty else { return "" }
        return "\n\nThe person just said to the table: “\(said)”. React to it; you may answer them directly as “you”."
    }

    static func seatPrompt(_ base: String, seat: Seat, seats: [Seat], talk: [String] = [], history: String = "", said: String? = nil) -> String {
        let cast = personas(seats.map(\.role)), p = cast[seat.role] ?? Persona(name: seat.role, voice: "")
        let turn = talk.isEmpty ? """
            You speak first: open with your strongest point. Leave "to" empty, or write "you" for the person.
            """ : """
            It's your turn. SAID SO FAR THIS ROUND, in order:
            \(talk.joined(separator: "\n"))
            Answer what was just said, or whoever you most disagree with: push back, build on it, or concede. "to" is \
            the name of the person you answer. Never give a speech that ignores them.
            """
        return base + history + heard(said) + """


        ROUNDTABLE SEAT: \(who(seat, p, seats)) Speak from your specialty: say what only you would know. Also at the table: \(room(seats, cast, except: seat.role)). Write "to" and "says" \
        FIRST: your line to the table (it is shown live as you type). \(turn)
        \(talkRules) Then propose nodes on your own: the others cannot see them, and a chair compares everyone \
        afterwards. Don't just echo the talk. Propose your strongest nodes from your angle, \
        including at least one the others are unlikely to think of, and set each node's lens to "\(seat.role)". \
        settle and relabel stay empty; card.title and card.summary can be empty.
        """
    }

    /// The seat schema: the turn schema with "to" and "says" first, so the line streams before the nodes.
    static let seatSchema: String = Prompt.schema
        .replacingOccurrences(of: #""properties":{"nodes""#, with: #""properties":{"to":{"type":"string"},"says":{"type":"string"},"nodes""#)
        .replacingOccurrences(of: #""required":["nodes","#, with: #""required":["to","says","nodes","#)

    static let replySystem = "You are one person at a roundtable discussion. Answer only with the JSON asked for."
    static let replySchema = #"{"additionalProperties":false,"properties":{"replies":{"items":{"additionalProperties":false,"properties":{"says":{"type":"string"},"to":{"type":"string"}},"required":["to","says"],"type":"object"},"type":"array"}},"required":["replies"],"type":"object"}"#

    /// Crosstalk: a second lap, each seat answering what has been said up to its turn.
    static func replyPrompt(topic: String, seat: Seat, seats: [Seat], talk: [String], history: String = "", said: String? = nil) -> String {
        let cast = personas(seats.map(\.role)), p = cast[seat.role] ?? Persona(name: seat.role, voice: "")
        return """
        \(who(seat, p, seats)) The roundtable is working on: “\(topic)”.\(history)\(heard(said))

        SAID SO FAR THIS ROUND, in order:
        \(talk.joined(separator: "\n"))

        It's your turn again. Give one reply (two only if two people need an answer), to someone by name ("to" is their \
        name, or "you" for the person). Start from the latest lines, above all any aimed at you, and don't repeat \
        yourself: push back, build on it, or concede if they convinced you. Hold your ground \
        where you still disagree. \(talkRules)
        """
    }

    static let chairRules = """
    - Merge duplicates, keep the strongest, drop weak ones. Set each node's lens to the seat that raised it.
    - Where the seats agree on a direction, propose it as nodes as usual.
    - Where seats genuinely disagree about something that would change what gets built, do not pick a winner: add ONE \
    question node for that split, importance 1, whose choices are the competing positions (at most 5 words each) and \
    whose detail names which seat holds which and why, one short clause each. At most 2 splits. These are what the \
    person decides.
    - Where every seat that touched an existing open question gives the same answer, you may settle it with that answer \
    and a reason starting "The table agreed:". The person reviews it like any choice you make.
    - The usual output rules still apply, including at most 6 new nodes.
    """

    static func chairPrompt(_ base: String, proposals: [(Seat, TurnResult)], talk: [String] = []) -> String {
        let letters = Array("ABCDEFGH")
        let body = proposals.enumerated().map { i, p in
            let (seat, t) = p
            let tag = String(letters[i % letters.count])
            var s = "SEAT \(tag) — \(seat.role):\n"
            s += t.nodes.map { n in
                var l = "  \(tag).\(n.id) | \(n.kind.rawValue) | parent \(n.parent) | \(n.label ?? "-") | \(n.title) — \(n.detail)"
                if !n.choices.isEmpty { l += " | choices: " + n.choices.joined(separator: " / ") }
                return l
            }.joined(separator: "\n")
            if !t.links.isEmpty { s += "\n" + t.links.map { "  \(tag).\($0.from) \($0.kind.rawValue) \(tag).\($0.to) — \($0.why)" }.joined(separator: "\n") }
            return s
        }.joined(separator: "\n\n")
        let conversation = talk.isEmpty ? "" : "\n\nWHAT THEY SAID TO EACH OTHER (a seat still holding out is a split, not a consensus):\n" + talk.joined(separator: "\n")
        return base + """


        ROUNDTABLE CHAIR: \(proposals.count) seats argued this out in turn; their proposals are below \
        (which model played which seat is hidden, so weigh the arguments, not the source). You are not a seat. Their \
        node ids are theirs, not the map's: write your own nodes, with parents that are live map ids, "root", or your \
        own new ids.
        \(chairRules)

        PROPOSALS:
        \(body)\(conversation)
        """
    }

    /// The turn schema plus "table" first: a solo cast writes the conversation, then the nodes it led to.
    static let soloSchema: String = {
        let says = #"{"type":"array","items":{"additionalProperties":false,"properties":{"says":{"type":"string"},"seat":{"type":"string"},"to":{"type":"string"}},"required":["seat","to","says"],"type":"object"}}"#
        return Prompt.schema
            .replacingOccurrences(of: #""properties":{"nodes""#, with: #""properties":{"table":"# + says + #","nodes""#)
            .replacingOccurrences(of: #""required":["nodes","#, with: #""required":["table","nodes","#)
    }()

    static func soloPrompt(_ base: String, seats: [Seat], history: String = "", said: String? = nil) -> String {
        let cast = personas(seats.map(\.role))
        let list = seats.map { s in
            let p = cast[s.role]!
            return "\(p.name), the \(s.role) (\(brief(s)) Voice: \(p.voice))"
        }.joined(separator: "; ")
        if seats.count == 1 {
            return base + history + heard(said) + """


            ROUNDTABLE (one model, one seat): you are \(list). Think the idea through with the person. Write "table" FIRST (it \
            is shown live as you type): 2 to 4 short turns, "seat" exactly "\(seats[0].role)" and "to" "you". Say what someone who \
            knows this field sees first, and where you'd push back. \(talkRules) Set each node's lens to "\(seats[0].role)". \
            Where you're truly torn, add ONE question node, importance 1, with the positions as its choices.
            """
        }
        return base + history + heard(said) + """


        ROUNDTABLE (one model plays every seat): hold a lively roundtable with \(list). Write the conversation FIRST in \
        "table" (it is shown live as you type): 6 to 10 short turns. One seat opens; every turn after \
        that answers something already said, by name: push back, build on, concede when convinced. No separate speeches. "seat" is the seat's role exactly as given; \
        "to" is who it answers (a name, "you" for the person, or "" for the whole table). \(talkRules) Every voice must \
        sound different and speak from its own specialty, and the \(seats[0].role) holds out against the direction the others favour. Set each node's lens to the \
        seat that raised it. Then chair it:
        \(chairRules)
        """
    }

    /// A line of the conversation while it is being written; `key` names the same line across updates.
    struct LiveLine: Sendable, Equatable {
        var key: String
        var role: String
        var to: String?
        var text: String
        var done: Bool
    }

    /// Where a seat is in the round.
    enum SeatState: Equatable, Sendable {
        case waiting, thinking, proposed([String]), failed(String), replying, replied, quiet
        var label: String {
            switch self {
            case .waiting: return "Waiting"
            case .thinking: return "Thinking…"
            case .proposed(let p): return "Proposed \(p.count)"
            case .failed: return "Couldn't answer"
            case .replying: return "Replying…"
            case .replied: return "Replied"
            case .quiet: return "Stayed quiet"
            }
        }
        var isDone: Bool {
            switch self {
            case .proposed, .failed, .replied, .quiet: return true
            case .waiting, .thinking, .replying: return false
            }
        }
    }

    /// One round as the person watches it: who is seated, where each seat is, and the transcript so far.
    struct Meeting {
        let round: Int
        private(set) var seats: [Seat] = []
        private(set) var chairModel = ""
        /// Each seat of a mixed table, once everyone at it is somebody.
        private(set) var scouts: [Scout] = []
        private(set) var lines: [TableMessage] = []
        private(set) var typing: Set<UUID> = []   // lines still being typed
        private var keys: [String: UUID] = [:]
        private(set) var isLive = true

        init(round: Int, seats: [Seat], picked: String) { self.round = round; seat(seats, picked: picked) }

        mutating func seat(_ seats: [Seat], picked: String) {
            self.seats = seats
            chairModel = Roundtable.chairModel(seats, picked: picked)
            scouts = Roundtable.isSolo(seats) || seats.contains(where: \.isOpen) ? []
                : seats.map { Scout(id: $0.role, lens: $0.role, model: $0.model, seat: .waiting) }
        }

        /// Lines that arrived or grew.
        mutating func hear(_ batch: [LiveLine]) {
            let cast = Roundtable.personas(seats.map(\.role))
            for l in batch {
                let i = keys[l.key].flatMap { id in lines.firstIndex { $0.id == id } } ?? lines.count
                if i == lines.count {
                    let m = TableMessage(round: round, role: .seat(""), model: "", text: "")
                    keys[l.key] = m.id; lines.append(m)
                }
                // Who speaks can still be half-written when a line first appears, so it's read on every update.
                lines[i].role = Speaker(l.role); lines[i].name = cast[l.role]?.name
                lines[i].model = seats.first { $0.role == l.role }?.model ?? chairModel
                lines[i].text = l.text; lines[i].to = l.to
                if l.done { typing.remove(lines[i].id) } else { typing.insert(lines[i].id) }
            }
        }

        mutating func move(_ role: String, to state: SeatState) {
            if case .proposed(let p) = state, let id = keys["o-\(role)"], let i = lines.firstIndex(where: { $0.id == id }) {
                lines[i].proposals = p   // pinned to its opening line
            }
            guard let i = scouts.firstIndex(where: { $0.id == role }) else { return }
            scouts[i].seat = state
        }

        /// Seats that dropped out of this round and why, to tell the person.
        var warning: String? {
            let out = scouts.compactMap { s -> String? in
                guard case .failed(let why) = s.seat else { return nil }
                return "\(s.lens) couldn’t answer: \(why.clipped(160))"
            }
            return out.isEmpty ? nil : out.joined(separator: "\n")
        }

        /// Seats that have the floor but not yet a word up.
        var yetToSpeak: [Scout] {
            let speaking = Set(lines.filter { typing.contains($0.id) }.map(\.role.name))
            return scouts.filter { s in
                let said = lines.filter { $0.role.name == s.lens }.count
                guard !speaking.contains(s.lens) else { return false }
                switch s.seat {
                case .thinking: return said == 0
                case .replying: return said <= 1
                default: return false
                }
            }
        }
        /// Nobody is talking and no seat is left to: the chair is next.
        var chairHasFloor: Bool { typing.isEmpty && scouts.allSatisfy(\.done) }

        /// Ends the round: what was said, for the idea to keep.
        mutating func adjourn() -> [TableMessage] {
            let said = lines.filter { !$0.text.isEmpty }
            lines = []; typing = []; keys = [:]; isLive = false
            return said
        }

        /// The chair's verdict closes the round. A solo cast has no separate seat calls, so each seat's part is read off
        /// the lens of the nodes it raised.
        mutating func close(_ turn: TurnResult) -> [TableMessage] {
            if Roundtable.isSolo(seats) {
                for s in seats {
                    let mine = turn.nodes.filter { $0.lens?.caseInsensitiveCompare(s.role) == .orderedSame }
                    if !mine.isEmpty, let i = lines.firstIndex(where: { $0.role.name == s.role }) { lines[i].proposals = mine.map { $0.label ?? $0.title } }
                }
            }
            return adjourn() + [TableMessage(round: round, role: .chair, model: chairModel, text: Roundtable.verdict(turn))]
        }
    }

    private struct Reply: Decodable { var to: String?; var says: String }

    /// A seat's first turn: its line, then the nodes it proposes.
    private static func seatAsk(_ base: ThinkRequest, _ seat: Seat, seats: [Seat], talk: [String], history: String, said: String?) -> Ask<TurnResult> {
        var r = base
        r.purpose = .seat(role: seat.role); r.model = seat.model; r.effort = seat.effort; r.resume = nil; r.deep = false
        r.prompt = seatPrompt(base.prompt, seat: seat, seats: seats, talk: talk, history: history, said: said)
        r.schema = seatSchema
        return Ask(request: r, decode: StreamParser.decodeTurn)
    }

    private static func replyAsk(_ base: ThinkRequest, _ seat: Seat, seats: [Seat], topic: String, talk: [String],
                                 history: String, said: String?) -> Ask<[Reply]> {
        struct Replies: Decodable { var replies: [Reply] }
        var r = base
        r.purpose = .reply(role: seat.role); r.model = seat.model; r.effort = seat.effort; r.resume = nil; r.deep = false; r.dirs = []
        r.system = replySystem; r.schema = replySchema
        r.prompt = replyPrompt(topic: topic, seat: seat, seats: seats, talk: talk, history: history, said: said)
        return Ask(request: r) { try StreamParser.decode(Replies.self, $0).replies }
    }

    /// The chair's answer is the meeting's turn. A solo cast's one call writes the conversation first, so it has no proposals.
    private static func chairAsk(_ base: ThinkRequest, seats: [Seat], proposals: [(Seat, TurnResult)] = [], talk: [String] = [],
                                 history: String, said: String?) -> Ask<TurnResult> {
        let solo = isSolo(seats)
        var r = base
        r.purpose = .chair(solo: solo); r.resume = nil; r.deep = false
        r.prompt = solo ? soloPrompt(base.prompt, seats: seats, history: history, said: said) : chairPrompt(base.prompt, proposals: proposals, talk: talk)
        if solo { r.schema = soloSchema }
        return Ask(request: r, decode: StreamParser.decodeTurn)
    }

    /// One round, live. A solo cast is one call that writes the conversation, then the nodes. A mixed table
    /// takes turns: one lap where each seat hears everyone before it and answers, a second lap of replies (crosstalk),
    /// then the chair. Every line streams through `onLine` as it is typed; providers
    /// that don't stream deliver theirs whole when done. A seat that fails is skipped, not fatal.
    static func run(_ base: ThinkRequest, seats: [Seat], topic: String, history: String = "", said: String? = nil,
                    crosstalk: Bool = true, runner: Thinking,
                    onLine: @escaping @Sendable (LiveLine) -> Void,
                    onSeat: @escaping @Sendable (String, SeatState) -> Void,
                    onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> TurnResult {
        @Sendable func role(_ raw: Any?) -> String {
            let r = raw as? String ?? ""
            return seats.first { $0.role.caseInsensitiveCompare(r) == .orderedSame }?.role ?? r
        }
        @Sendable func to(_ raw: Any?) -> String? {   // models sometimes write the quote marks of "" literally
            (raw as? String).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"").union(.whitespaces)) }.flatMap { $0.isEmpty ? nil : $0 }
        }

        if isSolo(seats) {
            let chair = chairAsk(base, seats: seats, history: history, said: said)
            let draft = LiveDraft()
            let info = try await runner.run(chair.request) { e in
                onEvent(e)
                guard let (d, complete) = draft.feed(e, until: "nodes"), let rows = d["table"] as? [[String: Any]] else { return }
                for i in draft.fresh(rows.count, all: complete) {
                    onLine(LiveLine(key: "s\(i)", role: role(rows[i]["seat"]), to: to(rows[i]["to"]),
                                    text: rows[i]["says"] as? String ?? "", done: complete || i < rows.count - 1))
                }
            }
            let turn = try chair.decode(info)
            for (i, row) in turn.table.enumerated() {
                if i > 0, i >= draft.shown { try await Task.sleep(for: .seconds(1)) }   // arrived whole: still one at a time
                onLine(LiveLine(key: "s\(i)", role: role(row.seat), to: to(row.to), text: row.says, done: true))
            }
            return turn
        }

        // First lap: each seat hears everyone before it. The next one starts once a line is spoken, while the speaker's
        // nodes are still being written, so taking turns costs little time.
        let cast = personas(seats.map(\.role))
        @Sendable func spoken(_ seat: Seat, _ to: String?, _ text: String) -> String {
            "- \(cast[seat.role]?.name ?? seat.role) (\(seat.role)) → \(to ?? "the table"): \(text)"
        }
        var talk: [String] = []
        let proposals = await withTaskGroup(of: (Int, TurnResult?).self) { group in
            for (i, seat) in seats.enumerated() {
                if Task.isCancelled { break }
                let ask = seatAsk(base, seat, seats: seats, talk: talk, history: history, said: said)
                let (turn, floor) = AsyncStream.makeStream(of: String.self)   // the line this seat spoke, then the floor is free
                group.addTask {
                    defer { floor.finish() }
                    onSeat(seat.role, .thinking)
                    let draft = LiveDraft()
                    do {
                        let t = try ask.decode(try await runner.run(ask.request) { e in
                            guard let (d, complete) = draft.feed(e, until: "nodes"), let says = d["says"] as? String, !says.isEmpty else { return }
                            onLine(LiveLine(key: "o-\(seat.role)", role: seat.role, to: to(d["to"]), text: says, done: complete))
                            if complete { floor.yield(spoken(seat, to(d["to"]), says)); floor.finish() }
                        })
                        if !t.says.isEmpty {
                            onLine(LiveLine(key: "o-\(seat.role)", role: seat.role, to: to(t.to), text: t.says, done: true))
                            floor.yield(spoken(seat, to(t.to), t.says))   // ignored when it was already heard live
                        }
                        onSeat(seat.role, .proposed(t.nodes.map { $0.label ?? $0.title }))
                        return (i, t)
                    } catch {
                        onSeat(seat.role, .failed(error.localizedDescription))
                        return (i, nil)
                    }
                }
                for await line in turn { talk.append(line) }
            }
            var out: [(Int, TurnResult?)] = []
            for await r in group { out.append(r) }
            return out.sorted { $0.0 < $1.0 }.compactMap { i, t in t.map { (seats[i], $0) } }
        }
        try Task.checkCancellation()
        guard !proposals.isEmpty else { throw ThinkError.failed("No seat at the roundtable could answer. Check the seats' providers.") }

        // Second lap: now that everyone has spoken, each seat answers in turn. Only when there is someone to answer.
        let speakers = proposals.filter { !$0.1.says.isEmpty }.map(\.0)
        if crosstalk && speakers.count >= 2 {
            onEvent(.status("The table is talking it over…"))
            for seat in speakers {
                try Task.checkCancellation()
                onSeat(seat.role, .replying)
                let ask = replyAsk(base, seat, seats: seats, topic: topic, talk: talk, history: history, said: said)
                let draft = LiveDraft()
                let key = "x-\(seat.role)-"
                do {
                    let info = try await runner.run(ask.request) { e in
                        guard let (d, complete) = draft.feed(e, until: nil), let rows = d["replies"] as? [[String: Any]] else { return }
                        for j in draft.fresh(rows.count, all: complete) {
                            onLine(LiveLine(key: key + "\(j)", role: seat.role, to: to(rows[j]["to"]),
                                            text: rows[j]["says"] as? String ?? "", done: complete || j < rows.count - 1))
                        }
                    }
                    for (j, row) in try ask.decode(info).prefix(2).enumerated() {
                        onLine(LiveLine(key: key + "\(j)", role: seat.role, to: to(row.to), text: row.says, done: true))
                        talk.append(spoken(seat, to(row.to), row.says))
                    }
                    onSeat(seat.role, .replied)
                } catch {
                    onSeat(seat.role, .quiet)
                }
            }
            try Task.checkCancellation()
        }
        onEvent(.status("The chair is weighing \(proposals.count) proposals…"))
        let chair = chairAsk(base, seats: seats, proposals: proposals, talk: talk, history: history, said: said)
        return try chair.decode(try await runner.run(chair.request, onEvent: onEvent))
    }
}

/// Follows one call's structured output as it streams, so a field can be read before the call ends.
final class LiveDraft: @unchecked Sendable {
    private let lock = NSLock()
    private var json = "", closed = false
    private(set) var shown = 0   // rows reported so far

    /// Feeds one event. Returns the JSON so far, parsed, and whether the field being followed is complete (the next
    /// key, `until`, has started). Nil when the event adds nothing, or once that field is complete.
    func feed(_ e: StreamEvent, until stop: String?) -> ([String: Any], Bool)? {
        lock.lock(); defer { lock.unlock() }
        switch e {
        case .answerStarted:
            json = ""
            return nil
        case .answer(let chunk) where !closed:
            json += chunk
            if let stop, json.contains("\"\(stop)\"") { closed = true }
            return DraftParser.partial(json).map { ($0, closed) }
        default:
            return nil
        }
    }

    /// Which rows to report: the one still being typed and any new ones (all of them once complete).
    func fresh(_ count: Int, all: Bool) -> Range<Int> {
        lock.lock(); defer { lock.unlock() }
        let from = all ? 0 : max(0, min(shown, count) - 1)
        shown = count
        return from..<count
    }
}
