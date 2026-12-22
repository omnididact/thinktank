import Foundation

/// One turn from start to finish: it assembles the request, seats the table, runs it, retries, reports progress and
/// returns exactly one outcome. It changes no idea; the thinker applies what comes back.
@MainActor
struct Turn {
    let idea: Idea   // as it was when the turn was asked for
    let kind: TurnKind
    var deep = false
    var lenses: [String] = []
    var notes: [(question: String, answer: String)] = []
    var model: String
    var effort: String
    var table: Table?

    /// The roundtable's part of a turn; `model` and `effort` above are then the chair's.
    struct Table {
        var seats: [Seat]
        var round: Int
        var crosstalk: Bool
    }

    enum Progress {
        case step(String)
        case event(StreamEvent)
        case cast([Seat])       // specialists were picked for the open seats
        case line(Roundtable.LiveLine)
        case seat(role: String, Roundtable.SeatState)
    }

    enum Outcome {
        case success(TurnResult, session: String?, seats: [Seat])
        case failure(String)
        case cancelled
    }

    /// `scan` finds the providers first, for a turn asked for before they were known, and returns it as it should
    /// now be sent (or throws why nothing may run).
    func run(_ runner: Thinking, scan: (() async throws -> Turn)?, report: @escaping @MainActor (Progress) -> Void) async -> Outcome {
        do {
            var turn = self
            if let scan {
                report(.step("Finding your AIs…"))
                turn = try await scan()
                try Task.checkCancellation()
                report(.step(turn.table != nil ? "The roundtable is meeting…" : "Asking \(Provider.parse(turn.model).provider.name)…"))
            }
            return try await turn.perform(runner, report: report)
        } catch is CancellationError {
            return .cancelled
        } catch {
            return Task.isCancelled ? .cancelled : .failure(error.localizedDescription)
        }
    }

    private func perform(_ runner: Thinking, report: @escaping @MainActor (Progress) -> Void) async throws -> Outcome {
        var seats = table?.seats ?? []
        var ask = request(model, effort: effort)
        let said: String? = { switch kind { case .seed(let t), .steer(let t, _): return t; default: return nil } }()
        let topic = idea.card?.title ?? idea.title
        if table != nil, seats.contains(where: \.isOpen) {
            report(.step("Picking the right people for this…"))
            seats = try await Roundtable.fill(seats, digest: "IDEA: \(said.map { "\(topic)\n\($0)" } ?? topic)\n\n\(idea.digest())",
                                              lenses: idea.lenses, base: ask.request, runner: runner)
            try Task.checkCancellation()
            report(.cast(seats))
            report(.step("The roundtable is meeting…"))
        }
        while true {
            do {
                try Task.checkCancellation()   // replaced before it started: don't launch the CLI at all
                let info = try await call(ask.request, seats: seats, topic: topic, said: said, runner: runner, report: report)
                return .success(try ask.decode(info), session: table == nil ? info.sessionID : nil, seats: seats)
            } catch ThinkError.failed(let m) where ask.request.resume != nil && !m.isEmpty {
                ask.request.resume = nil   // the saved session may be gone; the prompt carries the full map. Once: nothing to resume now.
            }
        }
    }

    private func call(_ req: ThinkRequest, seats: [Seat], topic: String, said: String?, runner: Thinking,
                      report: @escaping @MainActor (Progress) -> Void) async throws -> ResultInfo {
        let onEvent: @Sendable (StreamEvent) -> Void = { e in Task { @MainActor in report(.event(e)) } }
        guard let table else { return try await runner.run(req, onEvent: onEvent) }
        return try await Roundtable.run(req, seats: seats, topic: topic, history: Roundtable.history(idea.table), said: said,
                                        crosstalk: table.crosstalk, runner: runner, onLine: { line in
            Task { @MainActor in report(.line(line)) }
        }, onSeat: { role, state in
            Task { @MainActor in report(.seat(role: role, state)) }
        }, onEvent: onEvent)
    }

    private func request(_ model: String, effort: String) -> Ask<TurnResult> {
        let provider = Provider.parse(model).provider
        let added = notes.map { "- \($0.question) \($0.answer)" }.joined(separator: "\n")
        let request = ThinkRequest(ideas: [idea], kind: kind, lenses: Array((lenses.isEmpty ? Prompt.defaultLenses : lenses).prefix(4)),
                            model: model, effort: effort,
                            prompt: Prompt.user(idea, kind, depth: deep ? .deep : .quick, lenses: lenses)
                                + ProjectContext.section(idea.context, canRead: provider.readsFiles)
                                + (added.isEmpty ? "" : "\n\nWHILE THE LAST TURN RAN, THE PERSON ADDED (their own words about the idea; use them):\n" + added),
                            resume: provider.resumes && table == nil ? idea.sessionID : nil, deep: deep,   // a meeting never resumes, so it isn't retried
                            dirs: idea.context.filter { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: $0, isDirectory: &d) && d.boolValue })
        return Ask(request: request, decode: StreamParser.decodeTurn)   // a meeting's chair is read the same way
    }
}
