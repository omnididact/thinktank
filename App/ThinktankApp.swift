import SwiftUI
import UniformTypeIdentifiers

@main
struct ThinktankApp: App {
    @StateObject private var thinker: Thinker
    @StateObject private var updates: Updates
    private let prefs: UserDefaults

    init() {
        // Always open on the main window: restoring a saved set of windows (say, a Settings window from an older
        // build) could leave the app running with no window at all.
        UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true])
        let env = ProcessInfo.processInfo.environment
        let mock = env["THINKTANK_MOCK"] == "1"
        // Mock runs keep their settings out of the real preferences.
        prefs = mock ? UserDefaults(suiteName: "thinktank-mock")! : .standard
        let t = Thinker(runner: mock ? MockThinker() : RoutingRunner(), defaults: prefs)
        _thinker = StateObject(wrappedValue: t)
        _updates = StateObject(wrappedValue: Updates(start: !mock))
        // Demo/screenshot aid for mock mode only.
        if mock, let seed = env["THINKTANK_SEED"] {
            Task { @MainActor in
                if env["THINKTANK_DEMO_DEEP"] != nil { t.depth = .deep }
                if env["THINKTANK_DEMO_TABLE"] != nil { t.depth = .roundtable }
                t.submit(seed)
                while t.isThinking { try? await Task.sleep(nanoseconds: 100_000_000) }
                if env["THINKTANK_DEMO_NEXT"] != nil { t.nextDecision() }
                if env["THINKTANK_DEMO_CHOOSE"] != nil {   // settle three things, the way a person would click through
                    for _ in 0..<3 {
                        guard let id = t.selected, let n = t.idea?.node(id) else { break }
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        if let c = n.choices.first { t.choose(id, c) } else { t.affirm(id) }
                        while t.isThinking { try? await Task.sleep(nanoseconds: 100_000_000) }
                        t.nextDecision()
                    }
                }
                if env["THINKTANK_DEMO_EXPAND"] != nil, let id = t.idea?.nodes.first(where: { $0.kind == .option })?.id {
                    t.toggleKeep(id); t.selected = id; t.expand(id)
                    while t.isThinking { try? await Task.sleep(nanoseconds: 100_000_000) }
                    if let req = t.idea?.issues().first?.node { t.selected = req }
                }
                if env["THINKTANK_DEMO_FINISH"] != nil {   // Finish with AI, then optionally accept and make a version
                    t.finishWithAI()
                    while t.isThinking { try? await Task.sleep(nanoseconds: 100_000_000) }
                    if env["THINKTANK_DEMO_VERSION"] != nil {
                        t.acceptAI()
                        t.makeVersion()
                        while t.isThinking { try? await Task.sleep(nanoseconds: 100_000_000) }
                    } else if env["THINKTANK_DEMO_ACCEPT"] != nil {
                        t.acceptAI()
                    } else {
                        t.selected = t.idea?.pendingAI.first?.id
                    }
                }
                if env["THINKTANK_DEMO_SUPPORT"] != nil { t.support = (true, true) }
                if env["THINKTANK_DEMO_SHARE"] != nil { t.sharing = true }
                if env["THINKTANK_DEMO_DELIVER"] != nil {
                    t.deliver(.handoff, files: ["PROMPT.md", "BRIEF.md", "brief.html", "idea.thinktank"], at: URL(fileURLWithPath: NSTemporaryDirectory()))
                }
                if let screen = env["THINKTANK_DEMO_TERRITORY"] {
                    t.newIdea(); t.submit(screen)
                    while t.isThinking { try? await Task.sleep(nanoseconds: 100_000_000) }
                    t.mode = .territory
                    t.findBridges(between: t.ideas.map(\.id))
                }
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(thinker)
                .environmentObject(updates)
                .defaultAppStorage(prefs)
                .frame(minWidth: 1100, minHeight: 720)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updates.updater.checkForUpdates() }.disabled(!updates.canCheck)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { thinker.showSettings = true }.keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                Button("New Idea") { thinker.newIdea() }.keyboardShortcut("n")
                Button("Open Idea File…") { Export.openIdeaFile(thinker) }.keyboardShortcut("o")
            }
            CommandGroup(before: .saveItem) {
                Button("Save") { thinker.saveNow() }.keyboardShortcut("s").disabled(thinker.idea == nil)
                Button("Export Idea File…") { Export.saveIdeaFile(thinker) }.keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(thinker.idea == nil)
                if let id = thinker.idea?.id { CombineMenu(current: id).environmentObject(thinker) }
            }
            CommandGroup(after: .newItem) {
                Divider()
                Button("Hand Off to AI…") { Export.handoff(thinker) }.keyboardShortcut("h", modifiers: [.command, .shift])
                    .disabled(thinker.idea == nil)
                Button("Share…") { thinker.sharing = true }.keyboardShortcut("s", modifiers: [.command, .option])
                    .disabled(thinker.idea == nil)
                Button("Copy Brief for AI") { Export.copyMarkdown(thinker) }.keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(thinker.idea == nil)
                Button("Export Brief as HTML…") { Export.save(thinker, html: true) }.keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(thinker.idea == nil)
                Button("Export Brief as Markdown…") { Export.save(thinker, html: false) }.disabled(thinker.idea == nil)
            }
            // The map has no text to find in; ⌘F finds a node instead. These act on the map, so not in Connections.
            CommandGroup(replacing: .textEditing) {
                Button("Find Node…") { thinker.searching = true }.keyboardShortcut("f").disabled(noMap)
                Button("Commands…") { thinker.commanding = true }.keyboardShortcut("k").disabled(noMap)
            }
            CommandGroup(after: .toolbar) {
                Button("Zoom In") { thinker.camera = .zoomIn }.keyboardShortcut("=").disabled(noMap)
                Button("Zoom Out") { thinker.camera = .zoomOut }.keyboardShortcut("-").disabled(noMap)
                Button("Show Whole Map") { thinker.camera = .fit }.keyboardShortcut("0").disabled(noMap)
                Divider()
            }
            CommandGroup(replacing: .help) {
                Button("Keyboard Shortcuts") { thinker.showHelp = true }.keyboardShortcut("/")
                Button("Set Up AI…") { prefs.set(false, forKey: "setupSeen") }
                Button("Show the Welcome Again") { prefs.set(false, forKey: "introSeen"); prefs.set(false, forKey: "setupSeen") }
                Divider()
                Button("Support Thinktank…") { thinker.support = (true, false) }
            }
            CommandMenu("Think") {
                Button("Next Decision") { thinker.nextDecision() }.disabled(thinker.idea == nil)
                Button("Ask Me More Questions") { thinker.askMore() }.disabled(thinker.idea == nil || !thinker.canAct)
                Toggle("Think After Each Decision", isOn: $thinker.autoThink)
                Toggle("Keep Deep Mode On", isOn: Binding(get: { thinker.depthLocked && thinker.depth == .deep },
                                                         set: { on in thinker.depth = on ? .deep : .quick; thinker.depthLocked = on }))
                Toggle("Shuffle Answer Order (Test)", isOn: $thinker.shuffleChoices)
                let t = thinker.answerOrder
                if t.picks > 0 {
                    Text("Test: \(t.picks) picks · model's top \(t.top) · shown first \(t.first) · chance ≈ \(Int((t.chance * Double(t.picks)).rounded()))")
                }
                Divider()
                Button("Pre-mortem") { thinker.premortem() }.disabled(thinker.idea == nil || !thinker.canAct)
                Button("Explain It Back") { thinker.explainBack() }.disabled(thinker.idea == nil || !thinker.canAct)
                Button("Narrow to Kept") { thinker.narrow() }.disabled((thinker.idea?.kept.isEmpty ?? true) || !thinker.canAct)
                Divider()
                Button(thinker.mode == .idea ? "Show Connections" : "Show Idea") { thinker.mode = thinker.mode == .idea ? .territory : .idea }
                    .keyboardShortcut("t")
            }
        }
    }

    private var noMap: Bool { thinker.idea == nil || thinker.mode == .territory }
}

/// Merge the current idea with another into a new map; the originals stay as they were.
struct CombineMenu: View {
    @EnvironmentObject var thinker: Thinker
    let current: UUID
    var body: some View {
        let others = thinker.ideas.filter { $0.id != current }
        Menu("Combine With") {
            ForEach(others) { o in Button(o.name) { thinker.combine([current, o.id]) } }
        }.disabled(others.isEmpty)
    }
}

enum Export {
    private static let ideaType = UTType(filenameExtension: "thinktank") ?? .json

    @MainActor static func saveIdeaFile(_ t: Thinker) {
        guard let idea = t.idea, let data = t.ideaFile() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName(idea) + ".thinktank"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic); t.deliver(.ideaFile, files: [url.lastPathComponent], at: url) }
        catch { t.error = "Couldn't save: \(error.localizedDescription)" }
    }

    @MainActor static func openIdeaFile(_ t: Thinker) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [ideaType, .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { t.importIdea(try Data(contentsOf: url)) } catch { t.error = "Couldn't open: \(error.localizedDescription)" }
    }

    static func fileName(_ idea: Idea) -> String {
        let n = idea.title.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        return n.isEmpty ? "idea" : n
    }

    /// The product of a session: a folder any AI or person can build from. The prompt is also put on the clipboard.
    @MainActor static func handoff(_ t: Thinker) {
        guard let idea = t.idea, let brief = t.briefMarkdown(), let html = t.briefHTML() else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = "Hand Off Here"
        panel.message = "Thinktank makes a folder here with PROMPT.md for your AI, the full brief, and the idea file."
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let folder = parent.appendingPathComponent(fileName(idea) + " handoff", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (name, data) in Handoff.files(idea, brief: brief, html: html, ideaFile: t.ideaFile()) {
                try data.write(to: folder.appendingPathComponent(name), options: .atomic)
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(Handoff.prompt(idea), forType: .string)
            let names = ["PROMPT.md", "BRIEF.md", "brief.html", "render.html", "idea.thinktank"]
                .filter { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
            t.deliver(.handoff, files: names, at: folder)
        } catch { t.error = "Couldn't make the handoff: \(error.localizedDescription)" }
    }

    @MainActor static func copyMarkdown(_ t: Thinker) {
        guard let md = t.briefMarkdown() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        t.deliver(.copy, files: ["Brief on your clipboard"])
    }

    @MainActor static func save(_ t: Thinker, html: Bool) {
        guard let idea = t.idea, let text = html ? t.briefHTML() : t.briefMarkdown() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName(idea) + (html ? ".html" : ".md")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            t.deliver(html ? .page : .brief, files: [url.lastPathComponent], at: url)
        } catch { t.error = "Couldn't save: \(error.localizedDescription)" }
    }
}
