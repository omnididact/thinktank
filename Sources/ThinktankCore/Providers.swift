import Foundation

/// Every AI that can power Thinktank. Each turn needs one JSON map back, so a provider is listed only when the app
/// can drive it headlessly. Model ids are "provider:slug"; bare ids (the original Claude ones) mean Claude.
enum Provider: String, CaseIterable, Identifiable, Codable {
    case claude, codex, gemini, opencode, ollama, lmstudio
    var id: String { rawValue }

    var name: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        case .opencode: return "opencode"
        case .ollama: return "Ollama"
        case .lmstudio: return "LM Studio"
        }
    }
    /// Asset-catalog name of the provider's mark (Simple Icons, CC0).
    var logo: String { "logo-\(rawValue)" }
    /// Brand color for the mark once the provider is ready, as hex.
    var tint: String {
        switch self {
        case .claude: return "D97757"
        case .codex: return "E8E8E8"
        case .gemini: return "8E75B2"
        case .opencode: return "E8E8E8"
        case .ollama: return "E8E8E8"
        case .lmstudio: return "E8E8E8"
        }
    }
    var binary: String? {
        switch self {
        case .claude: return "claude"
        case .codex: return "codex"
        case .gemini: return "gemini"
        case .opencode: return "opencode"
        case .ollama, .lmstudio: return nil
        }
    }
    var isLocal: Bool { self == .ollama || self == .lmstudio }
    /// Only Claude Code can run Deep mode's parallel scouts.
    var hasScouts: Bool { self == .claude }
    /// The CLI keeps sessions Thinktank can resume.
    var resumes: Bool { self == .claude }
    /// Can open the attached project files itself, on top of the text it is sent.
    var readsFiles: Bool { self == .claude }
    /// Effort levels to offer before a model's own are known.
    var efforts: [String] { self == .claude ? ["low", "medium", "high", "xhigh", "max"] : [] }
    /// The models known without asking the tool. Gemini's are its CLI's aliases, which follow Google's current models.
    var builtInModels: [ModelOption] {
        let known: [(slug: String, name: String)]
        switch self {
        case .claude: known = [("claude-opus-5-5", "Opus 5.5"), ("claude-fable-5-2", "Fable 5.2"),
                               ("claude-sonnet-5-5", "Sonnet 5.5"), ("claude-haiku-5-5", "Haiku 5.5")]
        case .gemini: known = [("auto", "Auto"), ("pro", "Pro"), ("flash", "Flash"), ("flash-lite", "Flash-Lite")]
        case .codex, .opencode, .ollama, .lmstudio: known = []
        }
        return known.map { ModelOption(provider: self, slug: $0.slug, name: $0.name, efforts: efforts,
                                       defaultEffort: efforts.isEmpty ? nil : "medium") }
    }
    /// What the CLI at `path` offers now. Local models come from `LocalModels.scan`.
    func models(at path: String) async -> [ModelOption] {
        switch self {
        case .claude, .gemini: return builtInModels
        case .codex: return Providers.codexModels(Data(await Shell.run(path, ["debug", "models"], timeout: 15).stdout.utf8))
        case .opencode: return Providers.openCodeModels(await Shell.run(path, ["models"], timeout: 20).stdout)
        case .ollama, .lmstudio: return []
        }
    }
    /// The answer is held to the turn's JSON schema; the others are asked for it in the prompt and parsed leniently.
    var enforcesSchema: Bool { self != .gemini && self != .opencode }

    var blurb: String {
        switch self {
        case .claude: return "Best answers, web research and Deep mode scouts. Uses your Claude plan."
        case .codex: return "OpenAI's models through the Codex CLI. Uses your ChatGPT plan."
        case .gemini: return "Google's models through the Gemini CLI. Uses your Google account."
        case .opencode: return "Any model opencode is set up with, including its free ones."
        case .ollama: return "Free, private and offline. Slower and simpler than the cloud."
        case .lmstudio: return "Free, private and offline, with models you load in LM Studio."
        }
    }
    var installCommand: String? {
        switch self {
        case .claude: return "curl -fsSL https://claude.ai/install.sh | bash"
        case .codex: return "npm install -g @openai/codex"
        case .gemini: return "npm install -g @google/gemini-cli"
        case .opencode: return "curl -fsSL https://opencode.ai/install | bash"
        case .ollama, .lmstudio: return nil
        }
    }
    var signInCommand: String? {
        switch self {
        case .claude: return "claude auth login"
        case .codex: return "codex login"
        case .gemini: return "gemini"
        case .opencode: return "opencode auth login"
        case .ollama, .lmstudio: return nil
        }
    }
    var website: URL {
        URL(string: [.claude: "https://claude.com/claude-code", .codex: "https://developers.openai.com/codex/cli",
                     .gemini: "https://geminicli.com", .opencode: "https://opencode.ai",
                     .ollama: "https://ollama.com/download", .lmstudio: "https://lmstudio.ai"][self]!)!
    }

    /// "codex:gpt-6.3-astra" → (.codex, "gpt-6.3-astra"); "ollama:qwen3.5:4b" → (.ollama, "qwen3.5:4b");
    /// "claude-opus-5-5" → (.claude, "claude-opus-5-5").
    static func parse(_ id: String) -> (provider: Provider, slug: String) {
        if let i = id.firstIndex(of: ":"), let p = Provider(rawValue: String(id[..<i])) { return (p, String(id[id.index(after: i)...])) }
        return (.claude, id)
    }
}

/// One model a provider offers, with the effort levels it accepts (empty: the provider has no effort setting).
struct ModelOption: Identifiable, Equatable, Hashable {
    var provider: Provider
    var slug: String
    var name: String
    var efforts: [String] = []
    var defaultEffort: String? = nil
    var bytes: Int64? = nil     // local models: download size
    var params: String? = nil
    /// Claude keeps its original bare ids so saved settings still work.
    var id: String { provider == .claude ? slug : "\(provider.rawValue):\(slug)" }

    /// Free to call: opencode's own free models and OpenRouter's ":free" ones (reached through opencode). Local models
    /// don't count: they cost nothing per call but are limited by this Mac.
    var isFree: Bool {
        provider == .opencode && (slug.hasSuffix("-free") || slug.hasSuffix(":free") || slug == "opencode/big-pickle"
                                  || slug == "openrouter/openrouter/free")
    }

    /// Free models worth seating, best first: opencode's own (hosted for it) before OpenRouter's, and nothing under 10B
    /// parameters, which can't keep to the map's JSON.
    static func free(_ all: [ModelOption]) -> [ModelOption] {
        func tiny(_ m: ModelOption) -> Bool {
            guard let r = m.slug.range(of: #"[-_/](\d+(\.\d+)?)b(?=$|[-:])"#, options: .regularExpression) else { return false }
            return (Double(m.slug[r].dropFirst().dropLast()) ?? 99) < 10
        }
        let ok = all.filter { $0.isFree && !tiny($0) }
        return ok.filter { $0.slug.hasPrefix("opencode/") } + ok.filter { !$0.slug.hasPrefix("opencode/") }
    }
}

struct ProviderStatus: Identifiable, Equatable {
    enum State: Equatable { case ready, signedOut, notRunning, missing }
    var provider: Provider
    var state: State
    var models: [ModelOption] = []
    var path: String? = nil
    var id: Provider { provider }
}

enum Providers {
    /// Codex also lists "ultra" (hands work to sub-agents) and "persistent" (long-running tasks): wrong for one map turn.
    static let codexEfforts: Set<String> = ["low", "medium", "high", "xhigh", "max"]
    /// Looks for every provider at once. Runs only status and list commands; installs and downloads nothing.
    static func scan() async -> (statuses: [ProviderStatus], local: LocalScan) {
        async let local = LocalModels.scan()
        let cli = await withTaskGroup(of: ProviderStatus.self) { g in
            for p in [Provider.claude, .codex, .gemini, .opencode] { g.addTask { await scanCLI(p) } }
            var out: [ProviderStatus] = []
            for await s in g { out.append(s) }
            return out
        }
        let l = await local
        let ollama = ProviderStatus(provider: .ollama,
                                    state: l.ollamaRunning ? (l.models.contains { $0.provider == .ollama } ? .ready : .notRunning)
                                        : l.ollamaInstalled ? .notRunning : .missing,
                                    models: l.models.filter { $0.provider == .ollama }.map(option))
        let lmsModels = l.models.filter { $0.provider == .lmstudio }.map(option)
        let lms = ProviderStatus(provider: .lmstudio,
                                 state: !lmsModels.isEmpty ? .ready : l.lmStudioRunning || l.lmStudioInstalled ? .notRunning : .missing,
                                 models: lmsModels)
        let all = cli + [ollama, lms]
        return (Provider.allCases.compactMap { p in all.first { $0.provider == p } }, l)
    }

    private static func option(_ m: LocalModel) -> ModelOption {
        ModelOption(provider: m.provider == .ollama ? .ollama : .lmstudio, slug: m.name, name: m.name, bytes: m.bytes, params: m.params)
    }

    static func scanCLI(_ p: Provider) async -> ProviderStatus {
        guard let bin = p.binary, let path = Shell.locate(bin) else { return ProviderStatus(provider: p, state: .missing) }
        var s = ProviderStatus(provider: p, state: .ready, path: path)
        switch p {
        case .claude:
            let out = await Shell.run(path, ["auth", "status"], timeout: 10)
            s.state = (claudeSignedIn(out.stdout) ?? (out.status == 0)) ? .ready : .signedOut
        case .codex:
            let status = await Shell.run(path, ["login", "status"], timeout: 10)
            // `codex login status` prints to stderr.
            s.state = status.status == 0 && (status.stdout + status.stderr).localizedCaseInsensitiveContains("logged in") ? .ready : .signedOut
        case .gemini:
            let home = NSHomeDirectory() + "/.gemini/"
            let env = ProcessInfo.processInfo.environment
            let signedIn = ["oauth_creds.json", "google_accounts.json"].contains { FileManager.default.fileExists(atPath: home + $0) }
                || env["GEMINI_API_KEY"] != nil || env["GOOGLE_API_KEY"] != nil
            s.state = signedIn ? .ready : .signedOut
        case .opencode: break   // signed out when it lists no models
        case .ollama, .lmstudio: break
        }
        s.models = await p.models(at: path)
        if p == .opencode, s.models.isEmpty { s.state = .signedOut }
        return s
    }

    /// `claude auth status` prints JSON with "loggedIn".
    static func claudeSignedIn(_ json: String) -> Bool? {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])?["loggedIn"] as? Bool
    }

    /// `codex debug models`: the catalog the Codex CLI itself offers, in its own order, with each model's efforts.
    static func codexModels(_ data: Data) -> [ModelOption] {
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let models = (obj?["models"] as? [[String: Any]] ?? [])
            .filter { ($0["visibility"] as? String ?? "list") == "list" }
            .sorted { ($0["priority"] as? Int ?? .max) < ($1["priority"] as? Int ?? .max) }
        return models.compactMap { m in
            guard let slug = m["slug"] as? String else { return nil }
            let efforts = (m["supported_reasoning_levels"] as? [[String: Any]] ?? []).compactMap { $0["effort"] as? String }
                .filter { codexEfforts.contains($0) }
            let def = m["default_reasoning_level"] as? String
            return ModelOption(provider: .codex, slug: slug, name: m["display_name"] as? String ?? slug, efforts: efforts,
                               defaultEffort: def.flatMap { efforts.contains($0) ? $0 : nil } ?? efforts.first)
        }
    }

    /// `opencode models`: one "provider/model" per line.
    static func openCodeModels(_ text: String) -> [ModelOption] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.contains("/") && !$0.contains(" ") && !$0.hasPrefix("\u{1B}") }
            .map { ModelOption(provider: .opencode, slug: $0, name: $0) }
    }
}

/// Running the provider CLIs. GUI apps don't inherit the shell's PATH, so commands are found the way a shell would.
enum Shell {
    static var path: String {
        let h = NSHomeDirectory()
        return [h + "/.local/bin", h + "/.opencode/bin", h + "/.npm-global/bin", h + "/.bun/bin", h + "/.volta/bin",
                "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", ProcessInfo.processInfo.environment["PATH"] ?? ""]
            .joined(separator: ":")
    }

    /// The tool's own folder comes first: npm tools installed through nvm need the `node` that sits beside them.
    static func environment(for bin: String, adding extra: [String: String] = [:]) -> [String: String] {
        ProcessInfo.processInfo.environment.merging(extra) { $1 }
            .merging(["PATH": (bin as NSString).deletingLastPathComponent + ":" + path, "NO_COLOR": "1"]) { $1 }
    }

    static func locate(_ name: String) -> String? {
        let fm = FileManager.default
        if let o = ProcessInfo.processInfo.environment["THINKTANK_\(name.uppercased())"], fm.isExecutableFile(atPath: o) { return o }
        if let hit = path.split(separator: ":").map({ "\($0)/\(name)" }).first(where: { fm.isExecutableFile(atPath: $0) }) { return hit }
        // Last resort: a login shell knows about nvm and other version managers.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "command -v \(name)"]
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        p.waitUntilExit()
        return fm.isExecutableFile(atPath: s) ? s : nil
    }

    /// A short command (status, lists). Killed after `timeout` seconds.
    static func run(_ bin: String, _ args: [String], timeout: Double) async -> (status: Int32, stdout: String, stderr: String) {
        await withCheckedContinuation { c in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = args
            p.environment = environment(for: bin)
            p.currentDirectoryURL = AppPaths.workDir
            let out = Pipe(), err = Pipe(); p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
            let buf = LockedBuffer(), errBuf = LockedBuffer()
            out.fileHandleForReading.readabilityHandler = { buf.append($0.availableData) }
            err.fileHandleForReading.readabilityHandler = { errBuf.append($0.availableData) }
            p.terminationHandler = { p in
                out.fileHandleForReading.readabilityHandler = nil; err.fileHandleForReading.readabilityHandler = nil
                buf.append(out.fileHandleForReading.readDataToEndOfFile()); errBuf.append(err.fileHandleForReading.readDataToEndOfFile())
                c.resume(returning: (p.terminationStatus, buf.string, errBuf.string))
            }
            try? FileManager.default.createDirectory(at: AppPaths.workDir, withIntermediateDirectories: true)
            guard (try? p.run()) != nil else { p.terminationHandler = nil; c.resume(returning: (-1, "", "")); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
        }
    }

    /// A long-running turn: stdout lines go to `onLine`; returning false stops the process early.
    static func stream(_ bin: String, _ args: [String], stdin: String?, cwd: URL = AppPaths.workDir, env: [String: String] = [:],
                       onLine: (String) throws -> Bool) async throws -> (status: Int32, stderr: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = args
        p.environment = environment(for: bin, adding: env)
        try FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
        p.currentDirectoryURL = cwd
        let input = Pipe(), out = Pipe(), err = Pipe()
        p.standardInput = stdin == nil ? FileHandle.nullDevice : input; p.standardOutput = out; p.standardError = err
        let errBuf = LockedBuffer()
        err.fileHandleForReading.readabilityHandler = { errBuf.append($0.availableData) }
        return try await withTaskCancellationHandler {
            try p.run()
            if let s = stdin {
                // A CLI that quits before reading must surface as its own error, not kill the app with SIGPIPE.
                _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                try? input.fileHandleForWriting.write(contentsOf: Data(s.utf8))
                try? input.fileHandleForWriting.close()
            }
            for try await line in out.fileHandleForReading.bytes.lines {
                if try !onLine(line) { p.terminate(); break }
            }
            p.waitUntilExit()
            err.fileHandleForReading.readabilityHandler = nil
            try Task.checkCancellation()
            return (p.terminationStatus, errBuf.string.trimmingCharacters(in: .whitespacesAndNewlines))
        } onCancel: {
            if p.isRunning { p.terminate() }
        }
    }
}

/// The JSON object inside a model's text: tolerates code fences and a sentence before or after.
func extractJSON(_ text: String) -> Data? {
    guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b else { return nil }
    let d = Data(text[a...b].utf8)
    return (try? JSONSerialization.jsonObject(with: d)) == nil ? nil : d
}

extension ResultInfo {
    /// A provider's whole answer as a result, for those that hand back plain text. Nil when there is no JSON in it.
    init?(answer: String) {
        guard let d = extractJSON(answer) else { return nil }
        self.init(sessionID: nil, isError: false, text: answer, structured: d, cost: nil)
    }
}

/// System prompt, and the schema when the CLI can't enforce it, folded into one message for CLIs without a system flag.
func combinedPrompt(_ r: ThinkRequest, schemaInPrompt: Bool) -> String {
    var s = r.system + "\n\nYou have no tools for this task: answer from what you know.\n"
    if schemaInPrompt { s += "Reply with ONE JSON object that matches this JSON schema, and nothing else (no prose, no code fences):\n\(r.schema)\n" }
    return s + "\n---\n\n" + r.prompt
}

/// OpenAI's Codex CLI. `--output-schema` holds the final message to the turn's schema; the answer arrives whole.
struct CodexRunner: Thinking {
    /// OpenAI's strict schemas reject numeric bounds; the prompt already says importance is 1–5.
    static func strictSchema(_ schema: String) -> String {
        func clean(_ v: Any) -> Any {
            if var d = v as? [String: Any] {
                d["minimum"] = nil; d["maximum"] = nil
                return d.mapValues(clean)
            }
            if let a = v as? [Any] { return a.map(clean) }
            return v
        }
        guard let o = try? JSONSerialization.jsonObject(with: Data(schema.utf8)),
              let d = try? JSONSerialization.data(withJSONObject: clean(o)) else { return schema }
        return String(decoding: d, as: UTF8.self)
    }

    static func arguments(model: String, effort: String, schemaFile: String) -> [String] {
        var a = ["exec", "--json", "--output-schema", schemaFile, "--skip-git-repo-check", "--ephemeral",
                 "--ignore-user-config", "--sandbox", "read-only", "--color", "never", "-m", model]
        if !effort.isEmpty { a += ["-c", "model_reasoning_effort=\(effort)"] }
        return a + ["-"]
    }

    enum Event: Equatable { case status(String), answer(String), failed(String) }
    static func parse(_ line: String) -> Event? {
        guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let t = o["type"] as? String else { return nil }
        switch t {
        case "error": return (o["message"] as? String).map { .failed($0) }
        case "turn.failed": return .failed(((o["error"] as? [String: Any])?["message"] as? String) ?? "Codex stopped.")
        case "item.started", "item.completed":
            let item = o["item"] as? [String: Any] ?? [:]
            switch item["type"] as? String {
            case "agent_message" where t == "item.completed": return (item["text"] as? String).map { .answer($0) }
            case "reasoning": return .status("Thinking…")
            case "web_search": return .status("Searching the web…")
            default: return nil
            }
        default: return nil
        }
    }

    func run(_ request: ThinkRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo {
        guard let bin = Shell.locate("codex") else { throw ThinkError.failed("Couldn't find the `codex` command. Install the Codex CLI, then try again.") }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("thinktank-schema-\(UUID().uuidString).json")
        try Self.strictSchema(request.schema).write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        onEvent(.status("Asking Codex…"))
        var answer: String?, failure: String?
        let r = try await Shell.stream(bin, Self.arguments(model: Provider.parse(request.model).slug, effort: request.effort, schemaFile: file.path),
                                       stdin: combinedPrompt(request, schemaInPrompt: false)) { line in
            switch Self.parse(line) {
            case .status(let s)?: onEvent(.status(s))
            case .answer(let a)?: answer = a
            case .failed(let m)?: failure = m
            case nil: break
            }
            return true
        }
        if let result = answer.flatMap(ResultInfo.init(answer:)) { return result }
        throw ThinkError.failed(failure ?? (r.stderr.isEmpty ? "Codex exited without an answer." : String(r.stderr.suffix(400))))
    }
}

/// Google's Gemini CLI. Streams the answer, but can't hold it to a schema: the prompt asks for the JSON.
struct GeminiRunner: Thinking {
    static func arguments(model: String, prompt: String) -> [String] {
        ["-m", model, "--output-format", "stream-json", "-p", prompt]
    }

    enum Event: Equatable { case text(String), failed(String), done }
    static func parse(_ line: String) -> Event? {
        guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let t = o["type"] as? String else { return nil }
        switch t {
        case "message" where o["role"] as? String == "assistant": return (o["content"] as? String).map { .text($0) }
        case "error" where o["severity"] as? String != "warning": return .failed(o["message"] as? String ?? "Gemini failed.")
        case "result":
            if o["status"] as? String == "error" { return .failed(((o["error"] as? [String: Any])?["message"] as? String) ?? "Gemini failed.") }
            return .done
        default: return nil
        }
    }

    func run(_ request: ThinkRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo {
        guard let bin = Shell.locate("gemini") else { throw ThinkError.failed("Couldn't find the `gemini` command. Install the Gemini CLI, then try again.") }
        onEvent(.status("Asking Gemini…"))
        onEvent(.answerStarted)
        var text = "", failure: String?
        let r = try await Shell.stream(bin, Self.arguments(model: Provider.parse(request.model).slug,
                                                           prompt: combinedPrompt(request, schemaInPrompt: true)), stdin: nil) { line in
            switch Self.parse(line) {
            case .text(let t)?: text += t; onEvent(.answer(t))
            case .failed(let m)?: failure = m
            case .done?: return false
            case nil: break
            }
            return true
        }
        if let result = ResultInfo(answer: text) { return result }
        throw ThinkError.failed(failure ?? (text.isEmpty ? (r.stderr.isEmpty ? "Gemini exited without an answer." : String(r.stderr.suffix(400)))
                                            : "Gemini's answer wasn't the map's JSON. Try again, or pick another model."))
    }
}

/// opencode, which fronts many model providers. Text arrives in whole parts; the prompt asks for the JSON.
struct OpenCodeRunner: Thinking {
    /// opencode allows shell commands and file edits by default; a turn only needs an answer.
    static let noTools = ["OPENCODE_CONFIG_CONTENT": #"{"permission":{"*":"deny"}}"#]

    static func arguments(model: String, effort: String, prompt: String) -> [String] {
        var a = ["run", "--format", "json", "--pure", "-m", model]
        if !effort.isEmpty { a += ["--variant", effort] }
        return a + [prompt]
    }

    enum Event: Equatable { case text(String), failed(String), done }
    static func parse(_ line: String) -> Event? {
        guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let t = o["type"] as? String else { return nil }
        let part = o["part"] as? [String: Any] ?? [:]
        switch t {
        case "text": return (part["text"] as? String).map { .text($0) }
        case "error":
            let e = o["error"] as? [String: Any]
            return .failed((e?["data"] as? [String: Any])?["message"] as? String ?? e?["message"] as? String ?? "opencode failed.")
        case "step_finish" where part["reason"] as? String == "stop": return .done
        default: return nil
        }
    }

    func run(_ request: ThinkRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo {
        guard let bin = Shell.locate("opencode") else { throw ThinkError.failed("Couldn't find the `opencode` command. Install opencode, then try again.") }
        onEvent(.status("Asking opencode…"))
        onEvent(.answerStarted)
        var text = "", failure: String?
        let r = try await Shell.stream(bin, Self.arguments(model: Provider.parse(request.model).slug, effort: request.effort,
                                                           prompt: combinedPrompt(request, schemaInPrompt: true)), stdin: nil, env: Self.noTools) { line in
            switch Self.parse(line) {
            case .text(let t)?: text += t; onEvent(.answer(t))
            case .failed(let m)?: failure = m
            case .done?: return false   // opencode may linger after the answer; the turn is over
            case nil: break
            }
            return true
        }
        if let result = ResultInfo(answer: text) { return result }
        throw ThinkError.failed(failure ?? (text.isEmpty ? (r.stderr.isEmpty ? "opencode exited without an answer." : String(r.stderr.suffix(400)))
                                            : "The model's answer wasn't the map's JSON. Try again, or pick another model."))
    }
}
