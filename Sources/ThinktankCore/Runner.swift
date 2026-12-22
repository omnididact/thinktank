import Foundation

/// What a request is for. Only the app reads it (the mock answers by it); no provider sends it.
enum Purpose: Equatable {
    case turn
    case cast
    case seat(role: String)
    case reply(role: String)
    case chair(solo: Bool)   // solo: one model holds the whole table, then chairs it
    case connections
}

/// One request and how its answer is read, built together so the two can't drift apart.
struct Ask<Answer> {
    var request: ThinkRequest
    let decode: (ResultInfo) throws -> Answer
}

struct ThinkRequest {
    var purpose = Purpose.turn
    var ideas: [Idea] = []    // what it is about, as data: the turn's idea, or the ideas to connect
    var kind: TurnKind?       // the turn's action, also on the seat and chair calls of a meeting
    var lenses: [String] = [] // one per scout when `deep`
    var model: String
    var effort: String
    var prompt: String
    var system: String = Prompt.system
    var schema: String = Prompt.schema
    var resume: String?
    var deep = false
    var dirs: [String] = []   // attached project folders the model may read itself (Claude's Read/Grep/Glob)
}

enum ThinkError: LocalizedError, Equatable {
    case claudeNotFound
    case failed(String)
    case badOutput(String)

    var errorDescription: String? {
        switch self {
        case .claudeNotFound:
            return "Couldn't find the `claude` command. Install Claude Code and sign in, then try again."
        case .failed(let m): return m.isEmpty ? "Claude exited without an answer." : m
        case .badOutput(let m): return "The AI's answer wasn't in the expected shape: \(m)"
        }
    }
}

protocol Thinking {
    /// Streams progress events and returns the final (successful) result; callers decode the structured output.
    func run(_ request: ThinkRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo
}

/// Drives the user's own `claude` CLI, so usage is billed to their Claude subscription, not an API key.
final class ClaudeCLI: Thinking {
    /// Read, Grep and Glob are left out on purpose: Claude Code already allows them inside the attached folders (--add-dir),
    /// and listing them here would let a web page or a shared idea steer the model into reading any file on this Mac.
    static let tools = "WebSearch WebFetch"
    /// Named outright, because the person's own Claude settings may allow them.
    static let denied = "Bash Edit Write NotebookEdit"

    let workDir: URL
    init(workDir: URL = AppPaths.workDir) { self.workDir = workDir }

    static func arguments(for r: ThinkRequest) -> [String] {
        var a = ["-p", "--model", r.model, "--effort", r.effort,
                 "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                 "--json-schema", r.schema,
                 "--append-system-prompt", r.system,
                 "--permission-mode", "dontAsk"]
        if r.deep { a += ["--agents", Prompt.agents(model: r.model)] }
        a += ["--allowedTools", r.deep ? tools + " Agent" : tools, "--disallowedTools", denied]
        // Only what a turn uses. The person's own skills and connected services (mail, calendars…) stay out of it: they
        // made each turn several times larger, and an idea has no business near them.
        a += ["--tools", (tools + (r.deep ? " Agent" : "") + (r.dirs.isEmpty ? "" : " Read Grep Glob")).replacingOccurrences(of: " ", with: ","),
              "--disable-slash-commands", "--strict-mcp-config"]
        for d in r.dirs { a += ["--add-dir", d] }
        if let s = r.resume { a += ["--resume", s] }
        return a
    }

    func run(_ request: ThinkRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo {
        guard let bin = Shell.locate("claude") else { throw ThinkError.claudeNotFound }
        var final: ResultInfo?
        var parser = StreamParser()
        // The prompt goes over stdin so its size and leading characters never matter.
        // The limits bound deep mode: a few scouts, no scouts-of-scouts.
        let r = try await Shell.stream(bin, Self.arguments(for: request), stdin: request.prompt, cwd: workDir,
                                       env: ["CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS": "4", "CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH": "1"]) { line in
            for event in parser.parse(line) {
                if case .result(let r) = event { final = r } else { onEvent(event) }
            }
            return true
        }
        guard let info = final else { throw ThinkError.failed(r.stderr) }
        if info.isError { throw ThinkError.failed(info.text) }
        return info
    }
}

final class LockedBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
    var string: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
}
