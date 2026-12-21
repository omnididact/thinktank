import SwiftUI

struct RootView: View {
    @EnvironmentObject var thinker: Thinker
    @State private var bubbleOpen = true
    @State private var waitLong = false
    /// Something to do and see while a slow turn runs, unless there's already a question to answer or progress streaming in.
    private var showWait: Bool {
        waitLong && thinker.isThinking && !thinker.isBackground && !thinker.drafting
            && !(thinker.followUp != nil && (thinker.idea?.turns ?? 0) > 0) && thinker.selected == nil
    }
    @AppStorage("introSeen") private var introSeen = false
    @AppStorage("setupSeen") private var setupSeen = false
    /// Screenshot aid, mock mode only: THINKTANK_DEMO_ONBOARD=welcome|mind|ready.
    private static let demoStep: OnboardingView.Step? = ProcessInfo.processInfo.environment["THINKTANK_MOCK"] == "1"
        ? ["welcome": .welcome, "mind": .mind, "ready": .ready][ProcessInfo.processInfo.environment["THINKTANK_DEMO_ONBOARD"] ?? ""] : nil
    @Environment(\.undoManager) private var undoManager
    @FocusState private var field: CanvasField?

    @State private var confirmDelete = false
    @State private var dock: CGFloat = 200   // height of the bottom panel (decision + composer)
    static let panelWidth: CGFloat = 340

    var body: some View {
        GeometryReader { geo in
            let panel: CGFloat = showBubble ? Self.panelWidth : 0
            let body = geo.size.height - Theme.statusH
            let area = CGSize(width: geo.size.width - panel, height: body)
            VStack(spacing: 0) {
                ZStack {
                    DotGrid().ignoresSafeArea().allowsHitTesting(false)

                    switch thinker.mode {
                    case .idea:
                        HStack(spacing: 0) {
                            // The map gets the band between the toolbar and the bottom panel, measured, so it never hides nodes.
                            let free = max(160, area.height - Theme.toolbarH - dock)
                            GraphView(size: area, center: CGPoint(x: area.width / 2, y: Theme.toolbarH + free / 2), free: free, field: $field)
                                .frame(width: area.width, height: area.height).clipped()
                            if showBubble {
                                ThoughtBubbleView().frame(width: panel)
                                    .transition(.move(edge: .trailing))
                            }
                        }
                        .transition(.identity)   // switching views cuts; it never dissolves one into the other
                    case .territory:
                        TerritoryView(size: CGSize(width: geo.size.width, height: body))
                            .transition(.identity)
                    }

                    VStack(spacing: 0) {
                        toolbar
                        Spacer()
                        if let e = thinker.error { errorBanner(e).padding(.trailing, panel) }
                        if thinker.mode == .idea {
                            VStack(spacing: 0) {
                                if showWait {
                                    WaitingCard().padding(.bottom, Theme.m)
                                        .transition(.move(edge: .bottom).combined(with: .scale(scale: 0.9, anchor: .bottom)))
                                }
                                ArchiveShelf().padding(.bottom, Theme.s)
                                // One panel: the decision on top, the only text box below.
                                VStack(spacing: 0) {
                                    FollowUpView()
                                    if thinker.idea?.turns ?? 0 > 0 { Rectangle().fill(Theme.stroke).frame(width: 600, height: 1) }
                                    ComposerView(field: $field)
                                }
                                .card(Theme.rPanel)
                                .floating()
                                .padding(.bottom, Theme.l)
                            }
                            .frame(maxWidth: .infinity).padding(.trailing, panel)
                            .animation(.spring(response: 0.45, dampingFraction: 0.85), value: showWait)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dock = $0 }
                        }
                    }
                }
                StatusBar()
            }
            // The onboarding light: dim and still while you work, so the map reads first; it wakes and takes the
            // provider's colour while the AI thinks, and settles when the turn ends.
            .background(Aurora(colors: auroraColors, intensity: thinker.isThinking ? 0.3 : 0.22,
                               drifts: thinker.isThinking)
                            // Scoped to the light: on the whole window it dissolved every change a turn made.
                            .animation(.easeInOut(duration: 1.5), value: thinker.isThinking).ignoresSafeArea())
            // Under the welcome or thank-you page nothing takes keys, focus or VoiceOver.
            .disabled(covered).accessibilityHidden(covered)
            // Changed text and symbols swap in place; they never dissolve through each other.
            .contentTransition(.identity)
            .overlay {
                if !setupSeen {
                    OnboardingView(step: Self.demoStep ?? (introSeen ? .mind : .welcome)) { setupSeen = true; introSeen = true }
                        .transition(.move(edge: .bottom))
                } else if thinker.support.shown {
                    SupportView(finishedVersion: thinker.support.afterVersion) { withAnimation { thinker.support.shown = false } }
                        .transition(.move(edge: .bottom))
                }
            }
            .animation(.easeInOut(duration: 0.35), value: setupSeen)
            .animation(.easeInOut(duration: 0.35), value: thinker.support.shown)
            .task { await thinker.scanProviders() }
            .sheet(isPresented: $thinker.showHelp) { ShortcutsView() }
            .sheet(isPresented: $thinker.showSettings) { SettingsView() }
            // A turn that runs past a few seconds gets the waiting card; quick ones never flash it.
            .task(id: thinker.startedAt) {
                waitLong = false
                guard thinker.startedAt != nil else { return }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if !Task.isCancelled { waitLong = true }
            }
            .sheet(isPresented: $thinker.sharing) { ShareSheet() }
            .overlay { if let d = thinker.delivery { DeliveryView(delivery: d).id(d.id).transition(.move(edge: .trailing)) } }
            .confirmationDialog("Delete “\(thinker.idea?.name ?? "")”?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) { thinker.deleteCurrent() }
            } message: { Text("This removes the idea and its map from this Mac. You can't undo it.") }
            .onAppear { thinker.undoManager = undoManager }
            // Ready to type: after the welcome page closes, and on a new idea.
            .onChange(of: covered) { _, c in if !c { focusComposer() } }
            .onChange(of: thinker.idea == nil) { _, empty in if empty { focusComposer() } }
            .onChange(of: undoManager) { _, u in thinker.undoManager = u }
            .task(id: thinker.notice) {
                guard thinker.notice != nil else { return }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if !Task.isCancelled { thinker.notice = nil }   // cancelled = a newer notice is up; leave it
            }
        }
        .ignoresSafeArea(.container, edges: .top)   // the toolbar sits in the title bar, beside the window buttons
    }

    private var covered: Bool { !setupSeen || thinker.support.shown }
    /// On the next turn of the run loop: the text box can't take focus until it's enabled and on screen again.
    private func focusComposer() { DispatchQueue.main.async { field = .composer } }

    private var auroraColors: [Color] {
        let idle = [Theme.accent, Color(hex: "8E75B2"), Color(hex: "D97757")]
        guard thinker.isThinking else { return idle }
        let p = thinker.provider
        // Providers with a real brand hue lead with it; the monochrome ones keep the accent.
        let lead = p.tint == "E8E8E8" ? Theme.accent : Color(hex: p.tint)
        return [lead, Theme.accent, lead.opacity(0.7)]
    }

    /// The bubble appears once there's something in it.
    private var showBubble: Bool {
        bubbleOpen && thinker.mode == .idea && (thinker.idea?.card != nil || thinker.tableLive || !(thinker.idea?.table.isEmpty ?? true))
    }

    /// Actions only, in the title bar beside the window buttons. Counts live in the status line.
    private var toolbar: some View {
        let idea = thinker.idea
        return HStack(spacing: Theme.l) {
            Menu {
                Button("New Idea") { thinker.newIdea() }
                if !thinker.ideas.isEmpty { Divider() }
                ForEach(thinker.ideas) { i in Button(i.name) { thinker.open(i.id) } }
                Divider()
                Button("Open Idea File…") { Export.openIdeaFile(thinker) }
                if let idea {
                    CombineMenu(current: idea.id)
                    Divider(); Button("Delete This Idea…", role: .destructive) { confirmDelete = true }
                }
            } label: { Text(idea?.name.clipped(32) ?? "Ideas").font(.tt(Theme.body, .semibold)) }
                .menuStyle(.borderlessButton).fixedSize()

            Button { thinker.newIdea() } label: { Label("New idea", systemImage: "plus") }.help("New idea (⌘N)")

            if thinker.mode == .idea { Breadcrumbs() }

            if thinker.ideas.count >= 2 || thinker.mode == .territory {
                Picker("", selection: $thinker.mode) {
                    Text("Idea").tag(CanvasMode.idea)
                    Text("Connections").tag(CanvasMode.territory)
                }.pickerStyle(.segmented).labelsHidden().controlSize(.small).frame(width: 170)
                    .help("Connections: this idea beside your others, and what lies between them (⌘T)")
            }

            Spacer()

            if thinker.mode == .idea, let idea {
                if thinker.next != nil {
                    Button { thinker.nextDecision() } label: { Text("Next decision") }
                        .foregroundStyle(Theme.accent).help("Jump to the most useful thing to decide next (N)")
                }
                if !idea.kept.isEmpty {
                    Button { thinker.narrow() } label: { Text("Narrow") }.disabled(!thinker.canAct)
                        .help("Set aside everything you haven't kept or answered, then sharpen what's left")
                }
                Button { thinker.commanding.toggle() } label: { Label("Commands", systemImage: "command") }.help("Commands (⌘K)")
                Button { thinker.searching.toggle() } label: { Label("Find a node", systemImage: "magnifyingglass") }.help("Find a node (⌘F)")
                Menu {
                    Button("Hand Off to AI…") { Export.handoff(thinker) }
                    Button("Share…") { thinker.sharing = true }
                    Button("Copy Brief for AI") { Export.copyMarkdown(thinker) }
                    Button("Export Brief as HTML…") { Export.save(thinker, html: true) }
                    Button("Export Brief as Markdown…") { Export.save(thinker, html: false) }
                    Divider()
                    Button("Export Idea File…") { Export.saveIdeaFile(thinker) }
                } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Export")
                if idea.card != nil {
                    Button { withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { bubbleOpen.toggle() } } label: { Label("Brief panel", systemImage: "sidebar.right") }.help("Brief panel")
                }
            }
            Button { thinker.showSettings = true } label: { Label("Settings", systemImage: "gearshape") }.help("Settings (⌘,)")
        }
        .buttonStyle(.plain).labelStyle(.iconOnly)
        .font(.tt(Theme.body, .medium))
        .padding(.leading, 80).padding(.trailing, Theme.l)
        .frame(height: 32).frame(height: Theme.toolbarH, alignment: .top)   // centred on the window buttons
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: Theme.s) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.needs)
            Text(message).font(.tt(Theme.body)).textSelection(.enabled)
            Spacer()
            Button("Dismiss") { thinker.error = nil }.buttonStyle(.borderless)
        }
        .padding(Theme.m)
        .card(Theme.rCard)
        .padding(.horizontal, Theme.xl).padding(.bottom, Theme.s)
    }
}

/// Where you are in the tree, after the idea's name: "/ Who sends from it? / Draft". Click a step to go there.
struct Breadcrumbs: View {
    @EnvironmentObject var thinker: Thinker
    var body: some View {
        if let idea = thinker.idea, let id = thinker.selected, let n = idea.node(id) {
            let path = idea.ancestors(of: id).reversed().compactMap { idea.node($0) } + [n]
            HStack(spacing: Theme.s - 2) {
                ForEach(path) { p in
                    Text("/").foregroundStyle(.tertiary)
                    Button(p.name) { thinker.selected = p.id }.lineLimit(1)
                        .foregroundStyle(p.id == id ? .primary : .secondary)
                }
            }
            .font(.tt(Theme.body)).frame(maxWidth: 520, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct IssuesPopover: View {
    let idea: Idea
    let select: (String) -> Void
    var body: some View {
        let issues = idea.issues()
        VStack(alignment: .leading, spacing: Theme.s) {
            Text("Consequences of what you kept").font(.tt(Theme.title, .semibold))
            if issues.isEmpty { Text("Nothing pending.").foregroundStyle(.secondary) }
            ForEach(issues) { i in
                Button { select(i.node) } label: {
                    Text(i.message).font(.tt(Theme.body))
                        .foregroundStyle(i.kind == .conflict ? Theme.conflict : i.kind == .needsDecision ? Theme.needs : .secondary)
                        .multilineTextAlignment(.leading)
                }.buttonStyle(.plain)
            }
            Divider()
            if let a = idea.linkAccuracy {
                let pct = Int((Double(a.confirmed) / Double(a.judged) * 100).rounded())
                Text("Suggested dependencies you've judged: \(a.confirmed)/\(a.judged) right (\(pct)%).\(pct < 70 ? " Treat suggestions as hints." : "")")
                    .font(.tt(Theme.small)).foregroundStyle(.secondary)
            } else {
                Text("Confirm or reject suggested dependencies on a node to teach Thinktank how far to trust them.")
                    .font(.tt(Theme.small)).foregroundStyle(.secondary)
            }
        }
        .padding(Theme.l).frame(width: 380)
    }
}

struct DotGrid: View {
    var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = 28
            for x in stride(from: CGFloat(0), to: size.width, by: s) {
                for y in stride(from: CGFloat(0), to: size.height, by: s) {
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.5, height: 1.5)), with: .color(.white.opacity(0.06)))
                }
            }
        }
    }
}

/// Nodes set aside leave the map and wait here; clicking one brings it (and its path) back.
struct ArchiveShelf: View {
    @EnvironmentObject var thinker: Thinker
    var body: some View {
        let items = thinker.idea?.archived ?? []
        if !items.isEmpty {
            HStack(spacing: Theme.s - 2) {
                Text("Set aside").foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.xs) {
                        ForEach(items) { n in
                            Button { thinker.restore(n.id) } label: {
                                HStack(spacing: Theme.xs) { Glyph(node: n); Text(n.name).lineLimit(1) }
                                    .padding(.horizontal, Theme.s).frame(height: 22)
                                    .card(Theme.rChip)
                            }.buttonStyle(.plain).foregroundStyle(.secondary).help("Bring back")
                        }
                    }
                }
            }
            .font(.tt(Theme.small)).frame(width: 600)
        }
    }
}
