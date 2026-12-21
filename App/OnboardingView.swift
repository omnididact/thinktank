import AppKit
import SwiftUI

/// First launch, and Help ▸ Set Up AI…: welcome, choose a mind, and go. Every provider is a pill that already knows
/// whether it's installed and signed in; tapping one that isn't shows exactly how to get it there.
struct OnboardingView: View {
    enum Step: Int { case welcome, mind, ready }
    @EnvironmentObject var thinker: Thinker
    @State var step: Step
    @State private var forward = true
    let done: () -> Void

    var body: some View {
        ZStack {
            Aurora().ignoresSafeArea()
            Group {
                switch step {
                case .welcome: Welcome { go(.mind) }
                case .mind: MindStep(back: { go(.welcome) }, next: { go(.ready) })
                case .ready: ReadyStep(back: { go(.mind) }, start: done)
                }
            }
            // Steps push sideways like pages; no crossfade.
            .transition(.asymmetric(insertion: .move(edge: forward ? .trailing : .leading),
                                    removal: .move(edge: forward ? .leading : .trailing)))
            .id(step)
            VStack {
                Spacer()
                StepDots(step: step.rawValue, count: 3).padding(.bottom, Theme.xl)
            }
        }
        .task { await thinker.scanProviders() }
    }

    private func go(_ s: Step) { forward = s.rawValue > step.rawValue; withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { step = s } }
}

// MARK: Welcome

private struct Welcome: View {
    let next: () -> Void
    var body: some View {
        VStack(spacing: 36) {
            BloomMap().frame(width: 620, height: 300)
            VStack(spacing: Theme.m) {
                Text("Think it through.").font(.system(size: 46, weight: .bold, design: .default)).tracking(-0.8)
                Text("Type an idea. The questions, options, risks and terms around it grow into a map,\nand you decide, one click at a time, until it's complete.")
                    .font(.tt(Theme.title)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(4)
            }
            BigButton("Get started", systemImage: "arrow.right", action: next).keyboardShortcut(.defaultAction)
        }
        .padding(.bottom, 40)
    }
}

/// The app's own picture: an idea, and its map blooming out of it.
private struct BloomMap: View {
    @State private var shown = false
    private let nodes: [(String, String, CGPoint, Color?)] = [
        ("circle", "Who is it for?", CGPoint(x: -215, y: -105), nil),
        ("diamond", "Start offline-first", CGPoint(x: -240, y: -10), Theme.done),
        ("square", "Under 60 px tall", CGPoint(x: -205, y: 85), nil),
        ("triangle", "Scope creep", CGPoint(x: 215, y: -105), Theme.needs),
        ("hexagon", "What's a draft?", CGPoint(x: 240, y: -10), nil),
        ("seal", "Like a notes app", CGPoint(x: 205, y: 85), nil),
    ]

    var body: some View {
        ZStack {
            ForEach(Array(nodes.enumerated()), id: \.offset) { i, n in
                BloomEdge(to: n.2).trim(from: 0, to: shown ? 1 : 0)
                    .stroke(LinearGradient(colors: [Theme.accent.opacity(0.7), .white.opacity(0.15)], startPoint: .center, endPoint: n.2.x < 0 ? .leading : .trailing),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .animation(.easeOut(duration: 0.7).delay(0.25 + Double(i) * 0.09), value: shown)
            }
            ForEach(Array(nodes.enumerated()), id: \.offset) { i, n in
                HStack(spacing: 7) {
                    Image(systemName: n.0 + (n.3 == Theme.done ? ".fill" : "")).font(.system(size: 10, weight: .bold))
                        .foregroundStyle(n.3 ?? .secondary)
                    Text(n.1).font(.tt(Theme.body, .medium))
                }
                .padding(.horizontal, 12).frame(height: 30)
                .background(Capsule().fill(.ultraThinMaterial))
                .overlay(Capsule().stroke(.white.opacity(0.1)))
                .offset(x: shown ? n.2.x : 0, y: shown ? n.2.y : 0)
                .scaleEffect(shown ? 1 : 0.4).opacity(shown ? 1 : 0)
                .animation(.spring(response: 0.7, dampingFraction: 0.72).delay(0.45 + Double(i) * 0.09), value: shown)
            }
            Text("A chat composer")
                .font(.tt(Theme.title, .semibold))
                .padding(.horizontal, 20).frame(height: 44)
                .background(Capsule().fill(Theme.raised))
                .overlay(Capsule().stroke(LinearGradient(colors: [Theme.accent, .purple.opacity(0.6)], startPoint: .leading, endPoint: .trailing), lineWidth: 1.5))
                .shadow(color: Theme.accent.opacity(0.45), radius: 24)
                .scaleEffect(shown ? 1 : 0.85).opacity(shown ? 1 : 0)
                .animation(.spring(response: 0.6, dampingFraction: 0.7), value: shown)
        }
        .onAppear { shown = true }
    }
}

private struct BloomEdge: Shape {
    let to: CGPoint
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let start = CGPoint(x: c.x + (to.x < 0 ? -70 : 70), y: c.y)
        let end = CGPoint(x: c.x + to.x + (to.x < 0 ? 60 : -60), y: c.y + to.y)
        var p = Path()
        p.move(to: start)
        p.addCurve(to: end, control1: CGPoint(x: (start.x + end.x) / 2, y: start.y), control2: CGPoint(x: (start.x + end.x) / 2, y: end.y))
        return p
    }
}

// MARK: Choose a mind

private struct MindStep: View {
    @EnvironmentObject var thinker: Thinker
    let back: () -> Void
    let next: () -> Void
    @State private var focus: Provider?
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: Theme.s) {
                Text("Choose a mind").font(.system(size: 38, weight: .bold)).tracking(-0.6)
                Text("Thinktank runs the AI tools already on your Mac. Pick one; switch any time from the text box.")
                    .font(.tt(Theme.title)).foregroundStyle(.secondary)
            }
            pills
            detail.frame(width: 640)
            HStack {
                Button("Back", action: back).buttonStyle(.plain).foregroundStyle(.secondary)
                Spacer()
                BigButton(thinker.readyProviders.isEmpty ? "Skip for now" : "Continue", systemImage: "arrow.right", action: next)
                    .keyboardShortcut(.defaultAction)
            }
            .frame(width: 640)
        }
        .padding(.bottom, 40)
        .task {
            // Notice a provider the person installs, signs in to or starts while this is open.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                await thinker.scanProviders()
            }
        }
        .onChange(of: thinker.scanned) { if $1 { appeared = true } }
        .onAppear { if thinker.scanned { appeared = true } }
    }

    private var current: Provider { focus ?? thinker.provider }

    private var pills: some View {
        let rows = [Array(Provider.allCases.prefix(3)), Array(Provider.allCases.suffix(3))]
        return VStack(spacing: Theme.m) {
            ForEach(0..<2, id: \.self) { r in
                HStack(spacing: Theme.m) {
                    ForEach(Array(rows[r].enumerated()), id: \.element) { i, p in
                        let status = thinker.providers.first { $0.provider == p }
                        ProviderPill(provider: p, status: status, selected: thinker.provider == p && status?.state == .ready,
                                     focused: current == p) { tap(p, status) }
                            .opacity(appeared ? 1 : 0).offset(y: appeared ? 0 : 10)
                            .animation(.spring(response: 0.55, dampingFraction: 0.8).delay(Double(r * 3 + i) * 0.06), value: appeared)
                    }
                }
            }
        }
    }

    private func tap(_ p: Provider, _ s: ProviderStatus?) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            focus = p
            if s?.state == .ready, thinker.provider != p, let m = s?.models.first { thinker.model = m.id }
        }
    }

    @ViewBuilder private var detail: some View {
        let s = thinker.providers.first { $0.provider == current }
        VStack(alignment: .leading, spacing: Theme.m) {
            HStack(spacing: Theme.s) {
                ProviderLogo(provider: current, lit: s?.state == .ready).frame(width: 18, height: 18)
                Text(current.name).font(.tt(Theme.title, .semibold))
                Text(current.blurb).font(.tt(Theme.body)).foregroundStyle(.secondary).lineLimit(1)
            }
            switch s?.state {
            case nil: HStack { ProgressView().controlSize(.small); Text("Looking…").foregroundStyle(.secondary) }
            case .ready?: ModelPicker(status: s!)
            case .missing?:
                if let cmd = current.installCommand {
                    CommandBox(caption: "Install it in Terminal:", command: cmd)
                }
                HStack(spacing: Theme.s) {
                    Button("Open \(current.website.host ?? "website")") { NSWorkspace.shared.open(current.website) }
                    if current.installCommand != nil { Button("Open Terminal") { openTerminal() } }
                    Spacer()
                    Text("Thinktank notices as soon as it's there.").font(.tt(Theme.small)).foregroundStyle(.secondary)
                }.controlSize(.small)
            case .signedOut?:
                if let cmd = current.signInCommand {
                    CommandBox(caption: current == .gemini ? "Run it once in Terminal and sign in with Google:" : "Sign in from Terminal:", command: cmd)
                }
                HStack { Button("Open Terminal") { openTerminal() }; Spacer() }.controlSize(.small)
            case .notRunning?:
                LocalStart(provider: current)
            }
        }
        .padding(Theme.l + 2)
        .background(RoundedRectangle(cornerRadius: 18).fill(.ultraThinMaterial))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.09)))
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: current)
    }

    private func openTerminal() { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")) }
}

/// One provider: its mark and what's needed next. Lit when ready, ringed when it's the one in use.
private struct ProviderPill: View {
    let provider: Provider
    let status: ProviderStatus?
    let selected: Bool
    let focused: Bool
    let tap: () -> Void
    @State private var hover = false

    private var label: (String, String?, Color) {
        switch status?.state {
        case nil: return (provider.name, nil, .secondary)
        case .ready?: return (provider.name, "checkmark.circle.fill", Theme.done)
        case .missing?: return ("Install \(provider.name)", "arrow.down.circle", .secondary)
        case .signedOut?: return ("Sign in to \(provider.name)", "key.fill", Theme.needs)
        case .notRunning?:
            let empty = provider == .ollama && status?.models.isEmpty == true
            return (empty ? "Get a model" : "Start \(provider.name)", "play.circle", Theme.needs)
        }
    }

    var body: some View {
        let (text, icon, color) = label
        let ready = status?.state == .ready
        Button(action: tap) {
            HStack(spacing: 10) {
                ProviderLogo(provider: provider, lit: ready).frame(width: 20, height: 20)
                Text(text).font(.tt(Theme.title, .semibold)).foregroundStyle(ready || hover ? .primary : .secondary)
                    .lineLimit(1).minimumScaleFactor(0.85)
                if let icon { Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(color) }
                if status == nil { ProgressView().controlSize(.mini) }
            }
            .padding(.horizontal, 18).frame(width: 238, height: 50)
            .background(Capsule().fill(selected ? AnyShapeStyle(Theme.accent.opacity(0.16)) : AnyShapeStyle(.ultraThinMaterial)))
            .overlay(Capsule().stroke(selected ? Theme.accent : focused ? .white.opacity(0.32) : .white.opacity(hover ? 0.2 : 0.09),
                                      lineWidth: selected ? 1.6 : 1))
            .shadow(color: selected ? Theme.accent.opacity(0.5) : .clear, radius: 18)
            .opacity(ready || status == nil ? 1 : hover || focused ? 0.95 : 0.72)
            .scaleEffect(hover ? 1.025 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .help(provider.blurb)
    }
}

/// The provider's mark: neutral until it's ready, then its own color.
struct ProviderLogo: View {
    let provider: Provider
    var lit = true
    var body: some View {
        Image(provider.logo).resizable().renderingMode(.template).aspectRatio(contentMode: .fit)
            .accessibilityLabel(provider.name)
            .foregroundStyle(lit ? Color(hex: provider.tint) : Color.secondary)
    }
}

/// Model chips and the effort levels that model accepts.
private struct ModelPicker: View {
    @EnvironmentObject var thinker: Thinker
    let status: ProviderStatus

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.m) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.s) {
                    ForEach(status.models.prefix(12)) { m in
                        let on = thinker.model == m.id
                        Button { withAnimation(.spring(response: 0.35)) { thinker.model = m.id } } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(m.name).font(.tt(Theme.body, on ? .semibold : .medium)).lineLimit(1)
                                if let sub = subtitle(m) { Text(sub.0).font(.tt(10)).foregroundStyle(sub.1) }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 10).fill(on ? Theme.accentFill : Theme.fill))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Theme.accent : .clear, lineWidth: 1.2))
                        }.buttonStyle(.plain)
                    }
                }
            }
            if thinker.provider == status.provider, !thinker.efforts.isEmpty {
                HStack(spacing: Theme.m) {
                    Text("Effort").font(.tt(Theme.small, .semibold)).foregroundStyle(.secondary)
                    Picker("", selection: $thinker.effort) {
                        ForEach(thinker.efforts, id: \.self) { Text($0).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 360)
                    Spacer()
                }
            }
            if !status.provider.hasScouts {
                Text(status.provider.enforcesSchema ? "No Deep mode scouts with \(status.provider.name); everything else works."
                     : "No Deep mode scouts. \(status.provider.name) can't be held to the map's format, so an answer occasionally needs a retry.")
                    .font(.tt(Theme.small)).foregroundStyle(.secondary)
            }
        }
    }

    private func subtitle(_ m: ModelOption) -> (String, Color)? {
        guard m.provider.isLocal else { return nil }
        let size = m.bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        switch LocalModel(provider: .ollama, name: m.name, bytes: m.bytes).fit() {
        case .good: return ("\(size ?? "") · fits", Theme.done)
        case .tight: return ("\(size ?? "") · tight", Theme.needs)
        case .tooLarge: return ("\(size ?? "") · too large", Theme.conflict)
        case .unknown: return size.map { ($0, .secondary) }
        }
    }
}

/// A local server that's installed but not ready: start it, or (Ollama, running and empty) fetch the recommended model.
private struct LocalStart: View {
    @EnvironmentObject var thinker: Thinker
    let provider: Provider
    @State private var pulling: (status: String, fraction: Double?)?
    @State private var failure: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        let rec = LocalModels.recommended
        VStack(alignment: .leading, spacing: Theme.s) {
            if provider == .ollama && thinker.local.ollamaRunning {
                Text("Ollama is running with no models. Recommended for this Mac: \(rec.label), \(rec.size).")
                    .foregroundStyle(.secondary)
                if let p = pulling {
                    ProgressView(value: p.fraction ?? 0) { Text(p.status.capitalized).font(.tt(Theme.small)) }.tint(Theme.accent)
                    Button("Cancel") { task?.cancel() }.controlSize(.small)
                } else {
                    Button("Download \(rec.label)") { download(rec.name) }.buttonStyle(.borderedProminent).controlSize(.small)
                }
                if let f = failure { Text(f).font(.tt(Theme.small)).foregroundStyle(Theme.conflict) }
            } else if provider == .ollama {
                Text("Ollama is installed but not running.").foregroundStyle(.secondary)
                Button("Open Ollama") { open("Ollama") }.controlSize(.small)
            } else {
                Text("Open LM Studio, load a model, and turn on its local server (Developer tab).").foregroundStyle(.secondary)
                Button("Open LM Studio") { open("LM Studio") }.controlSize(.small)
            }
        }
        .font(.tt(Theme.body))
    }

    private func open(_ app: String) { NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/\(app).app")) }

    private func download(_ name: String) {
        failure = nil; pulling = ("Starting", nil)
        task = Task {
            do {
                try await LocalModels.pull(name) { s, f in Task { @MainActor in pulling = (s, f ?? pulling?.fraction) } }
                await thinker.scanProviders()
                if let m = thinker.providers.first(where: { $0.provider == .ollama })?.models.first(where: { $0.slug.hasPrefix(name) }) { thinker.model = m.id }
            } catch {
                if !Task.isCancelled { failure = "The download didn't finish: \(error.localizedDescription) Try again; it picks up where it stopped." }
            }
            pulling = nil
        }
    }
}

private struct CommandBox: View {
    let caption: String
    let command: String
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(caption).font(.tt(Theme.small)).foregroundStyle(.secondary)
            HStack {
                Text(command).font(.system(size: 13, design: .monospaced)).textSelection(.enabled).lineLimit(1)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(command, forType: .string)
                    withAnimation { copied = true }
                } label: { Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .buttonStyle(.borderless).font(.tt(Theme.small, .medium))
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.35)))
        }
    }
}

// MARK: Ready

private struct ReadyStep: View {
    @EnvironmentObject var thinker: Thinker
    let back: () -> Void
    let start: () -> Void
    private let tips: [(String, String, String)] = [
        ("text.cursor", "Type an idea", "Press Return. A map of questions, options and risks grows around it."),
        ("hand.tap", "Decide", "One decision at a time at the bottom: click, press 1–4, or type. ⌘Z undoes anything."),
        ("checkmark.seal", "Finish", "Finished branches fold. When nothing is open, save it as a version."),
    ]

    var body: some View {
        let ready = thinker.providers.first { $0.provider == thinker.provider }?.state == .ready
        VStack(spacing: 30) {
            ZStack {
                Circle().fill(Theme.accent.opacity(0.18)).frame(width: 96, height: 96).blur(radius: 18)
                ProviderLogo(provider: thinker.provider, lit: ready).frame(width: 44, height: 44)
            }
            VStack(spacing: Theme.s) {
                Text(ready ? "You're set." : "Almost there.").font(.system(size: 38, weight: .bold)).tracking(-0.6)
                Text(ready ? "\(thinker.provider.name) · \(thinker.modelName)" + (thinker.efforts.contains(thinker.effort) ? " · \(thinker.effort) effort" : "")
                     : "Set up an AI provider to start. You can do it any time from Help ▸ Set Up AI.")
                    .font(.tt(Theme.title)).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: Theme.m) {
                ForEach(tips, id: \.1) { t in
                    VStack(alignment: .leading, spacing: Theme.s) {
                        Image(systemName: t.0).font(.system(size: 18, weight: .medium)).foregroundStyle(Theme.accent)
                        Text(t.1).font(.tt(Theme.title, .semibold))
                        Text(t.2).font(.tt(Theme.body)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(Theme.l).frame(width: 200, height: 150, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 16).fill(.ultraThinMaterial))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.08)))
                }
            }
            HStack(spacing: Theme.xl) {
                Button("Back", action: back).buttonStyle(.plain).foregroundStyle(.secondary)
                BigButton("Start thinking", systemImage: "sparkles", action: start).keyboardShortcut(.defaultAction)
            }
        }
        .padding(.bottom, 40)
    }
}

// MARK: Pieces

struct BigButton: View {
    let title: String
    let systemImage: String
    var tint: Color = Theme.accent
    var ink: Color = .white
    let action: () -> Void
    @State private var hover = false
    init(_ title: String, systemImage: String, tint: Color = Theme.accent, ink: Color = .white, action: @escaping () -> Void) {
        self.title = title; self.systemImage = systemImage; self.tint = tint; self.ink = ink; self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.s) { Text(title); Image(systemName: systemImage) }
                .font(.tt(Theme.title, .semibold)).foregroundStyle(ink)
                .padding(.horizontal, 26).frame(height: 46)
                .background(Capsule().fill(tint.gradient))
                .shadow(color: tint.opacity(hover ? 0.6 : 0.35), radius: hover ? 22 : 14, y: 4)
                .scaleEffect(hover ? 1.03 : 1)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
}

private struct StepDots: View {
    let step: Int, count: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule().fill(i == step ? Color.white.opacity(0.85) : Color.white.opacity(0.2))
                    .frame(width: i == step ? 18 : 6, height: 6)
            }
        }
        .animation(.spring(response: 0.4), value: step)
        .accessibilityElement(children: .ignore).accessibilityLabel("Step \(step + 1) of \(count)")
    }
}

/// Slow light drifting behind the onboarding and thank-you screens.
struct Aurora: View {
    var colors: [Color] = [Theme.accent, Color(hex: "8E75B2"), Color(hex: "D97757")]
    var intensity = 0.32
    /// Off behind the working map: the same light, held still, so the map never repaints for it.
    var drifts = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let drifts = drifts && !reduceMotion
        TimelineView(.animation(minimumInterval: drifts ? 1 / 30 : 3600, paused: !drifts)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            GeometryReader { g in
                ZStack {
                    Theme.bg
                    ForEach(colors.indices, id: \.self) { i in
                        let phase = t / (14 + Double(i) * 5) + Double(i) * 2.1
                        Circle().fill(colors[i].opacity(intensity))
                            .frame(width: g.size.width * 0.55, height: g.size.width * 0.55)
                            .position(x: g.size.width * (0.5 + 0.32 * cos(phase)), y: g.size.height * (0.45 + 0.28 * sin(phase * 1.3)))
                            .blur(radius: 110)
                    }
                    // A faint vignette keeps the edges calm and the type crisp.
                    RadialGradient(colors: [.clear, Theme.bg.opacity(0.85)], center: .center, startRadius: 200, endRadius: max(g.size.width, g.size.height) * 0.75)
                }
            }
        }
    }
}

extension Color {
    init(hex: String) {
        let v = UInt64(hex, radix: 16) ?? 0xFFFFFF
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
