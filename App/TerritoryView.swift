import SwiftUI

/// Connections: the idea you're on sits in the middle, your other ideas around it. Pick which ones to bring in and
/// look for what lies between them; switch the middle to another idea from the bar.
struct TerritoryView: View {
    @EnvironmentObject var thinker: Thinker
    let size: CGSize
    @State private var picked: Set<UUID> = []
    @State private var centerID: UUID?
    @State private var focus: Bridge?

    private var center: Idea? {
        thinker.ideas.first { $0.id == (centerID ?? thinker.idea?.id) } ?? thinker.ideas.first
    }

    var body: some View {
        let others = thinker.ideas.filter { $0.id != center?.id }
        let pos = placements(others)
        // Only what touches the idea in the middle.
        let bridges = thinker.territory.bridges.filter { b in !b.dismissed && center.map { b.ideas.contains($0.id) } ?? false }
        ZStack {
            if others.isEmpty {
                VStack(spacing: Theme.s) {
                    Image(systemName: "point.3.connected.trianglepath.dotted").font(.tt(Theme.display)).foregroundStyle(.secondary)
                    Text("Connections needs a second idea.").font(.tt(Theme.title, .semibold))
                    Text("Start another with ⌘N, then come back to find what lies between them.").font(.tt(Theme.body)).foregroundStyle(.secondary)
                }
                .offset(y: 150)
            }
            ForEach(bridges) { b in
                let p = bridgePoint(b, pos, bridges)
                ForEach(b.ideas, id: \.self) { id in
                    if let q = pos[id] {
                        EdgeShape(from: q, to: p, bow: 0.08)
                            .stroke(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 1.2, dash: [5, 5]))
                    }
                }
            }
            // Spokes from the middle to the ideas you picked.
            if let c = center, let cp = pos[c.id] {
                ForEach(others.filter { picked.contains($0.id) }) { o in
                    if let op = pos[o.id] { EdgeShape(from: cp, to: op, bow: 0.04).stroke(Theme.accent.opacity(0.45), lineWidth: 1.5) }
                }
            }
            ForEach(others) { idea in
                if let p = pos[idea.id] { cluster(idea).position(p) }
            }
            if let c = center, let p = pos[c.id] { middle(c).position(p) }
            ForEach(bridges) { b in
                bridgeNode(b).position(bridgePoint(b, pos, bridges))
            }
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .bottom) { actionBar(others) }
        .overlay(alignment: .trailing) { if let b = focus { inspector(b).padding(.trailing, 16).padding(.vertical, 54) } }
        .animation(.spring, value: bridges)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: center?.id)
        .onChange(of: center?.id) { _, _ in picked = defaultPick(others); focus = nil }
        .onAppear { picked = defaultPick(others) }
    }

    /// With one other idea there's nothing to choose: it's picked.
    private func defaultPick(_ others: [Idea]) -> Set<UUID> { others.count == 1 ? [others[0].id] : [] }

    private func placements(_ others: [Idea]) -> [UUID: CGPoint] {
        let c = CGPoint(x: (size.width - (focus == nil ? 0 : 380)) / 2, y: size.height / 2 - 30)
        let rx = min(560, size.width / 2 - 130), ry = min(250, size.height / 2 - 140)
        var out: [UUID: CGPoint] = [:]
        if let m = center { out[m.id] = c }
        for (i, idea) in others.enumerated() {
            let a = CGFloat.pi + CGFloat(i) * 2 * .pi / CGFloat(max(2, others.count))   // one other idea sits to the left
            out[idea.id] = CGPoint(x: c.x + cos(a) * rx, y: c.y + sin(a) * ry)
        }
        return out
    }

    /// A bridge sits out from the middle, toward the other ideas it involves, clear of the centre card; several
    /// toward the same ideas fan out side by side.
    private func bridgePoint(_ b: Bridge, _ pos: [UUID: CGPoint], _ all: [Bridge]) -> CGPoint {
        guard let c = center.flatMap({ pos[$0.id] }) else { return .zero }
        let pts = b.ideas.filter { $0 != center?.id }.compactMap { pos[$0] }
        var d = pts.isEmpty ? CGVector(dx: 0, dy: 1)
            : CGVector(dx: pts.map(\.x).reduce(0, +) / CGFloat(pts.count) - c.x, dy: pts.map(\.y).reduce(0, +) / CGFloat(pts.count) - c.y)
        let len = hypot(d.dx, d.dy)
        d = len < 40 ? CGVector(dx: 0, dy: 1) : CGVector(dx: d.dx / len, dy: d.dy / len)   // ideas all round: below the middle
        let same = all.filter { Set($0.ideas) == Set(b.ideas) }
        let k = CGFloat(same.firstIndex { $0.id == b.id } ?? 0) - CGFloat(same.count - 1) / 2
        let reach: CGFloat = abs(d.dy) > abs(d.dx) ? 150 : 270   // past the card's half-height or half-width
        let drop: CGFloat = reach == 270 && len < 500 ? 130 : 0   // no room between the two cards: sit below the gap
        return CGPoint(x: c.x + d.dx * reach - d.dy * k * 240, y: c.y + d.dy * reach + d.dx * k * 90 + drop)
    }

    /// The idea you're on: bigger, lit, and one click back into its map.
    private func middle(_ idea: Idea) -> some View {
        VStack(alignment: .leading, spacing: Theme.s) {
            Text("This idea").font(.tt(Theme.small, .semibold)).foregroundStyle(Theme.accent)
            Text(idea.name).font(.tt(Theme.heading, .bold)).tracking(Theme.tracking / 2).lineLimit(2)
            if let p = thinker.territory.profiles[idea.id] { Text(p.purpose).font(.tt(Theme.small)).foregroundStyle(.secondary).lineLimit(2) }
            ForEach(idea.kept.prefix(4)) { n in
                HStack(spacing: Theme.xs) { Glyph(node: n); Text(n.name).font(.tt(Theme.small)).lineLimit(1) }
            }
            HStack {
                Text("\(idea.decidedCount) decided · \(idea.openCount) open").font(.tt(Theme.small)).foregroundStyle(.secondary)
                Spacer()
                Button("Open map") { thinker.open(idea.id) }.buttonStyle(.glow)
            }
        }
        .padding(Theme.l).frame(width: 290)
        .card(Theme.rPanel)
        .overlay(RoundedRectangle(cornerRadius: Theme.rPanel).stroke(Theme.accent.opacity(0.7), lineWidth: 1.5))
        .shadow(color: Theme.accent.opacity(0.35), radius: 24)
    }

    private func toggle(_ id: UUID) { if picked.contains(id) { picked.remove(id) } else { picked.insert(id) } }

    private func cluster(_ idea: Idea) -> some View {
        let on = picked.contains(idea.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Text(idea.name).font(.tt(Theme.body, .semibold)).lineLimit(2)
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Theme.accent : .secondary)
            }
            if let p = thinker.territory.profiles[idea.id] { Text(p.purpose).font(.tt(Theme.small)).foregroundStyle(.secondary).lineLimit(2) }
            Text("\(idea.decidedCount) decided · \(idea.openCount) open").font(.tt(Theme.small)).foregroundStyle(.secondary)
        }
        .padding(Theme.m).frame(width: 210)
        .card(Theme.rCard)
        .overlay(RoundedRectangle(cornerRadius: Theme.rCard).stroke(on ? Theme.accent : .clear, lineWidth: 1.5))
        .scaleEffect(on ? 1 : 0.94)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: on)
        .contentShape(Rectangle())
        .onTapGesture { toggle(idea.id) }
        .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { toggle(idea.id) }
        .contextMenu { Button("Put in the middle") { centerID = idea.id } ; Button("Open map") { thinker.open(idea.id) } }
        .help("Click to bring it into the search. Right-click to put it in the middle.")
    }

    /// Unfilled and dashed on purpose: a bridge is a hypothesis until the person spins it out.
    private func bridgeNode(_ b: Bridge) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(b.question).font(.tt(Theme.body, .medium)).lineLimit(3)
            HStack(spacing: 6) {
                Text(b.template.label).font(.tt(Theme.small, .semibold)).foregroundStyle(.secondary)
                Text(b.status.label).font(.tt(Theme.small, .semibold))
                    .foregroundStyle(b.status == .survived ? Theme.done : b.status == .priorArt ? Theme.needs : .secondary)
                if b.spunOut != nil { Image(systemName: "arrow.up.right.circle.fill").font(.tt(Theme.small)).foregroundStyle(Theme.accent) }
            }
        }
        .padding(Theme.s + 2).frame(width: 230, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.rCard).fill(Theme.bg))
        .overlay(RoundedRectangle(cornerRadius: Theme.rCard).stroke(Color.white.opacity(focus?.id == b.id ? 0.8 : 0.45), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
        .onTapGesture { focus = focus?.id == b.id ? nil : b }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityAction { focus = focus?.id == b.id ? nil : b }
    }

    private func inspector(_ b: Bridge) -> some View {
        let titles = Dictionary(uniqueKeysWithValues: thinker.ideas.map { ($0.id, $0.title) })
        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.m) {
                HStack { Text("Between ideas").font(.tt(Theme.small, .semibold)).foregroundStyle(.secondary); Spacer()
                    Button { focus = nil } label: { Label("Close", systemImage: "xmark").labelStyle(.iconOnly) }.buttonStyle(.plain).foregroundStyle(.secondary) }
                Text(b.question).font(.tt(Theme.title, .semibold)).textSelection(.enabled)
                Text("\(b.template.label) · \(b.status.label)").font(.tt(Theme.small)).foregroundStyle(.secondary)
                section("Built from") {
                    ForEach(b.sources, id: \.self) { s in
                        Text("• \(s.title)  — \(titles[s.idea] ?? "idea")").font(.tt(Theme.body))
                    }
                }
                section("Why it might work") { Text(b.whyItMightWork).font(.tt(Theme.body)) }
                section("Why it might be wrong") { Text(b.whyItMightBeWrong).font(.tt(Theme.body)) }
                if !b.counterexample.isEmpty { section("Counterexample tried") { Text(b.counterexample).font(.tt(Theme.body)) } }
                section("Prior art") {
                    if b.priorArt.isEmpty { Text("None found.").font(.tt(Theme.body)).foregroundStyle(.secondary) }
                    ForEach(b.priorArt, id: \.self) { a in
                        // The model wrote these: only web addresses become links.
                        if let u = URL(string: a.url), ["http", "https"].contains(u.scheme?.lowercased()) {
                            SwiftUI.Link(a.title, destination: u).font(.tt(Theme.body))
                        } else { Text(a.title).font(.tt(Theme.body)) }
                    }
                }
                HStack {
                    Button("Explore as new idea") { thinker.spinOut(b); focus = nil }.buttonStyle(.glow)
                        .disabled(thinker.isThinking || b.spunOut != nil)
                    Button("Dismiss") { thinker.dismiss(b); focus = nil }
                }.controlSize(.small)
            }.padding(Theme.l)
        }
        .frame(width: 340)
        .card(Theme.rPanel)
        .floating()
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.tt(Theme.small, .semibold)).foregroundStyle(.secondary)
            c()
        }
    }

    private func actionBar(_ others: [Idea]) -> some View {
        HStack(spacing: 12) {
            if thinker.isThinking {
                ProgressView().controlSize(.small)
                Text(thinker.status ?? "Looking…").font(.tt(Theme.body)).foregroundStyle(.secondary)
                Button("Stop", action: thinker.stop)
            } else if let c = center {
                Menu {
                    ForEach(thinker.ideas) { i in
                        Button { centerID = i.id } label: { if i.id == c.id { Label(i.name, systemImage: "checkmark") } else { Text(i.name) } }
                    }
                } label: {
                    HStack(spacing: 4) { Image(systemName: "scope"); Text(c.name.clipped(28)) }
                }
                .menuStyle(.borderlessButton).fixedSize().help("Which idea sits in the middle")
                Rectangle().fill(Theme.stroke).frame(width: 1, height: 18)
                Text(picked.isEmpty ? "Pick ideas to connect with it" : "With \(picked.count) idea\(picked.count == 1 ? "" : "s")")
                    .foregroundStyle(.secondary)
                Button { thinker.findBridges(between: [c.id] + Array(picked)) } label: {
                    Label("Find what's between", systemImage: "point.3.connected.trianglepath.dotted")
                }
                .buttonStyle(.glow).disabled(picked.isEmpty)
                Button { thinker.combine([c.id] + others.filter { picked.contains($0.id) }.map(\.id)) } label: {
                    Label("Combine", systemImage: "arrow.triangle.merge")
                }
                .buttonStyle(.plain).disabled(picked.isEmpty)
                .help("A new map with these ideas' branches; the AI links where they meet. The originals stay.")
            }
        }
        .font(.tt(Theme.body, .medium))
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Capsule().fill(.ultraThinMaterial)).overlay(Capsule().stroke(Theme.stroke))
        .padding(.bottom, Theme.xl)
    }
}
