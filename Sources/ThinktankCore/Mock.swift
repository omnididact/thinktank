import Foundation

/// Offline stand-in for the CLI (THINKTANK_MOCK=1): exercises the whole UI, including scouts
/// and bridges, without spending subscription usage.
struct MockThinker: Thinking {
    func run(_ request: ThinkRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo {
        onEvent(.status("Reading the idea…"))
        if request.deep {
            let lenses = request.prompt.components(separatedBy: "LENSES: ").last?.components(separatedBy: ", ") ?? ["Skeptic", "Analogy"]
            for (i, l) in lenses.prefix(4).enumerated() { onEvent(.scoutStarted(id: "s\(i)", lens: l.trimmingCharacters(in: .whitespacesAndNewlines))) }
            for (i, _) in lenses.prefix(4).enumerated() {
                try await Task.sleep(nanoseconds: 500_000_000)
                onEvent(.scoutStatus(id: "s\(i)", status: "Searching: prior art"))
            }
            try await Task.sleep(nanoseconds: 700_000_000)
            for (i, _) in lenses.prefix(4).enumerated() { onEvent(.scoutFinished(id: "s\(i)")) }
        }
        try await Task.sleep(nanoseconds: 500_000_000)
        if let slow = ProcessInfo.processInfo.environment["THINKTANK_MOCK_SLOW"].flatMap(Double.init) {   // a free model's pace
            try await Task.sleep(nanoseconds: UInt64(slow * 1_000_000_000))
        }

        if request.system == Roundtable.castSystem {
            let picked = Self.table.map { ["role": $0.role, "brief": $0.brief] }
            return ResultInfo(sessionID: nil, isError: false, text: "", structured: try JSONSerialization.data(withJSONObject: ["seats": picked]), cost: 0)
        }
        if request.system == Roundtable.replySystem { return try await Self.reply(request, onEvent: onEvent) }
        let data: Data
        if request.system == BridgePrompt.system || request.system == BridgePrompt.freeSystem {
            data = try JSONSerialization.data(withJSONObject: [
                "profiles": ["A", "B"].map { ["idea": $0, "purpose": "Lets people act without stopping what they're doing.",
                                                  "mechanisms": ["Short commands"], "offers": ["Speed"], "needs": ["Commands people can find"]] as [String: Any] },
                "bridges": [["question": "What if the slash-command palette served the voice assistant's need for discoverable commands?",
                             "template": "mechanism_transfer",
                             "sources": [["idea": "A", "node": firstNode(in: request.prompt, letter: "A")],
                                         ["idea": "B", "node": firstNode(in: request.prompt, letter: "B")]],
                             "why_it_might_work": "Both need users to find commands without memorizing them.",
                             "why_it_might_be_wrong": "Spoken commands can't be scanned like a visual list.",
                             "prior_art": [["title": "Raycast", "url": "https://www.raycast.com"]],
                             "counterexample": "Siri shortcuts are rarely discovered by voice alone.",
                             "status": "has_prior_art"]],
            ])
        } else if request.prompt.contains("ACTION: finish") {
            data = try JSONSerialization.data(withJSONObject: [
                "nodes": [], "settle": Self.settle(request.prompt), "links": [], "lenses": [],
                "card": ["title": "Chat composer", "summary": "A two-line composer for support agents, with saved replies behind a slash and drafts kept in every chat.",
                         "glossary": [], "claims": [], "stage": "mock", "render_html": Demo.render],
            ])
        } else {
            let parent = request.prompt.range(of: #"ACTION: (expand|alternatives|simplify|missing|mitigate|compare|show|steer) t\S+"#, options: .regularExpression)
                .map { String(request.prompt[$0].split(separator: " ").last!) } ?? "root"
            let decided = Int(request.prompt.components(separatedBy: "DECIDED NODES SO FAR: ").last?.prefix(while: \.isNumber) ?? "0") ?? 0
            let kitchen = request.prompt.range(of: #"IDEA: [^\n]*(kitchen|Kitchen)"#, options: .regularExpression) != nil
            let set = request.prompt.contains("ACTION: update") ? Demo.updates : kitchen ? Demo.kitchen : parent == "root" ? Demo.composer : Demo.commands
            // Never add what the map already has.
            var nodes = set.enumerated().filter { request.prompt.contains("ROUNDTABLE") || !request.prompt.contains($0.element.title) }.map { i, n -> [String: Any] in
                ["id": "n\(i + 1)", "parent": parent, "kind": n.kind, "title": n.title, "label": n.label, "detail": n.detail,
                 "importance": min(5, i + 1), "lens": ["Skeptic", "User", "Analogy", "Builder"][i % 4], "choices": n.choices, "multi": false]
            }
            if request.prompt.contains("ACTION: update") { nodes = Array(nodes.prefix(2)) }
            if request.prompt.contains("ROUNDTABLE SEAT"), let role = Self.speaker(request.prompt)?.role {   // each seat brings its own two
                let at = (Self.table.firstIndex { $0.role == role } ?? 0) * 2 % 6
                nodes = Array(nodes[at..<(at + 2)])
            }
            let why = kitchen ? ["Hands-free only works if it can hear you over the fan.", "Always listening and never recording can't both hold.", "Recipes by voice need step memory."]
                : ["Unsent text has to survive while you browse commands.", "A keyboard palette and voice input pull the composer two ways.", "Previews push the box past two lines."]
            let wire = "<body style='margin:0;padding:16px;background:#14161c;font:13px -apple-system;color:#888'><div style='border:2px dashed #444;border-radius:12px;height:60px'></div><div style='display:flex;gap:6px;margin-top:8px'><div style='background:#333;width:70px;height:18px;border-radius:6px'></div><div style='background:#333;width:70px;height:18px;border-radius:6px'></div></div><p>Wireframe</p></body>"
            let mock = Demo.render
            data = try JSONSerialization.data(withJSONObject: [
                "nodes": nodes,
                "links": [["from": "n2", "to": "n6", "kind": "requires", "why": why[0]],
                          ["from": "n2", "to": "n4", "kind": "excludes", "why": why[1]],
                          ["from": "n5", "to": "n3", "kind": "excludes", "why": why[2]]],
                "lenses": ["Skeptic", "Accessibility", "Analogy"],
                "card": ["title": kitchen ? "Kitchen voice assistant" : "Chat composer",
                         "summary": kitchen ? "A hands-free helper that reads recipes aloud, keeps timers and answers while you cook."
                            : "One small box where a team writes, attaches and runs commands. It stays under two lines on a phone and never loses a half-written message.",
                         "glossary": kitchen ? [["term": "Wake word", "definition": "The phrase that makes it start listening."]]
                            : [["term": "Composer", "definition": "The box a message is written in."], ["term": "Slash command", "definition": "An action picked by typing / and its name."]],
                         "claims": kitchen ? [["text": "It works with wet hands.", "nodes": ["n1"]]]
                            : [["text": "Everything starts from the one box.", "nodes": ["n1"]], ["text": "Commands come from typing a slash.", "nodes": ["n2"]]],
                         "stage": decided >= 3 ? "mock" : "wireframe",
                         "render_html": decided >= 3 ? mock : wire],
            ])
        }
        if request.system != BridgePrompt.system && request.system != BridgePrompt.freeSystem {
            // Stream the answer the way the CLI does with --include-partial-messages.
            onEvent(.thinkingTokens(120))
            for word in "Mapping the open questions first, then the options worth comparing.".split(separator: " ") {
                onEvent(.textDelta(word + " ")); try await Task.sleep(nanoseconds: 60_000_000)
            }
            // Nodes first, as the real schema asks, so the map fills in while the rest is still being written.
            var rest = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            let nodes = try JSONSerialization.data(withJSONObject: rest.removeValue(forKey: "nodes") ?? [])
            var text = "{\"nodes\":" + String(decoding: nodes, as: UTF8.self) + ","
                + String(decoding: try JSONSerialization.data(withJSONObject: rest), as: UTF8.self).dropFirst()
            // The table talks first: a seat's opening line, or a solo cast's whole conversation.
            if let speaker = Self.speaker(request.prompt), request.prompt.contains("ROUNDTABLE SEAT") {
                let line = Self.line(Self.opening, speaker.role) ?? ("", "As the \(speaker.role), I'd test this with three real users first.")
                text = "{\"to\":" + Self.json(line.to) + ",\"says\":" + Self.json(line.says) + "," + text.dropFirst()
            } else if request.prompt.contains("ROUNDTABLE (one model") {
                let talk = (Self.opening + Self.replies).enumerated().map { i, _ -> [String: String] in
                    let role = Self.table[i % 4].role, line = Self.line(i < 4 ? Self.opening : Self.replies, role)!
                    return ["seat": role, "to": line.to, "says": line.says]
                }
                text = "{\"table\":" + String(decoding: try JSONSerialization.data(withJSONObject: talk), as: UTF8.self) + "," + text.dropFirst()
            }
            try await Self.stream(text, onEvent: onEvent)
            return ResultInfo(sessionID: "mock-session", isError: false, text: "", structured: Data(text.utf8), cost: 0)
        }
        return ResultInfo(sessionID: "mock-session", isError: false, text: "", structured: data, cost: 0)
    }

    /// Settle every open node in the digest: answer questions and terms, pick the first option of each unpicked set,
    /// accept constraints, set risks aside (the mock links risks to options with excludes).
    static func settle(_ prompt: String) -> [[String: Any]] {
        let rows = prompt.components(separatedBy: "\n").map { $0.components(separatedBy: " | ") }.filter { $0.count >= 5 && $0[0].hasPrefix("t") }
        var picked = Set(rows.filter { $0[2] == "option" && $0[3] == "kept" }.map { $0[1] })
        var out: [[String: Any]] = []
        for r in rows where r[3] == "active" && r.count == 6 {   // id | parent | kind | state | label | title; answered rows are longer
            let (id, parent, kind) = (r[0], r[1], r[2])
            switch kind {
            case "question", "term": out.append(["id": id, "answer": Demo.all.first { $0.title == r[5] }?.choices.first ?? "Yes", "pick": false, "set_aside": false, "reason": "It fits what you already decided."])
            case "option" where !picked.contains(parent):
                picked.insert(parent); out.append(["id": id, "answer": "", "pick": true, "set_aside": false, "reason": "The smallest option that covers the main sender."])
            case "constraint": out.append(["id": id, "answer": "", "pick": true, "set_aside": false, "reason": "Your decisions already respect it."])
            case "risk": out.append(["id": id, "answer": "", "pick": false, "set_aside": true, "reason": "What you picked rules it out."])
            default: break
            }
        }
        return out
    }

    private func firstNode(in prompt: String, letter: String) -> String {
        guard let r = prompt.range(of: "IDEA \(letter):") else { return "t1-n1" }
        let rest = prompt[r.upperBound...]
        guard let line = rest.split(separator: "\n").first(where: { $0.hasPrefix("  t") }) else { return "t1-n1" }
        return String(line.trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? "t1-n1")
    }

    // MARK: Roundtable

    /// The demo's specialists, and what each says on each lap: who it answers (a seat number, -1 the table, -2 you), then
    /// the line. "@0" is the name of the first seat's character.
    static let table = [
        CastRole(role: "Support team lead", brief: "You know which tools agents drop after a week."),
        CastRole(role: "Chat UX designer", brief: "You know how little room a message box has before people stop reading."),
        CastRole(role: "Messaging engineer", brief: "You know what breaks when a draft meets a bad connection."),
        CastRole(role: "Accessibility tester", brief: "You know what a keyboard-only user hits first."),
    ]
    static let opening: [(Int, String)] = [
        (-1, "My agents had a slash palette once. Nobody opened it after week one."),
        (0, "Because it hid, @0. Show the five replies they paste all day, right above the box."),
        (1, "Five fits, @1. They cache offline too, so a reply still sends on train wifi."),
        (2, "Then make each one a single key, @2. Tabbing through five chips is slower than typing."),
    ]
    static let replies: [(Int, String)] = [
        (2, "Offline I'll take, @2. But five becomes fifty by spring. I still say no palette."),
        (0, "So cap it, @0. Five slots, no scroll, no search."),
        (1, "A hard cap makes it an afternoon's work, @1. I'm in."),
        (-2, "What do you type fifty times a day? Put that on key one."),
    ]
    static func line(_ lap: [(Int, String)], _ role: String) -> (to: String, says: String)? {
        guard let i = table.firstIndex(where: { $0.role == role }) else { return nil }
        let cast = Roundtable.personas(table.map(\.role)), names = table.map { cast[$0.role]!.name }
        let says = names.indices.reduce(lap[i].1) { $0.replacingOccurrences(of: "@\($1)", with: names[$1]) }
        return (lap[i].0 == -1 ? "" : lap[i].0 == -2 ? "you" : names[lap[i].0], says)
    }

    static func speaker(_ prompt: String) -> (name: String, role: String)? {
        guard let m = prompt.range(of: #"You are [A-Z][a-z]+, the [^.]+\."#, options: .regularExpression) else { return nil }
        let parts = prompt[m].dropFirst(8).dropLast().components(separatedBy: ", the ")
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    static func json(_ s: String) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: [s]), as: UTF8.self).dropFirst().dropLast().description }

    /// Streams like a provider does, in small pieces, so the table can be watched as it types.
    static func stream(_ text: String, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws {
        onEvent(.blockStart(index: 1, tool: "StructuredOutput"))
        let talkEnds = text.range(of: #""nodes""#)?.lowerBound ?? text.endIndex
        var i = text.startIndex
        while i < text.endIndex {
            let size = i < talkEnds ? 7 : 90
            let j = text.index(i, offsetBy: size, limitedBy: text.endIndex) ?? text.endIndex
            onEvent(.inputDelta(index: 1, json: String(text[i..<j]))); i = j
            try await Task.sleep(nanoseconds: i < talkEnds ? 45_000_000 : 70_000_000)
        }
    }

    static func reply(_ request: ThinkRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo {
        let line = line(replies, speaker(request.prompt)?.role ?? "") ?? ("", "Agreed, mostly.")
        let text = String(decoding: try JSONSerialization.data(withJSONObject: ["replies": [["to": line.to, "says": line.says]]]), as: UTF8.self)
        try await Task.sleep(nanoseconds: 300_000_000)
        try await stream(text, onEvent: onEvent)
        return ResultInfo(sessionID: nil, isError: false, text: "", structured: Data(text.utf8), cost: 0)
    }
}

/// The sample ideas mock mode maps. Also what the project's screenshots and recordings show.
private enum Demo {
    typealias Node = (kind: String, title: String, label: String, detail: String, choices: [String])
    static let composer: [Node] = [
        ("question", "Who sends from it most?", "Main sender", "The heaviest sender decides what sits one tap away.", ["Support agents", "The whole team", "Customers"]),
        ("option", "Slash-command palette", "Slash commands", "Type / to insert a saved reply, a poll or a reminder without leaving the keyboard.", []),
        ("constraint", "Must stay under 60px tall", "Must: under 60px", "It shares a phone screen with the conversation, so two lines is the limit.", []),
        ("risk", "Voice input scope creep", "Voice scope creep", "Dictation sounds small, then needs languages, noise handling and review.", []),
        ("option", "Drag-in attachments", "Attachments", "Drop a file anywhere on the chat and it lands in the message.", []),
        ("term", "Draft", "Draft", "Teams use the word for two different things.", ["Unsent text kept per chat", "A saved message template"]),
    ]
    static let commands: [Node] = [
        ("question", "Who can add a command?", "Command owners", "Open lists fill up; locked lists go stale.", ["Admins only", "Anyone on the team", "Nobody yet"]),
        ("option", "Start with five saved replies", "Saved replies", "Cover the replies agents paste all day before building a full palette.", []),
        ("constraint", "Must work offline", "Must: work offline", "Agents on trains still need their replies.", []),
        ("risk", "Commands nobody finds", "Hidden commands", "Most people never type a slash unless something shows them to.", []),
        ("option", "Fuzzy search by name", "Fuzzy search", "Typing /rf finds Refund, but it needs a list worth searching.", []),
        ("term", "Command", "Command", "Decide whether inserting text counts as one.", ["Anything after a slash", "Only things that act"]),
    ]
    static let updates: [Node] = [
        ("question", "What happens to a failed send?", "Failed sends", "Lost messages are what people remember.", ["Keep it and retry", "Ask the sender"]),
        ("option", "Undo send for ten seconds", "Undo send", "A short hold catches most wrong-chat mistakes.", []),
        ("constraint", "Must keep focus after sending", "Must: keep focus", "Agents send several messages in a row.", []),
        ("option", "Show who is replying", "Reply status", "Stops two agents answering the same person.", []),
    ]
    static let kitchen: [Node] = [
        ("question", "Where does it live?", "Placement", "Counter, wall and phone each hear differently.", ["On the counter", "On your phone", "Built into the hood"]),
        ("option", "Read recipes step by step", "Recipe steps", "It waits for you to say next.", []),
        ("constraint", "Must never record guests", "Must: no recording", "People talk in kitchens.", []),
        ("risk", "Can't hear over the fan", "Fan noise", "The loudest moment is when you need it most.", []),
        ("option", "Several timers by name", "Named timers", "Ask how long the rice has left.", []),
        ("term", "Hands-free", "Hands-free", "Some people mean a foot pedal.", ["Voice only", "No touching a screen"]),
    ]
    static let all = composer + commands + updates + kitchen
    static let render = """
    <body style='margin:0;padding:16px;background:#14161c;color:#eee;font:14px -apple-system'>\
    <div style='background:#20242e;border-radius:14px 14px 14px 4px;padding:9px 12px;width:75%'>Hi, my order arrived broken. Can I get a refund?</div>\
    <div style='margin-top:14px;border:1px solid #3a3f4b;border-radius:12px;background:#1a1d25;padding:6px'>\
    <div style='background:#2c4a8a;border-radius:8px;padding:7px 10px'>/refund <span style='opacity:.65'>Sorry about that, it's on its way</span></div>\
    <div style='padding:7px 10px'>/refer <span style='opacity:.55'>Let me bring in a teammate</span></div></div>\
    <div style='margin-top:8px;border:1px solid #4a7dff;border-radius:14px;padding:11px 12px;display:flex;justify-content:space-between'>\
    <span>/ref<span style='opacity:.4'>und</span></span><span style='background:#4a7dff;border-radius:9px;padding:2px 9px'>&uarr;</span></div>\
    <div style='margin-top:6px;font-size:11px;opacity:.5'>Draft kept in this chat</div></body>
    """
}
