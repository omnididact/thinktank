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
        case reseated([Seat])   // the providers were found late, and the table changed with them
        case cast([Seat])       // specialists were picked for the open seats
        case line(Roundtable.LiveLine, [Seat])
        case seat(role: String, status: String, done: Bool, proposed: TurnResult?, [Seat])
    }

    enum Outcome {
        case success(TurnResult, session: String?, seats: [Seat])
        case failure(String)
        case cancelled
    }

    /// `scan` finds the providers first, for a meeting asked for before they were known.
    func run(_ runner: Thinking, scan: (() async -> (seats: [Seat], model: String, effort: String)?)?,
             report: @escaping @MainActor (Progress) -> Void) async -> Outcome {
        var seats = table?.seats ?? []
        var req = request(model, effort: effort)
        let said: String? = { switch kind { case .seed(let t), .steer(let t, _): return t; default: return nil } }()
        let topic = idea.card?.title ?? idea.title
        do {
            if table != nil, let scan {   // sent in the first moment after launch, a mixed table isn't seated as a solo
                report(.step("Finding your AIs…"))
                let found = await scan()
                try Task.checkCancellation()
                if let found {
                    seats = found.seats; report(.reseated(seats))
                    if found.model != req.model { req = request(found.model, effort: found.effort) }
                }
                report(.step("The roundtable is meeting…"))
            }
            if table != nil, seats.contains(where: \.isOpen) {
                report(.step("Picking the right people for this…"))
                seats = try await Roundtable.fill(seats, digest: "IDEA: \(said.map { "\(topic)\n\($0)" } ?? topic)\n\n\(idea.digest())",
                                                  lenses: idea.lenses, base: req, runner: runner)
                try Task.checkCancellation()
                report(.cast(seats))
                report(.step("The roundtable is meeting…"))
            }
            while true {
                do {
                    try Task.checkCancellation()   // replaced before it started: don't launch the CLI at all
                    let info = try await call(req, seats: seats, topic: topic, said: said, runner: runner, report: report)
                    return .success(try StreamParser.decodeTurn(info), session: table == nil ? info.sessionID : nil, seats: seats)
                } catch ThinkError.failed(let m) where req.resume != nil && !m.isEmpty {
                    req.resume = nil   // the saved session may be gone; the prompt carries the full map. Once: nothing to resume now.
                }
            }
        } catch is CancellationError {
            return .cancelled
        } catch {
            return Task.isCancelled ? .cancelled : .failure(error.localizedDescription)
        }
    }

    private func call(_ req: ThinkRequest, seats: [Seat], topic: String, said: String?, runner: Thinking,
                      report: @escaping @MainActor (Progress) -> Void) async throws -> ResultInfo {
        let onEvent: @Sendable (StreamEvent) -> Void = { e in Task { @MainActor in report(.event(e)) } }
        guard let table else { return try await runner.run(req, onEvent: onEvent) }
        return try await Roundtable.run(req, seats: seats, topic: topic, history: Roundtable.history(idea.table), said: said,
                                        crosstalk: table.crosstalk, runner: runner, onLine: { line in
            Task { @MainActor in report(.line(line, seats)) }
        }, onSeat: { role, status, done, proposed in
            Task { @MainActor in report(.seat(role: role, status: status, done: done, proposed: proposed, seats)) }
        }, onEvent: onEvent)
    }

    private func request(_ model: String, effort: String) -> ThinkRequest {
        let provider = Provider.parse(model).provider
        let added = notes.map { "- \($0.question) \($0.answer)" }.joined(separator: "\n")
        return ThinkRequest(model: model, effort: effort,
                            prompt: Prompt.user(idea, kind, depth: deep ? .deep : .quick, lenses: lenses)
                                + ProjectContext.section(idea.context, canRead: provider == .claude)
                                + (added.isEmpty ? "" : "\n\nWHILE THE LAST TURN RAN, THE PERSON ADDED (their own words about the idea; use them):\n" + added),
                            resume: provider.resumes && table == nil ? idea.sessionID : nil, deep: deep,   // a meeting never resumes, so it isn't retried
                            dirs: idea.context.filter { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: $0, isDirectory: &d) && d.boolValue })
    }
}
