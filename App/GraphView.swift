import SwiftUI

enum CanvasField: Hashable { case canvas, composer }

/// The idea canvas: one world space with the idea's own node at the origin, laid out as a two-sided tree.
/// The camera follows the focused node, so working deeper feels like climbing the tree.
struct GraphView: View {
    @EnvironmentObject var thinker: Thinker
    let size: CGSize
    let center: CGPoint
    let free: CGFloat   // visible height around `center`, clear of the toolbar and the docked card

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pan = CGSize.zero
    @GestureState private var drag = CGSize.zero
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    var field: FocusState<CanvasField?>.Binding   // shared with the dock, whose steer field Return focuses
    @State private var scrollMonitor: Any?
    /// The user moved the camera by hand: new nodes streaming in must not yank it back.
    @State private var userMoved = false
    @State private var frame = CGRect.zero   // the map's rect in the window, for scroll hit-testing and ⌘-scroll zoom
    /// A decision just made: a ring leaves the node, then its consequences light up in their link colours.
    @State private var ripple: Ripple?
    struct Ripple: Equatable { let id: String; let echoes: [String: Color]; let stamp = UUID() }

    var body: some View {
        let idea = thinker.preview ?? thinker.idea   // includes nodes still being written
        let r = thinker.layout
        let nodes = (idea?.visible ?? []).filter { r.positions[$0.id] != nil }
        let issues = thinker.issues
        let onPath = Set(thinker.selected.map { [$0] + (idea?.ancestors(of: $0) ?? []) } ?? [])
        let liveLinks = (idea?.links ?? []).filter { $0.status != .rejected }
        let z = zoom * pinch
        // Pan scales with the live pinch so zoom stays anchored on the view's centre, not the composer.
        let origin = CGPoint(x: center.x + pan.width * pinch + drag.width, y: center.y + pan.height * pinch + drag.height)
        let screen = { (p: CGPoint) in CGPoint(x: origin.x + p.x * z, y: origin.y + p.y * z) }

        ZStack {
            Color.clear.contentShape(Rectangle())
                .onTapGesture(count: 2) { fitAll() }
                .onTapGesture { thinker.selected = nil; closePanels(); field.wrappedValue = .canvas }
                .gesture(DragGesture().updating($drag) { v, s, _ in s = v.translation }
                    .onEnded { v in pan.width += v.translation.width; pan.height += v.translation.height; userMoved = true })

            ForEach(nodes) { n in
                if let (a, b) = TreeLayout.edge(n.id, parent: n.parent, in: r) {
                    TreeEdge(from: screen(a), to: screen(b))
                        .stroke(onPath.contains(n.id) ? Theme.accent : Color.white.opacity(0.16), lineWidth: onPath.contains(n.id) ? 1.5 : 1)
                        .allowsHitTesting(false)
                        // A new edge grows out of its parent: scaled up from the parent's end.
                        .transition(.scale(scale: 0, anchor: UnitPoint(x: screen(a).x / max(1, size.width), y: screen(a).y / max(1, size.height))))
                }
            }

            // Dependencies draw over the tree but never move it; only around the focus and for active consequences.
            ForEach(dependencyLinks(idea, issues)) { l in
                if let a = r.positions[l.from], let b = r.positions[l.to] {
                    let (from, to, bow) = arc(a, b)
                    EdgeShape(from: screen(from), to: screen(to), bow: bow)
                        .stroke(l.kind.color.opacity(0.8), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                        .allowsHitTesting(false)
                }
            }

            ScoutLayer(origin: origin, zoom: z)

            ForEach(nodes) { n in
                NodeView(node: n, selected: thinker.selected == n.id, far: z < 0.55,
                         issues: issues.filter { $0.node == n.id },
                         links: liveLinks.filter { $0.from == n.id || $0.to == n.id }.count,
                         folded: r.collapsed[n.id],
                         progress: n.parent == nil ? idea?.progress(of: n.id) : nil,
                         isNew: thinker.draftIDs.contains(n.id),
                         sealed: idea?.sealed.contains(n.id) ?? false)
                    .frame(width: r.sizes[n.id]?.width, alignment: .leading)
                    // Off the selected path, rows step back so the focus reads first.
                    .opacity(thinker.draftIDs.contains(n.id) ? 0.55 : thinker.selected == nil || onPath.contains(n.id) ? 1 : 0.55)
                    .contextMenu { NodeCommands(id: n.id) }
                    .scaleEffect(z)
                    .position(screen(r.positions[n.id]!))
                    .zIndex(thinker.selected == n.id ? 3 : 1)
                    .allowsHitTesting(!thinker.draftIDs.contains(n.id))
                    // A new node springs out of its parent along the edge, instead of appearing in place.
                    // No fades anywhere: things grow out of their parent and shrink back into it.
                    .transition(.asymmetric(insertion: .offset(grow(n, r, screen)).combined(with: .scale(scale: 0.4)),
                                            removal: .offset(grow(n, r, screen)).combined(with: .scale(scale: 0.05))))
                    .onTapGesture { thinker.selected = thinker.selected == n.id ? nil : n.id; field.wrappedValue = .canvas }
            }

            if let rp = ripple, let idea {
                // The decision travels home: a spark runs from the node along its branch to the idea.
                let chain = [rp.id] + idea.ancestors(of: rp.id)
                PathSpark(edges: chain.compactMap { id in
                    TreeLayout.edge(id, parent: idea.node(id)?.parent, in: r).map { (screen($0.0), screen($0.1)) }
                })
                .allowsHitTesting(false).id(rp.stamp)
            }
            if let rp = ripple {
                ForEach([(rp.id, Theme.accent, 0.0)] + rp.echoes.sorted { $0.key < $1.key }.map { ($0.key, $0.value, 0.3) }, id: \.0) { id, color, delay in
                    if let p = r.positions[id], let s = r.sizes[id] {
                        RippleRing(color: color, delay: delay).frame(width: s.width * z, height: s.height * z)
                            .position(screen(p)).allowsHitTesting(false).zIndex(2)
                    }
                }
                .id(rp.stamp)
            }

            if let idea {
                RootNode(title: idea.name, thinking: thinker.isThinking && idea.turns == 0)
                    .scaleEffect(max(z, 0.6)).position(origin).zIndex(4)
                    .onTapGesture { fitAll() }
                    .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { fitAll() }
            } else {
                VStack(spacing: Theme.s) {
                    Text("What are you thinking about?").font(.tt(38, .bold)).tracking(Theme.tracking)
                    Text("Type it in the box below and press Return.").font(.tt(Theme.body)).foregroundStyle(.secondary)
                }.position(center).allowsHitTesting(false)
            }
        }
        // On the whole canvas, so pinching over a node zooms too.
        .simultaneousGesture(MagnifyGesture().updating($pinch) { v, s, _ in s = v.magnification }
            .onEnded { v in
                let z = min(2, max(0.3, zoom * v.magnification))
                pan = CGSize(width: pan.width * z / zoom, height: pan.height * z / zoom); zoom = z; userMoved = true
            })
        .background(GeometryReader { g in
            Color.clear.onAppear { frame = g.frame(in: .global) }.onChange(of: g.frame(in: .global)) { _, f in frame = f }
        })
        .onChange(of: thinker.camera) { _, c in
            guard let c else { return }
            thinker.camera = nil
            switch c { case .fit: fitAll(); case .zoomIn: zoomBy(1.25); case .zoomOut: zoomBy(0.8) }
        }
        .overlay(alignment: .top) {
            if thinker.searching { SearchPanel().padding(.top, Theme.toolbarH + Theme.s) }
            else if thinker.commanding { CommandBar().padding(.top, Theme.toolbarH + Theme.s) }
        }
        .onAppear { scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: scroll) }
        .onDisappear { if let m = scrollMonitor { NSEvent.removeMonitor(m) }; scrollMonitor = nil }
        .focusable()
        .focused(field, equals: .canvas)
        .focusEffectDisabled()
        .onExitCommand { if thinker.searching || thinker.commanding { closePanels() } else { thinker.selected = nil } }
        .onKeyPress(phases: .down, action: key)
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: r)
        .onChange(of: decided(idea)) { old, new in
            // One or two fresh decisions ripple; a bulk settle (Finish with AI) would be noise.
            let fresh = new.subtracting(old)
            guard !reduceMotion, let id = fresh.first, fresh.count <= 2, let idea else { return }
            var echoes: [String: Color] = [:]
            for l in idea.links where l.status != .rejected && (l.from == id || l.to == id) {
                echoes[l.from == id ? l.to : l.from] = l.kind == .implies ? Theme.accent : l.kind.color
            }
            ripple = Ripple(id: id, echoes: echoes)
            let stamp = ripple?.stamp
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { if ripple?.stamp == stamp { ripple = nil } }
        }
        .onChange(of: cameraTarget, initial: true) { _, _ in recenter() }
        .onChange(of: r.positions.count) { _, _ in if thinker.selected == nil, !userMoved { recenter() } }
        .onChange(of: size) { _, _ in recenter() }   // e.g. the thought bubble opened and the map got narrower
        .onChange(of: free) { _, _ in if thinker.selected == nil, !userMoved { recenter() } }   // card grew or went away
    }

    private func closePanels() { thinker.searching = false; thinker.commanding = false }

    /// A dependency's ends and bend. Rows in one column join at their outer edge and bow into the gap beside it,
    /// so the line never runs through the titles between them.
    private func arc(_ a: CGPoint, _ b: CGPoint) -> (CGPoint, CGPoint, CGFloat) {
        guard a.x == b.x, a.y != b.y else { return (a, b, -0.18) }
        let side: CGFloat = a.x < 0 ? -1 : 1, x = a.x + side * TreeLayout.nodeWidth / 2
        return (CGPoint(x: x, y: a.y), CGPoint(x: x, y: b.y), -side * TreeLayout.columnGap / (b.y - a.y))
    }

    private func decided(_ idea: Idea?) -> Set<String> {
        Set(idea?.visible.filter { $0.clarity == .decided }.map(\.id) ?? [])
    }

    /// How far a new node starts from where it lands: at its parent (or the idea, for top-level nodes).
    private func grow(_ n: ThoughtNode, _ r: TreeLayout.Result, _ screen: (CGPoint) -> CGPoint) -> CGSize {
        guard let p = r.positions[n.id] else { return .zero }
        let from = n.parent.flatMap { r.positions[$0] } ?? .zero
        let a = screen(from), b = screen(p)
        return CGSize(width: a.x - b.x, height: a.y - b.y)
    }

    /// The camera sits on the focused node, or on the composer when nothing is focused.
    private var cameraTarget: CGPoint {
        thinker.selected.flatMap { thinker.layout.positions[$0] } ?? .zero
    }

    /// Focused: centre on that node. Overview: fit the map, but never so small the text stops being readable.
    private func recenter() {
        userMoved = false
        let overview = thinker.selected == nil
        let f = fitZoom()
        let z = overview ? min(1, max(0.6, f.zoom)) : zoom
        let c = overview ? f.center : cameraTarget
        withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) { zoom = z; pan = CGSize(width: -c.x * z, height: -c.y * z) }
    }

    private func fitAll() {
        thinker.selected = nil
        userMoved = false
        let f = fitZoom()
        let z = min(1, max(0.3, f.zoom))
        withAnimation(.spring) { zoom = z; pan = CGSize(width: -f.center.x * z, height: -f.center.y * z) }
    }

    /// The zoom and centre that show the whole laid-out map (plus the composer) in this view.
    private func fitZoom() -> (zoom: CGFloat, center: CGPoint) {
        let r = thinker.layout
        var xs = [-TreeLayout.root.width / 2, TreeLayout.root.width / 2]
        var ys = [-TreeLayout.root.height / 2, TreeLayout.root.height / 2]
        for (id, p) in r.positions {
            let s = r.sizes[id] ?? .zero
            xs += [p.x - s.width / 2 - 40, p.x + s.width / 2 + 40]; ys += [p.y - s.height / 2, p.y + s.height / 2]
        }
        let w = xs.max()! - xs.min()! + 40, h = ys.max()! - ys.min()! + 80
        // Only the band above the docked question card and composer counts.
        return (min(size.width / w, free / h), CGPoint(x: (xs.max()! + xs.min()!) / 2, y: (ys.max()! + ys.min()!) / 2))
    }

    /// Two-finger trackpad scroll (or a mouse wheel) pans the map. SwiftUI has no scroll-wheel API outside
    /// ScrollView on macOS 14, so this watches AppKit events. It leaves alone scrolls over real scroll views
    /// (thought bubble), sheets, and anything right of the map (the map is left-aligned at x = 0).
    private func scroll(_ e: NSEvent) -> NSEvent? {
        guard let w = e.window, w === NSApp.mainWindow, w.attachedSheet == nil, let content = w.contentView,
              e.modifierFlags.intersection([.option, .control]).isEmpty else { return e }
        // AppKit counts y from the bottom; SwiftUI's global frame counts from the top.
        let p = CGPoint(x: e.locationInWindow.x - frame.minX, y: content.bounds.height - e.locationInWindow.y - frame.minY)
        guard CGRect(origin: .zero, size: frame.size).contains(p) else { return e }
        var v = content.hitTest(e.locationInWindow)
        while let view = v { if view is NSScrollView { return e }; v = view.superview }
        let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 10   // mouse wheels report lines, trackpads points
        if e.modifierFlags.contains(.command) {
            zoomBy(exp(e.scrollingDeltaY * k * 0.01), at: p, animated: false)   // ⌘-scroll zooms toward the cursor
        } else {
            pan.width += e.scrollingDeltaX * k; pan.height += e.scrollingDeltaY * k
            userMoved = true
        }
        return nil
    }

    /// Zoom by a factor, keeping the map point under `q` (view coordinates; default the centre) where it is.
    private func zoomBy(_ f: CGFloat, at q: CGPoint? = nil, animated: Bool = true) {
        let q = q ?? center
        let z = min(2, max(0.3, zoom * f)), k = z / zoom
        let p = CGSize(width: q.x - center.x + (center.x + pan.width - q.x) * k,
                       height: q.y - center.y + (center.y + pan.height - q.y) * k)
        userMoved = true
        if animated { withAnimation(.spring(response: 0.35)) { zoom = z; pan = p } } else { zoom = z; pan = p }
    }

    /// Text fields (composer, ⌘F, ⌘K) don't show up in `field`, so ask AppKit
    /// whether a field editor is active; if so every key belongs to the text.
    private var editingText: Bool { NSApp.keyWindow?.firstResponder is NSTextView }

    /// Single-key decisions while the canvas (not a text field) has focus.
    private func key(_ press: KeyPress) -> KeyPress.Result {
        guard field.wrappedValue == .canvas, !editingText, press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
        let char = press.characters.lowercased()   // Caps Lock or Shift doesn't change what a key does
        let arrows: [KeyEquivalent: (CGFloat, CGFloat)] = [.leftArrow: (-1, 0), .rightArrow: (1, 0), .upArrow: (0, -1), .downArrow: (0, 1)]
        if let (dx, dy) = arrows[press.key] {
            if let next = TreeLayout.neighbor(of: thinker.selected, dx: dx, dy: dy, in: thinker.layout) { thinker.selected = next }
            return .handled
        }
        if press.key == .return { field.wrappedValue = .composer; return .handled }   // type about the selection, or the idea
        if char == "?" { thinker.showHelp = true; return .handled }
        if char == "/" { thinker.searching = true; return .handled }
        if char == "n" { thinker.nextDecision(); return .handled }
        if thinker.selected == nil, let d = Int(char), (1...4).contains(d),
           let q = thinker.followUp, !q.multi, d <= q.choices.count {
            thinker.choose(q.id, q.shown(shuffle: thinker.shuffleChoices)[d - 1])   // nothing selected: digits answer the follow-up card
            return .handled
        }
        guard let id = thinker.selected, let n = thinker.idea?.node(id) else { return .ignored }
        let can = thinker.idea?.actions(for: id) ?? []
        if press.key == .delete { guard can.contains(.archive) else { return .ignored }; thinker.archive(id); return .handled }
        switch char {
        case "1", "2", "3", "4":
            let i = Int(char)! - 1
            guard can.contains(.choose), !n.multi, i < n.choices.count else { return .ignored }
            thinker.choose(id, n.shown(shuffle: thinker.shuffleChoices)[i])
        case "k": guard can.contains(.affirm) else { return .ignored }; thinker.affirm(id)
        case "f": guard can.contains(.archive) else { return .ignored }; thinker.archive(id)
        case "e": guard thinker.canAct, can.contains(.expand) else { return .ignored }; thinker.expand(id)
        case "a": guard thinker.canAct, can.contains(.act(.alternatives)) else { return .ignored }; thinker.act(id, .alternatives)
        case "c": guard can.contains(.fold) else { return .ignored }; thinker.toggleBranch(id)
        default: return .ignored
        }
        return .handled
    }

    private func dependencyLinks(_ idea: Idea?, _ issues: [Issue]) -> [Link] {
        guard let idea else { return [] }
        let active = Set(issues.map(\.linkID))
        return idea.links.filter { l in
            l.status != .rejected && (active.contains(l.id) || l.from == thinker.selected || l.to == thinker.selected)
        }
    }
}

/// The idea itself, at the centre of the map. Every branch grows from it; clicking it shows the whole map.
struct RootNode: View {
    let title: String
    let thinking: Bool
    var body: some View {
        HStack(spacing: Theme.s) {
            if thinking { ProgressView().controlSize(.small) }
            Text(title).font(.tt(Theme.title, .bold)).tracking(-0.2).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, Theme.m)
        .frame(width: TreeLayout.root.width, height: TreeLayout.root.height)
        // The centre capsule from the welcome screen: frosted, with the accent glow.
        .background(Capsule().fill(.ultraThinMaterial))
        .overlay(Capsule().stroke(Theme.accent.opacity(0.55)))
        .shadow(color: Theme.accent.opacity(0.35), radius: 14)
        .help("Your idea. Click to see the whole map.")
    }
}

/// Live researchers: a dashed ghost per scout, around the idea, with its lens and what it is doing.
struct ScoutLayer: View {
    @EnvironmentObject var thinker: Thinker
    let origin: CGPoint
    let zoom: CGFloat

    var body: some View {
        let scouts = thinker.scouts
        ForEach(Array(scouts.enumerated()), id: \.element.id) { i, s in
            let a = -CGFloat.pi / 2 + CGFloat(i) * 2 * .pi / CGFloat(max(1, scouts.count)) + .pi / 4
            let p = CGPoint(x: origin.x + cos(a) * 470 * zoom, y: origin.y + sin(a) * 290 * zoom)
            VStack(spacing: Theme.xs) {
                if let m = s.model {
                    SeatAvatar(speaker: Speaker(s.lens), model: m, size: 40)
                    Text(s.lens).font(.tt(Theme.body, .semibold))
                } else {
                    HStack(spacing: Theme.xs) {
                        Image(systemName: s.done ? "checkmark.circle.fill" : "binoculars.fill")
                        Text(s.lens).fontWeight(.semibold)
                    }.font(.tt(Theme.body))
                }
                Text(s.status).font(.tt(Theme.small)).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
            }
            .frame(width: 170)
            .padding(Theme.m)
            .background(Circle().fill(Theme.accent.opacity(0.06)).frame(width: 210, height: 210))
            .overlay(Circle().stroke(Theme.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 6])).frame(width: 210, height: 210))
            .modifier(Pulse())
            .opacity(s.done ? 0.5 : 1)
            .position(p)
            .allowsHitTesting(false)
            .transition(.scale(scale: 0.05))
        }
        .animation(.spring, value: scouts)
    }
}

/// The bottom edge of the window: every count lives here once, and so does what Claude is doing right now.
/// Click the right side while a turn runs to see its last steps.
struct StatusBar: View {
    @EnvironmentObject var thinker: Thinker
    @State private var showLog = false
    @State private var showIssues = false

    var body: some View {
        HStack(spacing: Theme.m) {
            if let idea = thinker.idea, thinker.mode == .idea {
                let issues = thinker.issues.filter { $0.kind != .suggestion }
                let total = idea.decidedCount + idea.openCount
                if !idea.visible.isEmpty { Text("\(idea.visible.count) node\(idea.visible.count == 1 ? "" : "s")") }
                if total > 0 { Text("\(idea.decidedCount)/\(total) decided") }
                if !issues.isEmpty || idea.linkAccuracy != nil {
                    Button { showIssues.toggle() } label: {
                        Text(issues.isEmpty ? "Dependencies" : "\(issues.count) to resolve")
                            .foregroundStyle(issues.isEmpty ? Color.secondary : Theme.needs)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showIssues, arrowEdge: .top) { IssuesPopover(idea: idea) { id in thinker.selected = id; showIssues = false } }
                }
                if let c = thinker.combos, c.remaining < c.total {
                    Text("\(c.remaining) combination\(c.remaining == 1 ? "" : "s") possible")
                        .help("Of \(c.total) ways to combine the options, these still fit what you kept and the dependencies")
                }
                if !idea.archived.isEmpty { Text("\(idea.archived.count) set aside") }
            }
            if let n = thinker.notice { Text(n).foregroundStyle(.primary).lineLimit(1).transition(.move(edge: .bottom)) }
            Spacer()
            claude
        }
        .font(.tt(Theme.small).monospacedDigit()).foregroundStyle(.secondary)
        .padding(.horizontal, Theme.l)
        .frame(height: Theme.statusH)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
        .clipped()   // the notice rises from below the bar's edge
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: thinker.notice)
    }

    @ViewBuilder private var claude: some View {
        if thinker.isThinking, let start = thinker.startedAt {
            TimelineView(.periodic(from: start, by: 1)) { ctx in
                let elapsed = Int(ctx.date.timeIntervalSince(start))
                let quiet = Int(ctx.date.timeIntervalSince(thinker.lastEventAt ?? start))
                HStack(spacing: Theme.s) {
                    ProgressView().controlSize(.mini)
                    Button { showLog.toggle() } label: {
                        Text((thinker.isBackground ? "Updating · " : "") + (thinker.status ?? "Asking \(thinker.provider.name)…"))
                            .foregroundStyle(quiet >= 15 ? Theme.needs : .primary).lineLimit(1)
                    }
                    .buttonStyle(.plain).help("Show the last steps")
                    .popover(isPresented: $showLog, arrowEdge: .top) { log(quiet) }
                    Text(String(format: "%d:%02d", elapsed / 60, elapsed % 60))
                    Button { thinker.stop() } label: { Label("Stop", systemImage: "stop.fill").labelStyle(.iconOnly) }.buttonStyle(.borderless).help("Stop")
                }
            }
        } else {
            HStack(spacing: 5) {
                ProviderLogo(provider: thinker.provider).frame(width: 10, height: 10)
                Text("\(thinker.modelName) idle")
            }
        }
    }

    private func log(_ quiet: Int) -> some View {
        VStack(alignment: .leading, spacing: Theme.xs + 2) {
            if !thinker.narration.isEmpty {
                Text("…" + thinker.narration.replacingOccurrences(of: "\n", with: " ")).italic().foregroundStyle(.secondary).lineLimit(3)
            }
            ForEach(Array(thinker.activity.reversed().prefix(6).enumerated()), id: \.offset) { _, a in
                Label(a, systemImage: "checkmark").foregroundStyle(.secondary).lineLimit(1)
            }
            if quiet >= 15 {
                Text("No news for \(quiet) s. \(thinker.provider.name) is still working (long thinking, a slow search, or a busy server).")
                    .foregroundStyle(Theme.needs).fixedSize(horizontal: false, vertical: true)
            }
            if thinker.isBackground {
                Text("Updating from your choices. Keep clicking; anything you ask for takes over.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.tt(Theme.small)).padding(Theme.m).frame(width: 360, alignment: .leading)
    }
}
