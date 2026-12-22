import Combine
import CoreGraphics
import Foundation

struct Scout: Identifiable, Equatable {
    var id: String
    var lens: String
    var status: String
    var done = false
    var model: String? = nil   // a roundtable seat: who plays it, for its avatar
}

enum CanvasMode: Equatable { case idea, territory }

/// Something the person takes away (a handoff, a page, a file), shown being packed and delivered.
struct Delivery: Identifiable, Equatable {
    enum Kind: Equatable { case handoff, page, brief, copy, ideaFile, share }
    let id = UUID()
    var kind: Kind
    var title: String
    var files: [String]
    var location: URL?
    var chips: [String]   // what goes into the box: the idea's decisions by name
}

/// Camera moves asked for from the menu bar; the map applies one and clears it.
enum CameraCommand: Equatable { case zoomIn, zoomOut, fit }

@MainActor
final class Thinker: ObservableObject {
    nonisolated static let models: [(name: String, id: String)] = [
        ("Opus 5.5", "claude-opus-5-5"), ("Fable 5.2", "claude-fable-5-2"),
        ("Sonnet 5.5", "claude-sonnet-5-5"), ("Haiku 5.5", "claude-haiku-5-5"),
    ]
    static let efforts = ["low", "medium", "high", "xhigh", "max"]

    @Published private(set) var idea: Idea?
    @Published private(set) var ideas: [Idea] = []
    @Published private(set) var territory = Territory()
    @Published private(set) var status: String?
    @Published private(set) var scouts: [Scout] = []
    @Published private(set) var layout = TreeLayout.Result()
    @Published private(set) var isThinking = false
    @Published private(set) var isBackground = false
    // Live progress, so a turn is never just "Thinking…".
    @Published private(set) var activity: [String] = []   // recent steps, newest last
    @Published private(set) var narration = ""             // tail of the model's own words as it writes
    @Published private(set) var startedAt: Date?
    @Published private(set) var lastEventAt: Date?
    @Published private(set) var preview: Idea?             // the idea plus nodes still being written
    @Published private(set) var draftIDs: Set<String> = []   // an automatic update after decisions; any explicit action replaces it
    @Published var error: String?
    @Published var notice: String?
    @Published var mode: CanvasMode = .idea
    @Published var selected: String? { didSet { if oldValue != selected { relayout() } } }
    @Published var expanded: [String: Bool] = [:] { didSet { relayout() } }   // branch open/closed, overriding the automatic rule
    @Published var model: String { didSet { defaults.set(model, forKey: "model"); fitEffort() } }
    @Published var effort: String { didSet { defaults.set(effort, forKey: "effort") } }
    /// Quick or Deep for the next message. It snaps back to Quick after sending unless the person locks it.
    @Published var depth: Depth { didSet { if depthLocked { defaults.set(depth.rawValue, forKey: "depth") } } }
    @Published var depthLocked: Bool {
        didSet { defaults.set(depthLocked, forKey: "depthLocked"); if depthLocked { defaults.set(depth.rawValue, forKey: "depth") } }
    }
    @Published private(set) var skipped: Set<String> = []   // follow-up questions put off for now
    @Published var lenses: [String] = Prompt.defaultLenses
    /// Who sits at the roundtable. Filled from the ready providers once they're scanned; the person can recast any seat.
    @Published var seats: [Seat] = []
    private var tableRound = 0
    private var seatsCast = false   // the person gave a seat another model: scans leave the models alone
    @Published var autoThink: Bool { didSet { defaults.set(autoThink, forKey: "autoThink") } }
    /// Answer-order test: show choices in a fixed random order and note where each pick sat.
    @Published var shuffleChoices: Bool { didSet { defaults.set(shuffleChoices, forKey: "shuffleChoices") } }
    var answerOrder: AnswerOrderTally { AnswerOrderTally(ideas.filter { $0.id != idea?.id } + [idea].compactMap { $0 }) }
    // Find and ⌘K share one spot over the map: opening one closes the other.
    @Published var searching = false { didSet { if searching { commanding = false } } }
    @Published private(set) var local = LocalScan()   // local models found on this Mac
    @Published private(set) var providers: [ProviderStatus] = []   // every provider, found or not
    @Published var scanned = false
    @Published var commanding = false { didSet { if commanding { searching = false } } }   // the ⌘K command bar is open
    /// The thank-you page; `afterVersion` when it's the one-time moment after the first finished version.
    @Published var support: (shown: Bool, afterVersion: Bool) = (false, false)
    // Worked out once per change, not on every redraw: the views read these.
    @Published private(set) var issues: [Issue] = []
    @Published private(set) var next: (node: String, reason: String)?
    @Published private(set) var combos: (remaining: Int, total: Int)?
    @Published private(set) var questionCount = 0
    /// The follow-up on screen. It stays until answered or skipped, even if a more important question arrives.
    @Published private(set) var followUpID: String?
    var followUp: ThoughtNode? { followUpID.flatMap { idea?.node($0) } }
    @Published var showHelp = false
    @Published var showSettings = false
    /// Short answers the person gave while a turn ran; they go into the next one.
    @Published private(set) var waitNotes: [(question: String, answer: String)] = []
    /// Warm-up questions already asked this session, so the wait doesn't repeat itself.
    @Published private(set) var askedWhileWaiting: Set<String> = []
    private var timingKey: String?
    /// Something has started streaming in (nodes or table lines), so the wait is already showing progress.
    var drafting: Bool { !draftNodes.isEmpty || !liveTable.isEmpty }
    @Published var camera: CameraCommand?
    /// The window's undo manager (set by the view), so ⌘Z walks back map changes alongside text edits.
    weak var undoManager: UndoManager?

    private let runner: Thinking
    private let store: IdeaStore
    private let defaults: UserDefaults
    private var task: Task<Void, Never>?
    private var runID = 0
    private var pendingDecisions: [String] = []
    private var draftNodes: [NewNode] = []
    private var draftIndex: Int?
    private var draftJSON = ""
    private var writingCard = false
    private var derivedFor: Idea?
    private var narrationBuffer = ""
    private var narrationShownAt = Date.distantPast

    /// Who runs the next turn, and what the picked model accepts.
    var provider: Provider { Provider.parse(model).provider }
    var isLocal: Bool { provider.isLocal }
    var modelOption: ModelOption? { providers.first { $0.provider == provider }?.models.first { $0.id == model } }
    var modelName: String { modelOption?.name ?? Self.models.first { $0.id == model }?.name ?? Provider.parse(model).slug }
    var efforts: [String] { modelOption?.efforts ?? (provider == .claude ? Providers.claudeEfforts : []) }
    /// Providers that can run a turn right now.
    var readyProviders: [ProviderStatus] { providers.filter { $0.state == .ready && !$0.models.isEmpty } }

    /// Effort only means something where the model offers it; keep it to a level the model accepts.
    private func fitEffort() {
        let e = efforts
        guard !e.isEmpty, !e.contains(effort) else { return }
        effort = modelOption?.defaultEffort ?? (e.contains("medium") ? "medium" : e[0])
    }

    /// Looks for every provider: CLIs, sign-in, their models, and local servers. Never installs or downloads anything.
    func scanProviders() async {
        let r = await Providers.scan()
        providers = r.statuses; local = r.local; scanned = true
        useFreeModel()   // a model that stopped being free
        fitEffort()
        refreshSeats()
    }

    /// Models follow the ready providers until the person picks one. Specialists stay the ones picked for this idea; seats
    /// nobody was picked for yet are open until the table meets.
    func refreshSeats() {
        guard !freeOnly || isLocal || !freeModels.isEmpty else { seats = []; return }   // nobody free to seat
        let cast = idea?.cast ?? []
        let who = cast.count == seatCount ? cast : seats.count == seatCount ? seats.map { CastRole(role: $0.role, brief: $0.brief) }
            : (0..<seatCount).map { CastRole(role: Seat.open($0)) }
        var fresh = Roundtable.defaultSeats(current: model, ready: freeOnly ? [] : readyProviders, roles: who.map(\.role), free: freeOnly ? freeModels : [])
        for i in fresh.indices {
            fresh[i].brief = who[i].brief
            if seatsCast, seats.count == fresh.count { fresh[i].model = seats[i].model; fresh[i].effort = seats[i].effort }
        }
        seats = fresh
    }

    /// A fresh table: default models, and new specialists picked next time it meets.
    func resetSeats() { seatsCast = false; idea?.cast = []; seats = []; refreshSeats() }

    /// Another idea is on screen: its own specialists sit, on the models the person chose.
    private func reseat() {
        for i in seats.indices { seats[i].role = Seat.open(i); seats[i].brief = "" }
        refreshSeats()
    }

    private func keepCast() { idea?.cast = seats.contains(where: \.isOpen) ? [] : seats.map { CastRole(role: $0.role, brief: $0.brief) } }

    // MARK: Waiting

    /// How long a turn with this model usually takes, learned from past turns (nil until there's one).
    var typicalWait: TimeInterval? { timingKey.flatMap { (defaults.dictionary(forKey: "timings") as? [String: Double])?[$0] } }

    private func learnTiming(_ key: String, _ seconds: TimeInterval) {
        var t = defaults.dictionary(forKey: "timings") as? [String: Double] ?? [:]
        t[key] = t[key].map { $0 * 0.6 + seconds * 0.4 } ?? seconds   // recent turns count most
        defaults.set(t, forKey: "timings")
    }

    /// An answer given while the AI works: it joins the next turn as the person's own words.
    func noteWhileWaiting(_ question: String, _ answer: String) {
        askedWhileWaiting.insert(question)
        let a = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !a.isEmpty { waitNotes.append((question, a)) }
    }

    // MARK: Settings

    /// A second lap: seats answer again once everyone has spoken. Off: one call per seat.
    @Published var crosstalk: Bool = true { didSet { defaults.set(crosstalk, forKey: "crosstalk") } }
    /// How many sit at the table, the Skeptic included.
    @Published var seatCount: Int = 4 { didSet { defaults.set(seatCount, forKey: "seatCount"); resetSeats() } }
    /// Rounds the table may take on its own before it must hand back.
    @Published var tableRounds: Int = Roundtable.maxRounds { didSet { defaults.set(tableRounds, forKey: "tableRounds") } }
    /// Spend nothing: every call, seats and chair included, goes to a free model.
    @Published var freeOnly: Bool = false {
        didSet {
            defaults.set(freeOnly, forKey: "freeOnly")
            useFreeModel()
            if !freeOnly, let before = defaults.string(forKey: "modelBeforeFree") {
                defaults.removeObject(forKey: "modelBeforeFree"); model = before
            }
            seatsCast = false; refreshSeats()
        }
    }
    /// With free models only on, moves off a model that isn't free, remembering a paid one for when it's turned off.
    private func useFreeModel() {
        guard freeOnly, !(modelOption?.isFree ?? false), let f = freeModels.first else { return }
        if !isFreeID { defaults.set(model, forKey: "modelBeforeFree") }
        model = f.id
    }
    /// The picked model is a free one by name, whether or not it's available now.
    private var isFreeID: Bool { let (p, slug) = Provider.parse(model); return ModelOption(provider: p, slug: slug, name: "").isFree }
    /// The saved model may be paid and the free ones aren't known yet: look for them before calling anything.
    private var mustFindFree: Bool { freeOnly && !scanned && !isLocal && !isFreeID }
    /// Why nothing may run: only free models are allowed and there is none. Local models cost nothing, so they still run.
    private var noFreeModel: String? {
        freeOnly && scanned && !isLocal && freeModels.isEmpty
            ? "Nothing ran: “Free models only” is on and no free model is available. Install opencode for free models, or turn the setting off." : nil
    }
    /// The free models available now, best first.
    var freeModels: [ModelOption] { ModelOption.free(readyProviders.flatMap(\.models)) }
    /// What the model pickers offer: everything ready, or only the free models.
    var pickableProviders: [ProviderStatus] {
        guard freeOnly else { return readyProviders }
        return readyProviders.compactMap { p in
            let free = ModelOption.free(p.models)
            return free.isEmpty ? nil : ProviderStatus(provider: p.provider, state: p.state, models: free, path: p.path)
        }
    }

    /// Who chairs this table: a solo table is one call on its seats' model; a mixed one is chaired by the picked model.
    func chairModel(_ seats: [Seat]) -> String { Roundtable.isSolo(seats) ? seats.first?.model ?? model : model }
    /// The picked effort belongs to the picked model; a recast solo table brings its own.
    private func chairEffort(_ seats: [Seat]) -> String {
        if let s = seats.first, chairModel(seats) != model { return s.effort }
        return efforts.contains(effort) ? effort : ""
    }

    /// Give a seat a different specialty (it keeps its model).
    func rename(_ role: String, to new: String) {
        let t = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let i = seats.firstIndex(where: { $0.role == role }), !seats.contains(where: { $0.role == t }) else { return }
        seats[i].role = t; seats[i].brief = ""
        keepCast(); persist()
    }

    /// The package being delivered right now, if any.
    @Published var delivery: Delivery?
    /// The share sheet (choose what goes out) is open.
    @Published var sharing = false

    func deliver(_ kind: Delivery.Kind, files: [String], at location: URL? = nil) {
        guard let i = idea else { return }
        let decided = i.visible.filter { $0.clarity == .decided }
        let chips = (decided.isEmpty ? i.visible : decided).prefix(8).map(\.name)
        delivery = Delivery(kind: kind, title: i.card?.title.isEmpty == false ? i.card!.title : i.title,
                            files: files, location: location, chips: Array(chips))
    }

    /// The table is meeting right now (its transcript is live).
    @Published private(set) var tableLive = false
    /// This round's lines while they're being typed; they join the idea's table when the round ends.
    @Published private(set) var liveTable: [TableMessage] = []
    /// Lines in `liveTable` still being typed.
    @Published private(set) var liveTyping: Set<UUID> = []
    private var liveKeys: [String: UUID] = [:]
    private var livePending: [Roundtable.LiveLine] = []
    private var liveFlushing = false

    // MARK: Project context

    /// Point the idea at existing work: folders or files the AI reads (as text) every turn.
    func attach(_ paths: [String]) {
        let new = paths.filter { !(idea?.context.contains($0) ?? true) }
        guard !new.isEmpty else { return }
        mutate("Attach Project") { $0.context += new }
        notice = "Attached \(new.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")). It's sent to your AI each turn."
    }
    func detach(_ path: String) { mutate("Detach Project") { $0.context.removeAll { $0 == path } } }

    /// Recast one seat with another model.
    func cast(_ role: String, as m: ModelOption) {
        guard let i = seats.firstIndex(where: { $0.role == role }) else { return }
        seats[i].model = m.id; seats[i].effort = Roundtable.effort(for: m); seatsCast = true
    }

    /// Branch actions are available unless a turn the person asked for is running.
    var canAct: Bool { !isThinking || isBackground }

    init(runner: Thinking, store: IdeaStore = IdeaStore(), defaults: UserDefaults = .standard) {
        self.runner = runner; self.store = store; self.defaults = defaults
        model = defaults.string(forKey: "model") ?? Self.models[0].id
        effort = defaults.string(forKey: "effort") ?? "medium"
        let locked = defaults.bool(forKey: "depthLocked")
        depthLocked = locked
        depth = locked ? Depth(rawValue: defaults.string(forKey: "depth") ?? "") ?? .quick : .quick
        autoThink = defaults.object(forKey: "autoThink") as? Bool ?? true
        shuffleChoices = defaults.bool(forKey: "shuffleChoices")
        crosstalk = defaults.object(forKey: "crosstalk") as? Bool ?? true
        seatCount = min(6, max(1, defaults.object(forKey: "seatCount") as? Int ?? 4))
        tableRounds = min(3, max(1, defaults.object(forKey: "tableRounds") as? Int ?? Roundtable.maxRounds))
        freeOnly = defaults.bool(forKey: "freeOnly")
        ideas = store.list()
        territory = store.loadTerritory()
    }

    // MARK: Turns

    /// What the one text box does with what you type: answer a question, talk about a node, or steer the idea.
    enum Target: Equatable { case idea, answer(String), about(String) }

    /// Selected node first (unanswered questions and terms take an answer), then the waiting follow-up question.
    /// `dismissed` is the node whose chip the person removed: that context falls back to steering the idea.
    nonisolated static func target(selected: ThoughtNode?, followUp: ThoughtNode?, dismissed: String?) -> Target {
        if let n = selected {
            if n.id == dismissed { return .idea }
            return [.question, .term].contains(n.kind) && n.answer == nil ? .answer(n.id) : .about(n.id)
        }
        if let q = followUp, q.id != dismissed { return .answer(q.id) }
        return .idea
    }

    func send(_ text: String, to target: Target) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        switch target {
        case .idea: submit(t)
        case .answer(let id): choose(id, t)
        case .about(let id): submit(t, at: id)
        }
    }

    func submit(_ text: String, at node: String? = nil) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, canAct else { return }
        if idea == nil {
            idea = Idea(title: String(text.prefix(80)))
            run(.seed(text))
        } else {
            run(.steer(text, at: node))
        }
    }

    func expand(_ id: String) { run(.expand(id)) }
    func act(_ id: String, _ verb: Verb) { run(.act(id, verb)) }
    func premortem() { run(.premortem) }

    // MARK: Finishing (no unfinished work)

    /// Claude settles everything open in a branch (nil = the whole idea) and adds nothing; its choices wait for review.
    func finishWithAI(_ branch: String? = nil) { run(.finish(branch.map { idea?.top(of: $0) ?? $0 })) }

    /// Instant: open questions take their first suggested answer, marked as Claude's for review.
    func fillSuggested(_ branch: String? = nil) {
        guard let i = idea else { return }
        var copy = i
        let n = copy.fillSuggested(in: branch)
        guard n > 0 else { notice = "No open question has a suggested answer."; return }
        mutate("Accept Suggested Answers") { $0.fillSuggested(in: branch) }
        notice = "Filled \(n) answer\(n == 1 ? "" : "s"). Review them, then accept."
    }

    func acceptAI(_ branch: String? = nil) { mutate("Accept the AI’s Choices") { $0.acceptAI(in: branch) } }

    func reopen(_ id: String) { mutate("Reopen Branch") { $0.reopen(id) } }

    /// Undo one of Claude's choices: the question opens again, the pick or acceptance is withdrawn.
    func rejectAI(_ id: String) {
        guard let n = idea?.node(id), n.byAI else { return }
        mutate("Undo the AI’s Choice") { i in
            if [.question, .term].contains(n.kind) { i.setAnswer(id, nil); return }
            if n.state == .kept { i.toggleKeep(id) }
        }
    }

    /// The whole idea is complete: freeze it as the next version and start the next round from it.
    func makeVersion() {
        guard let i = idea, i.isComplete, canAct else { return }
        stop()
        mutate("Make Version") { $0.commitVersion() }
        selected = nil; expanded = [:]; skipped = []
        notice = "Saved as version \(idea?.versions.count ?? 0). Starting the next round."
        if !defaults.bool(forKey: "supportOffered") { defaults.set(true, forKey: "supportOffered"); support = (true, true) }
        run(.nextVersion)
    }
    func explainBack() { run(.explainBack) }

    /// Fade everything not kept/answered (or leading there), then let the model sharpen what remains.
    func narrow() {
        guard var i = idea, canAct, i.kept.count > 0 else { return }
        record(i, "Narrow to Kept")
        let n = i.narrow()
        idea = i; persist(); relayout()
        notice = n > 0 ? "Set aside \(n) node\(n == 1 ? "" : "s")." : nil
        run(.refine)
    }

    /// Cancels the running turn and forgets it, so a late reply can't land in another idea.
    func stop() {
        task?.cancel(); task = nil; runID += 1; pendingDecisions = []
        isThinking = false; isBackground = false; scouts = []; tableLive = false
        livePending = []; liveTable = []; liveTyping = []; liveKeys = [:]
        if startedAt != nil { resetProgress(); startedAt = nil; relayout() }
    }

    private func run(_ kind: TurnKind, background: Bool = false, continuing: Bool = false) {
        guard let current = idea else { return }
        if isThinking {
            guard isBackground, !background else { return }
        }
        if let why = noFreeModel { error = why; return }
        useFreeModel()   // setup can pick a paid model while the setting is on
        task?.cancel()   // the person's own request wins; the digest still carries every decision
        runID += 1
        let id = runID
        let wantsDeep = depth == .deep && !background   // background updates stay quick
        let table = continuing || (depth == .roundtable && !background)
        tableRound = continuing ? tableRound + 1 : (table ? 1 : 0)
        if table { refreshSeats() }
        let seats0 = self.seats
        let called = table ? chairModel(seats0) : model
        let talk = crosstalk
        let round = (current.table.map(\.round).max() ?? 0) + 1
        tableLive = table
        let said: String? = { switch kind { case .seed(let t), .steer(let t, _): return t; default: return nil } }()
        let history = table ? Roundtable.history(current.table) : ""
        let topic = current.card?.title ?? current.title
        livePending = []; liveTable = []; liveTyping = []; liveKeys = [:]
        if table, !continuing, let said {
            idea?.table.append(TableMessage(round: round, role: "You", model: "", text: said))   // you're at the table too
        }
        if !background && !depthLocked { depth = .quick }   // Deep and Roundtable were for this message only
        error = nil; scouts = []; resetProgress()
        isThinking = true; isBackground = background
        step(background ? "Updating from your choices…"
             : table ? (Roundtable.isSolo(seats) ? "The roundtable is meeting in \(Provider.parse(called).provider.name)…" : "\(seats.count) seats taking turns…")
             : "Asking \(provider.name)…")
        if table { seatScouts(seats0) }
        timingKey = background ? nil : (table ? "table:" : "") + called
        let notes = waitNotes.map { "- \($0.question) \($0.answer)" }.joined(separator: "\n")
        waitNotes = []
        let cause = Self.cause(of: kind, in: current, background: background)
        let addNodes: Bool = { if case .finish = kind { return false }; return true }()
        let req0 = request(current, kind, deep: wantsDeep, notes: notes, table: table, seats: seats0)
        task = Task { [weak self] in
            var req = req0
            var attempt = 0
            var seats = seats0
            // Sent in the first moment after launch: find the providers first, so a mixed table isn't seated as a solo
            // and a paid model isn't called when only free ones are allowed.
            if let s = self, (table && !s.scanned) || s.mustFindFree {
                s.step("Finding your AIs…")
                await s.scanProviders()
                guard s.runID == id else { return }
                if let why = s.noFreeModel { s.finishFailed(why, run: id); return }
                if table { seats = s.seats; s.seatScouts(seats) }
                req = s.request(current, kind, deep: wantsDeep, notes: notes, table: table, seats: seats)   // the scan may have changed the model
                if !background { s.timingKey = (table ? "table:" : "") + req.model }
                s.step(table ? "The roundtable is meeting…" : "Asking \(s.provider.name)…")
            }
            if table, let s = self, seats.contains(where: \.isOpen) {
                s.step("Picking the right people for this…")
                do {
                    seats = try await Roundtable.fill(seats, digest: "IDEA: \(said.map { "\(topic)\n\($0)" } ?? topic)\n\n\(current.digest())",
                                                      lenses: current.lenses, base: req, runner: s.runner)
                } catch { s.finishFailed(nil, run: id); return }
                guard s.runID == id else { return }
                s.seats = seats; s.keepCast(); s.seatScouts(seats)
                s.step("The roundtable is meeting…")
            }
            while true {
                attempt += 1
                do {
                    guard let runner = self?.runner else { return }
                    try Task.checkCancellation()   // replaced before it started: don't launch the CLI at all
                    let onEvent: @Sendable (StreamEvent) -> Void = { e in Task { @MainActor in if self?.runID == id { self?.handle(e) } } }
                    let info = table
                        ? try await Roundtable.run(req, seats: seats, topic: topic, history: history, said: said, crosstalk: talk, runner: runner, onLine: { line in
                            Task { @MainActor in if self?.runID == id { self?.live(line, round: round, seats: seats) } }
                        }, onSeat: { role, status, done, proposed in
                            Task { @MainActor in if self?.runID == id { self?.seatStatus(role, status, done, proposed, seats: seats) } }
                        }, onEvent: onEvent)
                        : try await runner.run(req, onEvent: onEvent)
                    let turn = try StreamParser.decodeTurn(info)
                    if table, self?.runID == id { self?.recordChair(turn, round: round, seats: seats) }
                    self?.finish(turn, session: table ? nil : info.sessionID, run: id, cause: cause, addNodes: addNodes)
                    if table, let self, self.runID == id, Self.tableKeepsGoing(turn, round: self.tableRound, limit: self.tableRounds) {
                        self.run(.deeper, continuing: true)
                    }
                    return
                } catch is CancellationError {
                    self?.finishFailed(nil, run: id); return
                } catch ThinkError.failed(let m) where req.resume != nil && attempt == 1 && !m.isEmpty {
                    req.resume = nil   // the saved session may be gone; the prompt carries the full map
                } catch {
                    self?.finishFailed(Task.isCancelled ? nil : error.localizedDescription, run: id); return
                }
            }
        }
    }

    /// One turn's request. A meeting is called on its chair's model and never resumes, so it isn't retried.
    private func request(_ idea: Idea, _ kind: TurnKind, deep wanted: Bool, notes: String, table: Bool, seats: [Seat]) -> ThinkRequest {
        let called = table ? chairModel(seats) : model
        let provider = Provider.parse(called).provider
        let deep = wanted && self.provider.hasScouts   // only Claude has scouts
        return ThinkRequest(model: called, effort: table ? chairEffort(seats) : efforts.contains(effort) ? effort : "",
                            prompt: Prompt.user(idea, kind, depth: deep ? .deep : .quick, lenses: lenses)
                                + ProjectContext.section(idea.context, canRead: provider == .claude)
                                + (notes.isEmpty ? "" : "\n\nWHILE THE LAST TURN RAN, THE PERSON ADDED (their own words about the idea; use them):\n" + notes),
                            resume: provider.resumes && !table ? idea.sessionID : nil, deep: deep,
                            dirs: idea.context.filter { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: $0, isDirectory: &d) && d.boolValue })
    }

    private func seatScouts(_ seats: [Seat]) {
        scouts = Roundtable.isSolo(seats) || seats.contains(where: \.isOpen) ? [] : seats.map { s in Scout(id: s.role, lens: s.role, status: "Waiting", model: s.model) }
    }

    private func seatStatus(_ role: String, _ status: String, _ done: Bool, _ proposed: TurnResult?, seats: [Seat]) {
        if let t = proposed {
            flushLive()   // its opening line is in before its proposals are pinned to it
            if let id = liveKeys["o-\(role)"], let i = liveTable.firstIndex(where: { $0.id == id }) {
                liveTable[i].proposals = t.nodes.map { $0.label ?? $0.title }
            }
        }
        guard let i = scouts.firstIndex(where: { $0.id == role }) else { return }
        scouts[i].status = status; scouts[i].done = done
    }

    /// A line arrived or grew. Tokens come dozens a second from several seats at once, so they're applied in batches
    /// about ten times a second; redrawing the window for each one made everything stutter.
    private func live(_ line: Roundtable.LiveLine, round: Int, seats: [Seat]) {
        livePending.append(line)
        liveRound = (round, seats)
        guard !liveFlushing else { return }
        liveFlushing = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000)
            self?.flushLive()
        }
    }
    private var liveRound: (Int, [Seat])?

    private func flushLive() {
        liveFlushing = false
        guard !livePending.isEmpty, let (round, seats) = liveRound else { return }
        let cast = Roundtable.personas(seats.map(\.role))
        var table = liveTable, typing = liveTyping
        for l in livePending {
            if let id = liveKeys[l.key], let i = table.firstIndex(where: { $0.id == id }) {
                table[i].text = l.text; table[i].to = l.to
                if l.done { typing.remove(id) } else { typing.insert(id) }
            } else {
                let m = TableMessage(round: round, role: l.role, model: seats.first { $0.role == l.role }?.model ?? chairModel(seats),
                                     text: l.text, name: cast[l.role]?.name, to: l.to)
                liveKeys[l.key] = m.id; table.append(m)
                if !l.done { typing.insert(m.id) }
            }
        }
        livePending = []
        liveTable = table; liveTyping = typing
    }

    /// The chair's verdict closes the round. A solo cast has no separate seat calls, so each seat's part is read off
    /// the lens of the nodes it raised.
    private func recordChair(_ turn: TurnResult, round: Int, seats: [Seat]) {
        flushLive()
        var lines = liveTable
        if Roundtable.isSolo(seats) {   // one call: each seat's proposals are the nodes with its lens, on its first line
            for s in seats {
                let mine = turn.nodes.filter { $0.lens?.caseInsensitiveCompare(s.role) == .orderedSame }
                if !mine.isEmpty, let i = lines.firstIndex(where: { $0.role == s.role }) { lines[i].proposals = mine.map { $0.label ?? $0.title } }
            }
        }
        idea?.table += lines.filter { !$0.text.isEmpty }
        idea?.table.append(TableMessage(round: round, role: "Chair", model: chairModel(seats), text: Roundtable.verdict(turn)))
        liveTable = []; liveTyping = []; liveKeys = [:]
    }

    /// The table hands back to the person once it has something for them to decide: a split (a new question) or an
    /// agreed answer to review. Otherwise it takes another round, up to the limit.
    nonisolated static func tableKeepsGoing(_ turn: TurnResult, round: Int, limit: Int = Roundtable.maxRounds) -> Bool {
        round < limit && turn.settle.isEmpty && !turn.nodes.contains { $0.kind == .question }
    }

    private func handle(_ e: StreamEvent) {
        guard isThinking else { return }
        lastEventAt = Date()
        switch e {
        case .status(let s): step(s)
        case .scoutStarted(let id, let lens):
            if !scouts.contains(where: { $0.id == id }) { scouts.append(Scout(id: id, lens: lens, status: "Starting…")) }
            step("\(scouts.count) scout\(scouts.count == 1 ? "" : "s") exploring…")
        case .scoutStatus(let id, let s):
            if let i = scouts.firstIndex(where: { $0.id == id }) { scouts[i].status = s }
        case .scoutFinished(let id):
            if let i = scouts.firstIndex(where: { $0.id == id }) { scouts[i].done = true; scouts[i].status = "Reported" }
            if !scouts.isEmpty && scouts.allSatisfy(\.done) { step("Merging the scouts' findings…") }
        case .blockStart(let index, let tool):
            if tool == "StructuredOutput" {
                draftIndex = index; draftJSON = ""
                step("Writing the map…")
            } else {
                if index == draftIndex { draftIndex = nil }
                if let t = tool, ["WebSearch", "WebFetch"].contains(t) { step(StreamParser.describe(tool: t, input: [:])) }
            }
        case .inputDelta(let index, let chunk):
            guard index == draftIndex else { return }
            draftJSON += chunk
            guard chunk.contains("}") else { return }   // a node can only complete on a closing brace
            let nodes = DraftParser.nodes(in: draftJSON)
            if nodes.count != draftNodes.count {
                draftNodes = nodes
                step("Added “\(nodes.last!.title)”")
                relayout()
            }
            if !writingCard && DraftParser.writingCard(draftJSON) { writingCard = true; step("Writing the summary and render…") }
        case .textDelta(let t):
            // Tokens arrive dozens a second; redrawing the window for each made everything stutter.
            narrationBuffer = String((narrationBuffer + t).suffix(160))
            if Date().timeIntervalSince(narrationShownAt) > 0.25 { narration = narrationBuffer; narrationShownAt = Date() }
        case .thinkingTokens(let n):
            let line = "Thinking (~\(n) tokens)"
            if activity.last?.hasPrefix("Thinking (") == true { activity[activity.count - 1] = line; status = line } else { step(line) }
        case .result: break
        }
    }

    /// One visible step: becomes the status line and joins the recent-steps list.
    private func step(_ s: String) {
        status = s
        if activity.last != s { activity = Array((activity + [s]).suffix(5)) }
    }

    private func resetProgress() {
        activity = []; narration = ""; narrationBuffer = ""; status = nil
        startedAt = Date(); lastEventAt = Date()
        draftNodes = []; draftIndex = nil; draftJSON = ""; writingCard = false
        preview = nil; draftIDs = []
    }

    /// The note a node carries about why it appeared, so the map explains its own growth.
    static func cause(of kind: TurnKind, in idea: Idea, background: Bool) -> String? {
        let t = { (id: String) in "“\(idea.node(id)?.title ?? id)”" }
        switch kind {
        case .seed: return nil
        case .expand(let id): return "You went deeper on \(t(id))"
        case .steer(let text, let at): return at.map { "You asked about \(t($0)): \(text)" } ?? "You added: \(text)"
        case .act(let id, let verb): return "\(verb.label) on \(t(id))"
        case .update(let d): return "You decided: " + d.joined(separator: "; ")
        case .askMore: return "You asked for more questions"
        case .refine: return "You narrowed to what you kept"
        case .premortem: return "Pre-mortem"
        case .explainBack: return "Explain it back"
        case .finish: return "Finished by the AI"
        case .nextVersion: return "Next version"
        case .deeper: return "The roundtable kept going"
        }
    }

    private func finish(_ turn: TurnResult, session: String?, run: Int, cause: String?, addNodes: Bool = true) {
        guard run == runID, var i = idea else { return }
        if let k = timingKey, let t = startedAt { learnTiming(k, Date().timeIntervalSince(t)) }
        record(i, "AI Turn")
        i.merge(turn, cause: cause, addNodes: addNodes)
        i.sessionID = session ?? i.sessionID
        i.corrections = []   // the model has now seen them
        if let t = i.card?.title, !t.isEmpty { i.title = t }
        if !i.lenses.isEmpty { lenses = i.lenses }
        idea = i
        task = nil; isThinking = false; isBackground = false; tableLive = false
        resetProgress(); startedAt = nil
        refreshSeats()
        relayout(); persist()
        flushDecisions()
    }

    private func finishFailed(_ message: String?, run: Int) {
        guard run == runID else { return }
        let met = tableLive
        error = message; task = nil; isThinking = false; isBackground = false; tableLive = false
        flushLive(); idea?.table += liveTable.filter { !$0.text.isEmpty }; liveTable = []; liveTyping = []; liveKeys = [:]
        scouts = []; resetProgress(); startedAt = nil; relayout()
        if met { persist() }   // what was said at the table outlives the failure
    }

    // MARK: Decisions (one click each; the map grows from them in the background)

    /// Answer a question or define a term, typically by clicking one of the model's choices.
    func choose(_ id: String, _ text: String) {
        guard let n = idea?.node(id) else { return }
        mutate("Answer", seal: !autoThink) { $0.pick(id, text, shuffle: shuffleChoices) }
        decided("\(n.title): \(text)")
    }

    /// Option picked, constraint accepted, risk accepted: the positive action for each kind.
    func affirm(_ id: String) {
        guard let n = idea?.node(id) else { return }
        if n.byAI {   // K on Claude's pick confirms just that one
            mutate("Keep the AI’s Choice") { i in if let k = i.nodes.firstIndex(where: { $0.id == id }) { i.nodes[k].byAI = false } }
            return
        }
        if n.state == .kept { toggleKeep(id); return }
        mutate(n.kind == .option ? "Pick" : "Accept", seal: !autoThink) { i in
            i.toggleKeep(id)
            if n.kind == .risk { i.setAnswer(id, "Accepted") }
        }
        decided(n.kind == .risk ? "Accepted the risk: \(n.title)" : "Chose: \(n.title)")
    }

    private func decided(_ what: String) {
        guard autoThink else { return }
        pendingDecisions.append(what)
        if !isThinking { flushDecisions() }
    }

    private func flushDecisions() {
        guard autoThink, !pendingDecisions.isEmpty, !isThinking else { return }
        let d = pendingDecisions; pendingDecisions = []
        run(.update(d), background: true)
    }

    func skip(_ id: String) { skipped.insert(id); derive(force: true) }
    func askMore() {
        skipped = []
        if idea?.enough == true { mutate("Ask Me More") { $0.enough = false } }
        run(.askMore)
    }

    /// "That's enough questions": the card steps aside and turns stop adding questions until the person asks again.
    func enoughQuestions() { mutate("Enough Questions") { $0.enough = true } }

    func nextDecision() {
        guard let next else { notice = "Nothing left to decide. Export the brief, or go deeper."; return }
        selected = next.node   // the dock shows next.reason on the node's card
    }

    func toggleBranch(_ id: String) {
        let open = TreeLayout.expanded(idea ?? Idea(title: ""), focus: selected, overrides: expanded).contains(id)
        expanded[id] = !open
    }

    // MARK: Map editing

    func toggleKeep(_ id: String) { mutate("Keep") { $0.toggleKeep(id) } }
    func archive(_ id: String) { if selected == id { selected = nil }; mutate("Set Aside") { $0.archive(id) } }
    func restore(_ id: String) { mutate("Bring Back") { $0.restore(id) } }
    func answer(_ id: String, _ text: String?) { mutate("Answer") { $0.setAnswer(id, text) } }
    func setLink(_ id: String, _ status: LinkStatus) { mutate("Judge Dependency") { $0.setLink(id, status) } }
    func addLink(from: String, to: String, kind: LinkKind, why: String) { mutate("Add Dependency") { $0.addLink(from: from, to: to, kind: kind, why: why) } }

    func markWrong(_ claim: Claim) {
        mutate("Mark Wrong") { i in if !i.corrections.contains(claim.text) { i.corrections.append(claim.text) } }
        notice = "Noted. The next turn will correct it."
    }

    /// `seal: false` when an update turn will follow (it seals the branch once it has added what the decision opens up).
    private func mutate(_ name: String, seal: Bool = true, _ f: (inout Idea) -> Void) {
        guard var i = idea else { return }
        record(i, name)
        f(&i); i.normalizeReopened()
        if seal { i.sealComplete() } else { i.sealed = i.sealed.filter { i.isComplete($0) } }
        idea = i; relayout(); persist()
    }

    // MARK: Undo (whole-idea snapshots; an idea is small)

    /// Registers going back to `old`. Called again while undoing, it registers the redo.
    private func record(_ old: Idea, _ name: String) {
        guard let um = undoManager else { return }
        um.registerUndo(withTarget: self) { t in MainActor.assumeIsolated { t.restoreSnapshot(old, name) } }
        um.setActionName(name)
    }

    private func restoreSnapshot(_ old: Idea, _ name: String) {
        guard let cur = idea, cur.id == old.id else { return }
        record(cur, name)
        idea = old
        if let s = selected, old.node(s)?.state ?? .archived == .archived { selected = nil }
        relayout(); persist()
    }

    /// Recomputes which branches are open and where everything sits. Deterministic: same map, same picture.
    func relayout() {
        if !draftNodes.isEmpty, let real = idea {
            // Nodes still being written join the map where they will land: same ids as the final merge.
            var p = real
            p.merge(TurnResult(nodes: draftNodes, card: real.card ?? Card(title: "", summary: "")))
            p.card = real.card; p.lenses = real.lenses
            draftIDs = Set(p.nodes.map(\.id)).subtracting(real.nodes.map(\.id))
            preview = p
        } else if preview != nil {
            preview = nil; draftIDs = []
        }
        derive()
        layout = (preview ?? idea).map { TreeLayout.run($0, focus: selected, overrides: expanded, issues: $0 == idea ? issues : nil) }
            ?? TreeLayout.Result()
    }

    private func derive(force: Bool = false) {
        guard force || idea != derivedFor else { return }
        derivedFor = idea
        guard let i = idea else { issues = []; next = nil; combos = nil; questionCount = 0; followUpID = nil; return }
        issues = i.issues()
        next = i.nextDecision()
        combos = i.combinations()
        let queue = i.enough ? [] : i.followUps(skipping: skipped, issues: issues)
        questionCount = queue.count
        if followUpID == nil || !queue.contains(where: { $0.id == followUpID }) { followUpID = queue.first?.id }
    }

    // MARK: Ideas

    func newIdea() { stop(); searching = false; commanding = false; undoManager?.removeAllActions(); followUpID = nil; idea = nil; selected = nil; error = nil; expanded = [:]; skipped = []; mode = .idea; lenses = Prompt.defaultLenses; reseat() }

    func open(_ id: UUID) {
        guard let found = ideas.first(where: { $0.id == id }) else { return }
        stop(); undoManager?.removeAllActions(); followUpID = nil; idea = found; selected = nil; error = nil; expanded = [:]; skipped = []; mode = .idea
        lenses = found.lenses.isEmpty ? Prompt.defaultLenses : found.lenses
        reseat()
        relayout()
    }

    func deleteCurrent() {
        guard let i = idea else { return }
        store.delete(i.id); newIdea(); ideas = store.list()
    }

    // MARK: Files and combining

    /// Ideas save on every change; ⌘S just says so (and writes once more).
    func saveNow() { persist(); if error == nil { notice = "Saved. Ideas also save automatically as you work." } }

    /// The idea as a file to share: attached project paths and the session stay on this Mac.
    func ideaFile() -> Data? { idea.flatMap { try? store.encode($0.shareable) } }

    /// Opens an idea file as a new saved idea. A file of an idea already here becomes a copy, never an overwrite.
    func importIdea(_ data: Data) {
        do {
            // A file from someone else must not choose which of this Mac's files are read and sent to an AI.
            var i = try store.decode(data).shareable
            if ideas.contains(where: { $0.id == i.id }) { i.id = UUID(); i.title += " (copy)" }
            i.updated = Date()
            try store.save(i); ideas = store.list(); open(i.id)
            notice = "Opened “\(i.title)”."
        } catch { self.error = "That file isn't a Thinktank idea: \(error.localizedDescription)" }
    }

    /// Several ideas become one new map (the originals stay as they were), then Claude looks for where they meet.
    func combine(_ ids: [UUID]) {
        let chosen = ids.compactMap { id in ideas.first { $0.id == id } }
        guard chosen.count >= 2 else { return }
        stop(); undoManager?.removeAllActions()
        idea = Idea.combine(chosen); selected = nil; error = nil; expanded = [:]; skipped = []; mode = .idea
        lenses = Prompt.defaultLenses; reseat()
        persist(); relayout()
        let names = chosen.map { "“\($0.title)”" }.joined(separator: ", ")
        run(.steer("I combined these ideas into one map: \(names). Their branches carry ids starting i1-, i2- and so on. "
                   + "Find where they connect, overlap or conflict: add requires/implies/excludes links between their nodes, "
                   + "a few nodes that join them, and rewrite the card for the combined idea."))
    }

    private func persist() {
        guard let i = idea else { return }
        do { try store.save(i) } catch { self.error = "Couldn't save: \(error.localizedDescription)" }
        // Update the list in memory; re-reading every idea from disk on each click was slow.
        ideas.removeAll { $0.id == i.id }
        ideas.insert(i, at: ideas.firstIndex { $0.updated <= i.updated } ?? ideas.endIndex)
    }

    // MARK: Territory (space between ideas)

    func findBridges(between ids: [UUID]) {
        let chosen = ids.compactMap { id in ideas.first { $0.id == id } }
        guard chosen.count >= 2, canAct else { return }
        if let why = noFreeModel { error = why; return }
        useFreeModel()
        if isThinking { stop() }
        runID += 1
        let id = runID
        error = nil; scouts = []; resetProgress(); isThinking = true
        step("Looking between \(chosen.count) ideas…")
        task = Task { [weak self] in
            do {
                if let s = self, s.mustFindFree {
                    await s.scanProviders()
                    guard s.runID == id else { return }
                    if let why = s.noFreeModel { s.finishFailed(why, run: id); return }
                }
                guard let req = self.map({ s in
                    ThinkRequest(model: s.model, effort: s.efforts.contains(s.effort) ? s.effort : "", prompt: BridgePrompt.user(chosen),
                                 system: BridgePrompt.system, schema: BridgePrompt.schema)
                }) else { return }
                try Task.checkCancellation()
                guard let runner = self?.runner else { return }
                let info = try await runner.run(req) { e in Task { @MainActor in if self?.runID == id { self?.handle(e) } } }
                let result = try StreamParser.decode(BridgeResult.self, info)
                guard self?.runID == id else { return }
                self?.finishBridges(BridgePrompt.bridges(from: result, ideas: chosen))
            } catch {
                guard let self, self.runID == id else { return }
                self.finishFailed(error is CancellationError ? nil : error.localizedDescription, run: id)
                self.flushAfterSearch()
            }
        }
    }

    private func finishBridges(_ r: (bridges: [Bridge], profiles: [UUID: IdeaProfile])) {
        territory.bridges.append(contentsOf: r.bridges)
        territory.profiles.merge(r.profiles) { $1 }
        saveTerritory()
        task = nil; isThinking = false; resetProgress(); startedAt = nil
        notice = r.bridges.isEmpty ? "No grounded bridge found between those ideas." : nil
        flushAfterSearch()
    }

    /// Acts on what was decided while the search ran. Starting that update clears `error`, so the search's own is put back.
    private func flushAfterSearch() {
        let message = error
        flushDecisions()
        error = message
    }

    func dismiss(_ bridge: Bridge) {
        guard let i = territory.bridges.firstIndex(where: { $0.id == bridge.id }) else { return }
        territory.bridges[i].dismissed = true; saveTerritory()
    }

    /// A bridge becomes its own idea only when the person chooses it; the original ideas stay untouched.
    func spinOut(_ bridge: Bridge) {
        guard let i = territory.bridges.firstIndex(where: { $0.id == bridge.id }) else { return }
        stop()
        var new = Idea(title: String(bridge.question.prefix(80)))
        new.origin = bridge.question
        territory.bridges[i].spunOut = new.id; saveTerritory()
        idea = new; selected = nil; expanded = [:]; mode = .idea; reseat()
        let from = bridge.sources.map { "\($0.title)" }.joined(separator: "; ")
        run(.seed("\(bridge.question)\nIt connects: \(from).\nWhy it might work: \(bridge.whyItMightWork)\nWhy it might be wrong: \(bridge.whyItMightBeWrong)"))
    }

    private func saveTerritory() {
        do { try store.saveTerritory(territory) } catch { self.error = "Couldn't save bridges: \(error.localizedDescription)" }
    }

    // MARK: Output

    func briefMarkdown() -> String? {
        idea.map { Brief.markdown($0, bridges: territory.bridges, ideaTitles: titles) }
    }

    func briefHTML() -> String? {
        idea.map { Brief.html($0, bridges: territory.bridges, ideaTitles: titles) }
    }
    /// The page exactly as it goes out under these choices.
    func sharedHTML(_ i: Idea, _ o: ShareOptions) -> String {
        var b = o.connections ? territory.bridges : []
        if !o.sources { for k in b.indices { b[k].priorArt = [] } }
        return Brief.html(i.redacted(o), bridges: b, ideaTitles: titles)
    }
    /// This idea has connections worth offering to share.
    var hasConnections: Bool { territory.bridges.contains { b in !b.dismissed && idea.map { b.ideas.contains($0.id) } ?? false } }
    func ideaFile(_ i: Idea) -> Data? { try? store.encode(i.shareable) }

    private var titles: [UUID: String] { Dictionary(uniqueKeysWithValues: ideas.map { ($0.id, $0.title) }) }
}
