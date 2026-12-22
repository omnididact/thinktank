import Foundation

/// The undiscovered space between ideas. A bridge is a hypothesis, phrased as a question, that names
/// the exact nodes it came from and how it was tested. It never enters an idea's card until the
/// person spins it out and keeps it.
enum BridgeTemplate: String, Codable, CaseIterable {
    case sharedMiddle = "shared_middle"        // A and C both touch B but never each other (Swanson's ABC)
    case transfer = "mechanism_transfer"       // apply one idea's mechanism to another's purpose
    case blend                                 // keep named parts of each, drop the rest
    case free                                  // unstructured (experiment baseline only)

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = BridgeTemplate(rawValue: raw) ?? .free
    }

    var label: String {
        switch self {
        case .sharedMiddle: return "Shared middle"
        case .transfer: return "Mechanism transfer"
        case .blend: return "Blend"
        case .free: return "Free association"
        }
    }
}

enum BridgeStatus: String, Codable {
    case hypothesis
    case priorArt = "has_prior_art"
    case survived = "survived_probe"

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = BridgeStatus(rawValue: raw) ?? .hypothesis
    }

    var label: String {
        switch self {
        case .hypothesis: return "Hypothesis"
        case .priorArt: return "Has prior art"
        case .survived: return "Survived probe"
        }
    }
}

struct PriorArt: Codable, Equatable, Hashable { var title: String; var url: String }

struct BridgeSource: Codable, Equatable, Hashable {
    var idea: UUID
    var node: String
    var title: String
}

struct Bridge: Codable, Equatable, Identifiable {
    var id = UUID()
    var ideas: [UUID]
    var question: String
    var template: BridgeTemplate
    var sources: [BridgeSource]
    var whyItMightWork: String
    var whyItMightBeWrong: String
    var priorArt: [PriorArt]
    var counterexample: String
    var status: BridgeStatus
    var created = Date()
    var dismissed = false
    var spunOut: UUID?
}

struct IdeaProfile: Codable, Equatable {
    var purpose: String
    var mechanisms: [String]
    var offers: [String]
    var needs: [String]
}

struct Territory: Codable, Equatable {
    var bridges: [Bridge] = []
    var profiles: [UUID: IdeaProfile] = [:]
}

// MARK: Model contract

struct BridgeResult: Codable {
    struct Profile: Codable { var idea: String; var purpose: String; var mechanisms: [String]; var offers: [String]; var needs: [String] }
    struct Source: Codable { var idea: String; var node: String }
    struct Item: Codable {
        var question: String
        var template: BridgeTemplate
        var sources: [Source]
        var why_it_might_work: String
        var why_it_might_be_wrong: String
        var prior_art: [PriorArt]
        var counterexample: String
        var status: BridgeStatus
    }
    var profiles: [Profile]
    var bridges: [Item]
}

enum BridgePrompt {
    static let maxPerRun = 3

    static let schema: String = {
        let str: [String: Any] = ["type": "string"]
        func obj(_ p: [String: Any]) -> [String: Any] {
            ["type": "object", "additionalProperties": false, "required": Array(p.keys).sorted(), "properties": p]
        }
        let arr: (Any) -> [String: Any] = { ["type": "array", "items": $0] }
        let profile = obj(["idea": str, "purpose": str, "mechanisms": arr(str), "offers": arr(str), "needs": arr(str)])
        let item = obj([
            "question": str,
            "template": ["type": "string", "enum": BridgeTemplate.allCases.map(\.rawValue)],
            "sources": arr(obj(["idea": str, "node": str])),
            "why_it_might_work": str, "why_it_might_be_wrong": str,
            "prior_art": arr(obj(["title": str, "url": str])),
            "counterexample": str,
            "status": ["type": "string", "enum": ["hypothesis", "has_prior_art", "survived_probe"]],
        ])
        let root = obj(["profiles": arr(profile), "bridges": arr(item)])
        return String(decoding: try! JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]), as: UTF8.self)
    }()

    static let system = """
    You find the undiscovered space between several ideas for Thinktank. Never edit files or run commands. \
    Your final answer is structured JSON only.
    1. profiles: for each idea (by its letter) extract purpose, mechanisms, what it offers and what it needs.
    2. Generate at most \(maxPerRun) bridges using ONLY these templates:
       - shared_middle: two ideas both connect to a third concept but not to each other; the bridge is that unexplored link.
       - mechanism_transfer: apply one idea's mechanism to another idea's purpose or need.
       - blend: combine named elements of each idea and say which elements are dropped.
    3. Every bridge cites its exact source nodes (idea letter + node id) from at least two different ideas. \
    Phrase it as a question ("What if ...?") so the person does the integration.
    4. Test each bridge cheaply: WebSearch for prior art (list real results only, with URLs), and try to name a concrete \
    counterexample where it fails. status: has_prior_art if it already exists, survived_probe if you looked for a \
    counterexample and the best you found does not sink it, otherwise hypothesis. Always fill why_it_might_be_wrong.
    5. Do not rate novelty or praise the bridge. Prefer fewer grounded bridges over more clever ones.
    6. Each why is one sentence, at most 20 words. Voice: \(Prompt.voice)
    """

    static let freeSystem = """
    You suggest connections between several ideas. Your final answer is structured JSON only. Fill profiles briefly. \
    Return at most \(maxPerRun) bridges with template "free"; cite source nodes if you can; prior_art may be empty; status hypothesis.
    """

    static func letters(_ n: Int) -> [String] { (0..<n).map { String(UnicodeScalar(65 + $0)!) } }

    static func user(_ ideas: [Idea]) -> String {
        zip(letters(ideas.count), ideas).map { letter, idea in
            let nodes = idea.visible.map { "  \($0.id) | \($0.kind.rawValue) | \($0.state.rawValue) | \($0.title)\($0.answer.map { " | answer: \($0)" } ?? "")" }
                .joined(separator: "\n")
            return "IDEA \(letter): \(idea.title)\nSummary: \(idea.card?.summary ?? "(none yet)")\nNodes:\n\(nodes.isEmpty ? "  (none)" : nodes)"
        }.joined(separator: "\n\n") + "\n\nFind what lies between these ideas."
    }

    static func ask(_ ideas: [Idea], model: String, effort: String) -> Ask<(bridges: [Bridge], profiles: [UUID: IdeaProfile])> {
        let request = ThinkRequest(purpose: .connections, ideas: ideas, model: model, effort: effort,
                                   prompt: user(ideas), system: system, schema: schema)
        return Ask(request: request) { bridges(from: try StreamParser.decode(BridgeResult.self, $0), ideas: ideas) }
    }

    /// Converts model output to bridges, discarding anything without provenance in two ideas.
    static func bridges(from r: BridgeResult, ideas: [Idea]) -> (bridges: [Bridge], profiles: [UUID: IdeaProfile]) {
        let map = Dictionary(uniqueKeysWithValues: zip(letters(ideas.count), ideas))
        var profiles: [UUID: IdeaProfile] = [:]
        for p in r.profiles {
            if let idea = map[p.idea.trimmingCharacters(in: .whitespaces).uppercased()] {
                profiles[idea.id] = IdeaProfile(purpose: p.purpose, mechanisms: p.mechanisms, offers: p.offers, needs: p.needs)
            }
        }
        let out: [Bridge] = r.bridges.compactMap { b in
            let sources: [BridgeSource] = b.sources.compactMap { s in
                guard let idea = map[s.idea.trimmingCharacters(in: .whitespaces).uppercased()],
                      let node = idea.node(s.node) else { return nil }
                return BridgeSource(idea: idea.id, node: node.id, title: node.title)
            }
            let free = b.template == .free
            guard free || Set(sources.map(\.idea)).count >= 2 else { return nil }
            let art = b.prior_art.filter { $0.url.hasPrefix("http") }
            // A "has prior art" claim with no real link is downgraded: claims need evidence.
            return Bridge(ideas: ideas.map(\.id), question: b.question, template: b.template, sources: sources,
                          whyItMightWork: b.why_it_might_work, whyItMightBeWrong: b.why_it_might_be_wrong,
                          priorArt: art, counterexample: b.counterexample,
                          status: art.isEmpty && b.status == .priorArt ? .hypothesis : b.status)
        }
        return (Array(out.prefix(maxPerRun)), profiles)
    }
}
