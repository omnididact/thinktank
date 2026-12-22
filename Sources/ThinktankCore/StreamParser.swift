import Foundation

struct ResultInfo: Equatable {
    var sessionID: String?
    var isError: Bool
    var text: String
    var structured: Data?
    var cost: Double?
}

enum StreamEvent: Equatable {
    case status(String)
    case scoutStarted(id: String, lens: String)
    case scoutStatus(id: String, status: String)
    case scoutFinished(id: String)
    case result(ResultInfo)
    // Live progress from the main thread.
    case answerStarted                           // the turn's JSON answer begins; anything heard of one before is void
    case answer(String)                          // the next piece of it
    case textDelta(String)                       // the model's own words as it writes them
    case thinkingTokens(Int)                     // thinking is hidden; its size so far isn't
}

/// Parses one line of `claude -p --output-format stream-json --verbose`.
/// Subagent ("scout") traffic carries `parent_tool_use_id` = the Agent tool_use id that launched it.
struct StreamParser {
    /// The content block the answer is being written into: Claude gives it as the StructuredOutput tool's input.
    private var answerBlock: Int?

    mutating func parse(_ line: String) -> [StreamEvent] {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else { return [] }
        let parent = obj["parent_tool_use_id"] as? String

        switch type {
        case "result":
            var structured: Data?
            if let s = obj["structured_output"], !(s is NSNull), JSONSerialization.isValidJSONObject(s) {
                structured = try? JSONSerialization.data(withJSONObject: s)
            }
            return [.result(ResultInfo(
                sessionID: obj["session_id"] as? String,
                isError: (obj["is_error"] as? Bool) ?? ((obj["subtype"] as? String) != "success"),
                text: obj["result"] as? String ?? "",
                structured: structured,
                cost: obj["total_cost_usd"] as? Double))]

        case "stream_event":
            guard parent == nil, let ev = obj["event"] as? [String: Any], let et = ev["type"] as? String,
                  let index = ev["index"] as? Int else { return [] }
            if et == "content_block_start", let block = ev["content_block"] as? [String: Any] {
                let tool = block["type"] as? String == "tool_use" ? block["name"] as? String : nil
                if tool == "StructuredOutput" { answerBlock = index; return [.answerStarted] }
                if index == answerBlock { answerBlock = nil }
                return tool.flatMap { ["WebSearch", "WebFetch"].contains($0) ? [.status(Self.describe(tool: $0, input: [:]))] : nil } ?? []
            }
            if et == "content_block_delta", let d = ev["delta"] as? [String: Any] {
                switch d["type"] as? String {
                case "input_json_delta": return index == answerBlock ? (d["partial_json"] as? String).map { [.answer($0)] } ?? [] : []
                case "text_delta": return (d["text"] as? String).map { [.textDelta($0)] } ?? []
                default: return []
                }
            }
            return []

        case "system":
            if obj["subtype"] as? String == "thinking_tokens", parent == nil, let n = obj["estimated_tokens"] as? Int {
                return [.thinkingTokens(n)]
            }
            if obj["subtype"] as? String == "task_notification", let id = obj["tool_use_id"] as? String,
               let s = obj["status"] as? String, s != "running" {
                return [.scoutFinished(id: id)]
            }
            return []

        case "user":
            // A tool_result in the main thread for an Agent call means that scout is done.
            guard parent == nil, let msg = obj["message"] as? [String: Any],
                  let content = msg["content"] as? [[String: Any]] else { return [] }
            return content.compactMap { c in
                (c["type"] as? String) == "tool_result" ? (c["tool_use_id"] as? String).map { .scoutFinished(id: $0) } : nil
            }

        case "assistant":
            guard let msg = obj["message"] as? [String: Any], let content = msg["content"] as? [[String: Any]] else { return [] }
            var out: [StreamEvent] = []
            for block in content {
                let kind = block["type"] as? String
                if let p = parent {
                    switch kind {
                    case "tool_use":
                        out.append(.scoutStatus(id: p, status: Self.describe(tool: block["name"] as? String ?? "", input: block["input"] as? [String: Any] ?? [:])))
                    case "text": out.append(.scoutStatus(id: p, status: "Reporting back…"))
                    default: break
                    }
                    continue
                }
                switch kind {
                case "tool_use":
                    let name = block["name"] as? String ?? ""
                    let input = block["input"] as? [String: Any] ?? [:]
                    if name == "Agent" || name == "Task", let id = block["id"] as? String {
                        out.append(.scoutStarted(id: id, lens: Self.lens(from: input["description"] as? String ?? "Scout")))
                    } else {
                        out.append(.status(Self.describe(tool: name, input: input)))
                    }
                case "thinking": out.append(.status("Thinking…"))
                default: break
                }
            }
            return out
        default:
            return []
        }
    }

    static func lens(from description: String) -> String {
        let d = description.trimmingCharacters(in: .whitespaces)
        for prefix in ["Lens:", "Scout:"] where d.hasPrefix(prefix) {
            return d.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        }
        return d
    }

    static func describe(tool: String, input: [String: Any]) -> String {
        switch tool {
        case "WebSearch": return "Searching: \(input["query"] as? String ?? "the web")"
        case "WebFetch":
            let host = (input["url"] as? String).flatMap { URL(string: $0)?.host }
            return "Reading \(host ?? "a page")"
        case "StructuredOutput": return "Drawing the map…"
        default: return "Using \(tool)…"
        }
    }

    /// Decodes the structured output, tolerating a model that put the JSON in `result` text.
    static func decode<T: Decodable>(_ type: T.Type, _ info: ResultInfo) throws -> T {
        let dec = JSONDecoder()
        if let d = info.structured, let t = try? dec.decode(T.self, from: d) { return t }
        if let d = info.text.data(using: .utf8), let t = try? dec.decode(T.self, from: d) { return t }
        throw ThinkError.badOutput(String(info.text.prefix(300)))
    }

    static func decodeTurn(_ info: ResultInfo) throws -> TurnResult { try decode(TurnResult.self, info) }
}

/// Reads the turn's JSON while it is still being written, so nodes can appear one by one.
enum DraftParser {
    /// Every node object in the "nodes" array that is already complete.
    static func nodes(in json: String) -> [NewNode] {
        guard let key = json.range(of: #""nodes"\s*:\s*\["#, options: .regularExpression) else { return [] }
        var out: [NewNode] = []
        var depth = 0, inString = false, escaped = false
        var start: String.Index?
        var i = key.upperBound
        while i < json.endIndex {
            let c = json[i]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else if c == "\"" {
                inString = true
            } else if c == "{" {
                if depth == 0 { start = i }
                depth += 1
            } else if c == "}" {
                depth -= 1
                if depth == 0, let s = start,
                   let node = try? JSONDecoder().decode(NewNode.self, from: Data(json[s...i].utf8)) { out.append(node) }
            } else if c == "]" && depth == 0 {
                break
            }
            i = json.index(after: i)
        }
        return out
    }

    /// Whether the model has moved on to writing the card (summary, glossary, render).
    static func writingCard(_ json: String) -> Bool { json.range(of: #""card"\s*:"#, options: .regularExpression) != nil }
}

extension DraftParser {
    /// The JSON written so far, closed off so it parses: an unfinished string value is kept as far as it got, an
    /// unfinished key or number is dropped back to the last complete value. Lets the table's words show as they're typed.
    static func partial(_ json: String) -> [String: Any]? {
        enum Box { case object(expectKey: Bool), array }
        var stack: [Box] = []
        var inString = false, escaped = false, stringIsKey = false
        var safe: (end: String.Index, closers: String)?
        var out = json.startIndex
        func closers() -> String { stack.reversed().map { if case .array = $0 { return "]" } else { return "}" } }.joined() }
        var i = json.startIndex
        while i < json.endIndex {
            let c = json[i]
            let next = json.index(after: i)
            if inString {
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == "\"" {
                    inString = false
                    if stringIsKey { if case .object = stack.last { stack[stack.count - 1] = .object(expectKey: false) } }
                    else { safe = (next, closers()) }
                }
            } else {
                switch c {
                case "\"":
                    inString = true
                    if case .object(let k)? = stack.last { stringIsKey = k } else { stringIsKey = false }
                case "{": stack.append(.object(expectKey: true))
                case "[": stack.append(.array)
                case "}", "]":
                    guard !stack.isEmpty else { return nil }
                    stack.removeLast()
                    safe = (next, closers())
                case ",": if case .object = stack.last { stack[stack.count - 1] = .object(expectKey: true) }
                default: break
                }
                if stack.isEmpty && (c == "}" || c == "]") { out = next; break }
            }
            i = next
        }
        var text: String
        if inString && !stringIsKey {
            var body = Substring(json)
            // A cut escape (a lone backslash or half a \uXXXX) would make the string invalid.
            if escaped { body = body.dropLast() }
            else if let r = body.range(of: #"\\u[0-9a-fA-F]{0,3}$"#, options: .regularExpression) { body = body[..<r.lowerBound] }
            text = String(body) + "\"" + closers()
        } else if let s = safe {
            text = String(json[..<s.end]) + s.closers
        } else { return nil }
        if out > json.startIndex { text = String(json[..<out]) }
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }
}
