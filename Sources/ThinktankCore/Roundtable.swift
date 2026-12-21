import Foundation

/// One thinker at the roundtable: a role (which also becomes the lens of the nodes it raises) and the model that plays it.
struct Seat: Identifiable, Equatable, Codable {
    var role: String
    var model: String
    var effort: String = ""
    var id: String { role }
}

/// Roundtable: several thinkers work the idea independently, a chair weighs them, and only where they genuinely split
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

    /// The table fits the idea: a Skeptic always sits (someone must argue against), the other seats are the angles the
    /// AI suggested for this idea (a software idea gets a UI designer, a UX researcher…), padded with the defaults.
    static func cast(for lenses: [String], count: Int = 4) -> [String] {
        var out = ["Skeptic"]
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
        var s = agreed.isEmpty ? "" : "The table agrees on: \(agreed.joined(separator: ", ")). "
        if !t.settle.isEmpty { s += "It settled \(t.settle.count) open question\(t.settle.count == 1 ? "" : "s") for you to review. " }
        s += splits.isEmpty ? "No disagreement worth your call." : "It splits on \(splits.joined(separator: " and ")): your call."
        return s
    }

    static let maxRounds = 2   // default: automatic rounds before the table must hand back to the person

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
    static func calls(_ seats: [Seat], crosstalk: Bool = true) -> Int { isSolo(seats) ? 1 : seats.count * (crosstalk ? 2 : 1) + 1 }   // openings, replies, chair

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
    Talk like a person in a lively group chat, not a report: one or two short sentences (under 40 words), first \
    person, plain words, in your own voice. Use names. Disagree openly when you disagree, and don't wrap up, summarize \
    or be polite about it.
    """

    /// The last part of the conversation, so callbacks and grudges carry over between rounds.
    static func history(_ table: [TableMessage], limit: Int = 12) -> String {
        let lines = table.suffix(limit).map { m -> String in
            let who = m.role == "You" ? "The person" : m.role == "Chair" ? "Chair" : "\(m.name ?? m.role) (\(m.role))"
            return "- \(who)\(m.to.map { " → \($0)" } ?? ""): \(m.text)"
        }
        return lines.isEmpty ? "" : "\n\nEARLIER AT THE TABLE (call back to it when it helps):\n" + lines.joined(separator: "\n")
    }

    private static func who(_ seat: Seat, _ p: Persona) -> String {
        "You are \(p.name), the \(seat.role). \(brief(seat.role)) Your voice: \(p.voice)."
    }

    private static func room(_ seats: [Seat], _ cast: [String: Persona], except: String? = nil) -> String {
        seats.filter { $0.role != except }.map { "\(cast[$0.role]?.name ?? $0.role) (\($0.role))" }.joined(separator: ", ")
    }

    private static func heard(_ said: String?) -> String {
        guard let said, !said.isEmpty else { return "" }
        return "\n\nThe person just said to the table: “\(said)”. React to it; you may answer them directly as “you”."
    }

    static func seatPrompt(_ base: String, seat: Seat, seats: [Seat], history: String = "", said: String? = nil) -> String {
        let cast = personas(seats.map(\.role)), p = cast[seat.role] ?? Persona(name: seat.role, voice: "")
        return base + history + heard(said) + """


        ROUNDTABLE SEAT: \(who(seat, p)) Also at the table: \(room(seats, cast, except: seat.role)). Write "says" \
        FIRST: your opening line to the table (it is shown live as you type). \(talkRules) Then work alone: the others \
        cannot see your nodes, and a chair compares everyone afterwards. Propose your strongest nodes from your angle, \
        including at least one the others are unlikely to think of, and set each node's lens to "\(seat.role)". \
        settle and relabel stay empty; card.title and card.summary can be empty.
        """
    }

    /// The seat schema: the turn schema with "says" first, so the opening line streams before the nodes.
    static let seatSchema: String = Prompt.schema
        .replacingOccurrences(of: #""properties":{"nodes""#, with: #""properties":{"says":{"type":"string"},"nodes""#)
        .replacingOccurrences(of: #""required":["nodes","#, with: #""required":["says","nodes","#)

    static let replySystem = "You are one person at a roundtable discussion. Answer only with the JSON asked for."
    static let replySchema = #"{"additionalProperties":false,"properties":{"replies":{"items":{"additionalProperties":false,"properties":{"says":{"type":"string"},"to":{"type":"string"}},"required":["to","says"],"type":"object"},"type":"array"}},"required":["replies"],"type":"object"}"#

    /// Crosstalk: having heard everyone's opening, each seat answers someone by name.
    static func replyPrompt(topic: String, seat: Seat, seats: [Seat], openings: [(Seat, String)], history: String = "", said: String? = nil) -> String {
        let cast = personas(seats.map(\.role)), p = cast[seat.role] ?? Persona(name: seat.role, voice: "")
        let lines = openings.map { s, t in "- \(cast[s.role]?.name ?? s.role) (\(s.role)): \(t)" }.joined(separator: "\n")
        return """
        \(who(seat, p)) The roundtable is working on: “\(topic)”.\(history)\(heard(said))

        OPENING LINES JUST NOW:
        \(lines)

        Reply to the table: one or two replies, each to someone by name ("to" is their name, or "you" for the person). \
        React to what they actually said: push back, build on it, or concede if they convinced you. Hold your ground \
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


        ROUNDTABLE CHAIR: \(proposals.count) seats worked this independently, then talked; their proposals are below \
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
            return "\(p.name), the \(s.role) (\(brief(s.role)) Voice: \(p.voice))"
        }.joined(separator: "; ")
        return base + history + heard(said) + """


        ROUNDTABLE (one model plays every seat): hold a lively roundtable with \(list). Write the conversation FIRST in \
        "table" (it is shown live as you type): 6 to 10 short turns. Start with each seat's opening, then let them react \
        to each other by name: push back, build on, concede when convinced. "seat" is the seat's role exactly as given; \
        "to" is who it answers (a name, "you" for the person, or "" for the whole table). \(talkRules) Every voice must \
        sound different, and the Skeptic holds out against the direction the others favour. Set each node's lens to the \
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

    private struct Replies: Decodable { struct Reply: Decodable { var to: String?; var says: String }; var replies: [Reply] }

    /// One round, live. A solo cast is one call that writes the conversation, then the nodes. A mixed table has two
    /// beats: openings (each seat alone, in parallel, so they don't just agree with each other), then crosstalk (each
    /// seat answers the others by name), then the chair. Every line streams through `onLine` as it is typed; providers
    /// that don't stream deliver theirs whole when done. A seat that fails is skipped, not fatal.
    static func run(_ base: ThinkRequest, seats: [Seat], topic: String, history: String = "", said: String? = nil,
                    crosstalk: Bool = true, runner: Thinking,
                    onLine: @escaping @Sendable (LiveLine) -> Void,
                    onSeat: @escaping @Sendable (String, String, Bool, TurnResult?) -> Void,
                    onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo {
        var chair = base
        chair.resume = nil; chair.deep = false
        @Sendable func role(_ raw: Any?) -> String {
            let r = raw as? String ?? ""
            return seats.first { $0.role.caseInsensitiveCompare(r) == .orderedSame }?.role ?? r
        }
        @Sendable func to(_ raw: Any?) -> String? { (raw as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } }

        if isSolo(seats) {
            chair.prompt = soloPrompt(base.prompt, seats: seats, history: history, said: said)
            chair.schema = soloSchema
            let draft = LiveDraft()
            let info = try await runner.run(chair) { e in
                onEvent(e)
                guard let (d, complete) = draft.feed(e, until: "nodes"), let rows = d["table"] as? [[String: Any]] else { return }
                for i in draft.fresh(rows.count, all: complete) {
                    onLine(LiveLine(key: "s\(i)", role: role(rows[i]["seat"]), to: to(rows[i]["to"]),
                                    text: rows[i]["says"] as? String ?? "", done: complete || i < rows.count - 1))
                }
            }
            if let t = try? StreamParser.decodeTurn(info) {
                for (i, row) in t.table.enumerated() {
                    onLine(LiveLine(key: "s\(i)", role: role(row.seat), to: to(row.to), text: row.says, done: true))
                }
            }
            return info
        }

        // Beat 1: openings.
        let proposals = await withTaskGroup(of: (Int, TurnResult?).self) { group in
            for (i, seat) in seats.enumerated() {
                group.addTask {
                    onSeat(seat.role, "Thinking…", false, nil)
                    var r = base
                    r.model = seat.model; r.effort = seat.effort; r.resume = nil; r.deep = false
                    r.prompt = seatPrompt(base.prompt, seat: seat, seats: seats, history: history, said: said)
                    r.schema = seatSchema
                    let draft = LiveDraft()
                    do {
                        let t = try StreamParser.decodeTurn(try await runner.run(r) { e in
                            guard let (d, complete) = draft.feed(e, until: "nodes"), let says = d["says"] as? String, !says.isEmpty else { return }
                            onLine(LiveLine(key: "o-\(seat.role)", role: seat.role, to: nil, text: says, done: complete))
                        })
                        if !t.says.isEmpty { onLine(LiveLine(key: "o-\(seat.role)", role: seat.role, to: nil, text: t.says, done: true)) }
                        onSeat(seat.role, "Proposed \(t.nodes.count)", true, t)
                        return (i, t)
                    } catch {
                        onSeat(seat.role, "Couldn't answer", true, nil)
                        return (i, nil)
                    }
                }
            }
            var out: [(Int, TurnResult?)] = []
            for await r in group { out.append(r) }
            return out.sorted { $0.0 < $1.0 }.compactMap { i, t in t.map { (seats[i], $0) } }
        }
        try Task.checkCancellation()
        guard !proposals.isEmpty else { throw ThinkError.failed("No seat at the roundtable could answer. Check the seats' providers.") }

        // Beat 2: crosstalk, only when there is someone to answer.
        let cast = personas(seats.map(\.role))
        let openings = proposals.filter { !$0.1.says.isEmpty }.map { ($0.0, $0.1.says) }
        var talk = openings.map { s, t in "- \(cast[s.role]?.name ?? s.role) (\(s.role)): \(t)" }
        if crosstalk && openings.count >= 2 {
            onEvent(.status("The table is talking it over…"))
            let replies = await withTaskGroup(of: (Int, [String]).self) { group in
                for (i, (seat, _)) in openings.enumerated() {
                    group.addTask {
                        onSeat(seat.role, "Replying…", false, nil)
                        var r = base
                        r.model = seat.model; r.effort = seat.effort; r.resume = nil; r.deep = false; r.dirs = []
                        r.system = replySystem; r.schema = replySchema
                        r.prompt = replyPrompt(topic: topic, seat: seat, seats: seats, openings: openings, history: history, said: said)
                        let draft = LiveDraft()
                        let key = "x-\(seat.role)-"
                        do {
                            let info = try await runner.run(r) { e in
                                guard let (d, complete) = draft.feed(e, until: nil), let rows = d["replies"] as? [[String: Any]] else { return }
                                for j in draft.fresh(rows.count, all: complete) {
                                    onLine(LiveLine(key: key + "\(j)", role: seat.role, to: to(rows[j]["to"]),
                                                    text: rows[j]["says"] as? String ?? "", done: complete || j < rows.count - 1))
                                }
                            }
                            let said = try StreamParser.decode(Replies.self, info).replies.prefix(2)
                            for (j, row) in said.enumerated() {
                                onLine(LiveLine(key: key + "\(j)", role: seat.role, to: to(row.to), text: row.says, done: true))
                            }
                            onSeat(seat.role, "Replied", true, nil)
                            let name = cast[seat.role]?.name ?? seat.role
                            return (i, said.map { "- \(name) (\(seat.role)) → \($0.to ?? "the table"): \($0.says)" })
                        } catch {
                            onSeat(seat.role, "Stayed quiet", true, nil)
                            return (i, [])
                        }
                    }
                }
                var out: [(Int, [String])] = []
                for await r in group { out.append(r) }
                return out.sorted { $0.0 < $1.0 }.flatMap(\.1)
            }
            talk += replies
            try Task.checkCancellation()
        }
        onEvent(.status("The chair is weighing \(proposals.count) proposals…"))
        chair.prompt = chairPrompt(base.prompt, proposals: proposals, talk: talk)
        return try await runner.run(chair, onEvent: onEvent)
    }
}

/// Follows one call's structured output as it streams, so a field can be read before the call ends.
final class LiveDraft: @unchecked Sendable {
    private let lock = NSLock()
    private var json = "", index: Int?, closed = false, shown = 0

    /// Feeds one event. Returns the JSON so far, parsed, and whether the field being followed is complete (the next
    /// key, `until`, has started). Nil when the event adds nothing, or once that field is complete.
    func feed(_ e: StreamEvent, until stop: String?) -> ([String: Any], Bool)? {
        lock.lock(); defer { lock.unlock() }
        switch e {
        case .blockStart(let i, let tool):
            if tool == "StructuredOutput" { index = i; json = "" }
            return nil
        case .inputDelta(let i, let chunk) where i == index && !closed:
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
