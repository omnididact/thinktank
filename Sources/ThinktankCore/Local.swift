import Foundation

/// A model that runs on this Mac, served by Ollama or LM Studio. Its id in the model picker is "provider:name".
struct LocalModel: Identifiable, Equatable, Hashable {
    enum Provider: String { case ollama, lmstudio
        var label: String { self == .ollama ? "Ollama" : "LM Studio" }
        var base: URL { URL(string: self == .ollama ? "http://127.0.0.1:11434" : "http://127.0.0.1:1234")! }
    }
    var provider: Provider
    var name: String
    var bytes: Int64? = nil      // download size; LM Studio's list doesn't say
    var params: String? = nil    // e.g. "4.0B"
    var id: String { "\(provider.rawValue):\(name)" }

    /// "ollama:qwen3.5:4b" → (.ollama, "qwen3.5:4b"); Claude model ids → nil.
    static func parse(_ id: String) -> (Provider, String)? {
        guard let i = id.firstIndex(of: ":"), let p = Provider(rawValue: String(id[..<i])) else { return nil }
        return (p, String(id[id.index(after: i)...]))
    }

    enum Fit: Equatable { case good, tight, tooLarge, unknown }
    /// Weights need to fit with room left for the context, macOS and the app: half of memory is comfortable.
    func fit(memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Fit {
        guard let b = bytes, b > 0 else { return .unknown }
        let share = Double(b) / Double(memory)
        return share <= 0.5 ? .good : share <= 0.7 ? .tight : .tooLarge
    }
}

/// What setup found on this Mac.
struct LocalScan: Equatable {
    var models: [LocalModel] = []
    var ollamaRunning = false
    var ollamaInstalled = false   // the app or CLI is here, running or not
    var lmStudioRunning = false
    var lmStudioInstalled = false
}

enum LocalModels {
    /// Recommended download for an 8 GB Apple silicon Mac: small enough to leave room, good at following a JSON schema.
    static let recommended = (name: "qwen3.5:4b", label: "Qwen 3.5 4B", size: "about 3.4 GB")

    /// Looks for local models first; never downloads or installs anything.
    static func scan(session: URLSession = .shared) async -> LocalScan {
        var s = LocalScan()
        s.ollamaInstalled = ["/Applications/Ollama.app", NSHomeDirectory() + "/Applications/Ollama.app",
                             "/usr/local/bin/ollama", "/opt/homebrew/bin/ollama"].contains { FileManager.default.fileExists(atPath: $0) }
        s.lmStudioInstalled = ["/Applications/LM Studio.app", NSHomeDirectory() + "/.lmstudio/bin/lms"]
            .contains { FileManager.default.fileExists(atPath: $0) }
        async let ollama = get(LocalModel.Provider.ollama.base.appendingPathComponent("api/tags"), session)
        async let lms = get(LocalModel.Provider.lmstudio.base.appendingPathComponent("v1/models"), session)
        if let d = await ollama {
            s.ollamaRunning = true; s.ollamaInstalled = true
            s.models += ollamaModels(d)
        }
        if let d = await lms {
            s.lmStudioRunning = true
            s.models += lmStudioModels(d)
        }
        return s
    }

    static func ollamaModels(_ data: Data) -> [LocalModel] {
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return ((obj?["models"] as? [[String: Any]]) ?? []).compactMap { m in
            guard let name = m["name"] as? String ?? m["model"] as? String, !isEmbedding(name) else { return nil }
            let details = m["details"] as? [String: Any]
            return LocalModel(provider: .ollama, name: name, bytes: (m["size"] as? NSNumber)?.int64Value,
                              params: details?["parameter_size"] as? String)
        }
    }

    static func lmStudioModels(_ data: Data) -> [LocalModel] {
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return ((obj?["data"] as? [[String: Any]]) ?? []).compactMap { m in
            guard let id = m["id"] as? String, !isEmbedding(id) else { return nil }
            return LocalModel(provider: .lmstudio, name: id)
        }
    }

    private static func isEmbedding(_ name: String) -> Bool { name.lowercased().contains("embed") }

    private static func get(_ url: URL, _ session: URLSession) async -> Data? {
        var r = URLRequest(url: url); r.timeoutInterval = 2
        guard let (d, resp) = try? await session.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return d
    }

    /// One line of Ollama's /api/pull stream → (status, fraction done if known).
    static func pullProgress(_ line: String) -> (status: String, fraction: Double?)? {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
        if let e = obj["error"] as? String { return ("error: " + e, nil) }
        let status = obj["status"] as? String ?? ""
        let total = (obj["total"] as? NSNumber)?.doubleValue ?? 0, done = (obj["completed"] as? NSNumber)?.doubleValue ?? 0
        return (status, total > 0 ? done / total : nil)
    }

    /// Ask Ollama (already running) to download a model; reports progress, throws on failure.
    static func pull(_ name: String, progress: @escaping @Sendable (String, Double?) -> Void) async throws {
        var r = URLRequest(url: LocalModel.Provider.ollama.base.appendingPathComponent("api/pull"))
        r.httpMethod = "POST"; r.timeoutInterval = 600
        r.httpBody = try JSONSerialization.data(withJSONObject: ["model": name, "stream": true])
        let (bytes, resp) = try await URLSession.shared.bytes(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw ThinkError.failed("Ollama refused the download.") }
        for try await line in bytes.lines {
            guard let p = pullProgress(line) else { continue }
            if p.status.hasPrefix("error: ") { throw ThinkError.failed(String(p.status.dropFirst(7))) }
            progress(p.status, p.fraction)
            if p.status == "success" { return }
        }
        throw ThinkError.failed("The download stopped before it finished.")
    }
}

/// Runs a turn on a local model. No tools, no scouts: one structured answer, constrained to the turn's JSON schema.
struct LocalRunner: Thinking {
    /// The map's prompt is several thousand tokens; Ollama's default context would cut it off.
    static let contextTokens = 16384

    static func request(_ r: ThinkRequest, provider: LocalModel.Provider, model: String) throws -> URLRequest {
        // The schema goes in verbatim: constrained decoding writes fields in schema order, and "nodes" first is
        // what lets the map fill in while the answer is still being written. A parsed dictionary would reorder it.
        guard (try? JSONSerialization.jsonObject(with: Data(r.schema.utf8))) != nil else { throw ThinkError.failed("Invalid schema.") }
        let schema = "__SCHEMA__"
        let system = r.system + "\n\nYou have no tools: answer from what you know, and say so when something needs checking. "
            + "Reply with one JSON object that matches this schema, nothing else:\n" + r.schema
        let messages = [["role": "system", "content": system], ["role": "user", "content": r.prompt]]
        var body: [String: Any] = ["model": model, "messages": messages, "stream": true]
        let path: String
        switch provider {
        case .ollama:
            path = "api/chat"
            body["format"] = schema
            body["think"] = false   // the schema applies to the answer; hidden thinking only costs time on a small machine
            body["options"] = ["num_ctx": contextTokens, "temperature": 0.6]
            body["keep_alive"] = "10m"
        case .lmstudio:
            path = "v1/chat/completions"
            body["response_format"] = ["type": "json_schema", "json_schema": ["name": "turn", "schema": schema]]
            body["temperature"] = 0.6
        }
        var u = URLRequest(url: provider.base.appendingPathComponent(path))
        u.httpMethod = "POST"
        u.setValue("application/json", forHTTPHeaderField: "Content-Type")
        u.timeoutInterval = 600   // loading the model and reading a long prompt can take a while on 8 GB
        let json = String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
            .replacingOccurrences(of: "\"__SCHEMA__\"", with: r.schema)
        u.httpBody = Data(json.utf8)
        return u
    }

    /// One streamed line → the next piece of the answer, an error, or nothing.
    static func chunk(_ line: String, provider: LocalModel.Provider) -> Result<String, ThinkError>? {
        var s = Substring(line)
        if provider == .lmstudio {
            guard s.hasPrefix("data:") else { return nil }
            s = s.dropFirst(5).drop { $0 == " " }
            if s == "[DONE]" { return nil }
        }
        guard let obj = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { return nil }
        if let e = error(obj) { return .failure(.failed(e)) }
        let text = provider == .ollama
            ? (obj["message"] as? [String: Any])?["content"] as? String
            : ((obj["choices"] as? [[String: Any]])?.first?["delta"] as? [String: Any])?["content"] as? String
        return text.map { .success($0) }
    }

    /// Ollama sends {"error": "…"}; OpenAI-style servers send {"error": {"message": "…"}}.
    static func error(_ obj: [String: Any]) -> String? {
        obj["error"] as? String ?? (obj["error"] as? [String: Any])?["message"] as? String
    }

    func run(_ request: ThinkRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo {
        guard let (provider, model) = LocalModel.parse(request.model) else { throw ThinkError.failed("Not a local model: \(request.model)") }
        onEvent(.status("Loading \(model) on this Mac…"))
        let (bytes, resp) = try await URLSession.shared.bytes(for: Self.request(request, provider: provider, model: model))
        guard let http = resp as? HTTPURLResponse else { throw ThinkError.failed("\(provider.label) didn't answer.") }
        guard http.statusCode == 200 else {
            var body = ""
            for try await l in bytes.lines { body += l; if body.count > 2000 { break } }
            let obj = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
            throw ThinkError.failed("\(provider.label): " + (obj.flatMap(Self.error) ?? "HTTP \(http.statusCode)"))
        }
        onEvent(.answerStarted)
        var text = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            switch Self.chunk(line, provider: provider) {
            case .success(let piece)?: text += piece; onEvent(.answer(piece))
            case .failure(let e)?: throw e
            case nil: break
            }
        }
        guard let result = Self.result(text) else {
            throw ThinkError.badOutput("the local model's reply wasn't complete JSON. A larger model, or a shorter idea, may help.")
        }
        return result
    }

    /// Strict, unlike the CLIs' plain text: the server held the whole reply to the schema, so anything around the JSON is a failure.
    static func result(_ text: String) -> ResultInfo? {
        let data = Data(text.utf8)
        guard (try? JSONSerialization.jsonObject(with: data)) != nil else { return nil }
        return ResultInfo(sessionID: nil, isError: false, text: text, structured: data, cost: nil)
    }
}

/// Sends each turn to the provider its model id names.
struct RoutingRunner: Thinking {
    var claude: Thinking = ClaudeCLI()
    var codex: Thinking = CodexRunner()
    var gemini: Thinking = GeminiRunner()
    var opencode: Thinking = OpenCodeRunner()
    var local: Thinking = LocalRunner()
    func run(_ request: ThinkRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo {
        let runner: Thinking
        switch Provider.parse(request.model).provider {
        case .claude: runner = claude
        case .codex: runner = codex
        case .gemini: runner = gemini
        case .opencode: runner = opencode
        case .ollama, .lmstudio: runner = local
        }
        return try await runner.run(request, onEvent: onEvent)
    }
}
