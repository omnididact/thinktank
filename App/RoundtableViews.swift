import SwiftUI

/// A seat's face: its specialty as a symbol on a colour of its own, and the provider playing it as a badge.
struct SeatAvatar: View {
    let role: String
    let model: String
    var size: CGFloat = 28

    var body: some View {
        let provider = Provider.parse(model).provider
        ZStack(alignment: .bottomTrailing) {
            Circle().fill(LinearGradient(colors: [hue, hue.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().stroke(.white.opacity(0.18)))
                .overlay(Image(systemName: Self.symbol(role)).font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(.white))
                .frame(width: size, height: size)
            if role != "Chair" {
                ProviderLogo(provider: provider)
                    .frame(width: size * 0.36, height: size * 0.36).padding(size * 0.06)
                    .background(Circle().fill(Theme.bg)).overlay(Circle().stroke(.white.opacity(0.15)))
                    .offset(x: size * 0.08, y: size * 0.08)
            }
        }
        .help("\(role)\(role == "Chair" ? "" : ", played by \(provider.name)")")
    }

    /// A stable colour per specialty, so the same seat looks the same in every round.
    private var hue: Color {
        if role == "Chair" { return Theme.accent }
        var h: UInt64 = 0xcbf29ce484222325
        for b in role.lowercased().utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return Color(hue: Double(h % 360) / 360, saturation: 0.55, brightness: 0.75)
    }

    /// What the seat brings, read off its specialty's name.
    static func symbol(_ role: String) -> String {
        let r = role.lowercased()
        let map: [([String], String)] = [
            (["chair"], "scalemass.fill"),
            (["skeptic", "critic", "devil"], "exclamationmark.bubble.fill"),
            (["ux", "user", "customer", "research"], "person.fill"),
            (["ui", "design", "visual", "brand"], "paintbrush.pointed.fill"),
            (["build", "engineer", "developer", "backend", "frontend", "architect", "code"], "hammer.fill"),
            (["data", "analyt", "metric"], "chart.bar.fill"),
            (["security", "privacy", "safety"], "lock.fill"),
            (["market", "business", "growth", "sales", "finance", "cost"], "briefcase.fill"),
            (["legal", "law", "policy", "compliance"], "building.columns.fill"),
            (["access"], "figure.wave"),
            (["writ", "content", "copy", "story"], "text.quote"),
            (["science", "physic", "bio", "chem"], "atom"),
            (["teach", "educat", "learn"], "graduationcap.fill"),
            (["wild", "analogy", "creative"], "sparkles"),
        ]
        return map.first { $0.0.contains { r.contains($0) } }?.1 ?? "person.crop.circle.fill"
    }
}

/// The roundtable as a group chat, live: each line appears as its seat starts typing and grows word by word; replies
/// point at who they answer; your own lines sit on the right. The chair's verdict hands the round back to you.
struct TableTranscript: View {
    @EnvironmentObject var thinker: Thinker

    var body: some View {
        let messages = (thinker.idea?.table ?? []) + thinker.liveTable
        let rounds = Array(Set(messages.map(\.round))).sorted()
        let cast = Roundtable.personas(thinker.seats.map(\.role))
        let speaking = Set(thinker.liveTable.filter { thinker.liveTyping.contains($0.id) }.map(\.role))
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.m) {
                    if messages.isEmpty && !thinker.tableLive {
                        Text("Pick Roundtable under the text box and send. The table talks it through here as it happens: one speaks at a time and answers the others, then the chair hands it back to you.")
                            .font(.tt(Theme.small)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(rounds, id: \.self) { r in
                        Text("Round \(r)").font(.tt(Theme.small, .semibold)).foregroundStyle(.secondary)
                        ForEach(messages.filter { $0.round == r }) { m in
                            Bubble(message: m, modelName: name(m.model), typing: thinker.liveTyping.contains(m.id))
                        }
                    }
                    if thinker.tableLive {
                        // Seats still thinking before their first word.
                        ForEach(thinker.scouts.filter { s in
                            // Dots until its first word, only for whoever has the floor.
                            let said = thinker.liveTable.filter { $0.role == s.lens }.count
                            return !s.done && s.status != "Waiting" && s.model != nil && !speaking.contains(s.lens) && (said == 0 || (said == 1 && s.status.hasPrefix("Replying")))
                        }) { s in
                            Waiting(role: s.lens, model: s.model ?? "", name: cast[s.lens]?.name ?? s.lens)
                        }
                        if speaking.isEmpty && (thinker.scouts.isEmpty || thinker.scouts.allSatisfy(\.done)) {
                            Waiting(role: "Chair", model: thinker.chairModel(thinker.seats), name: thinker.liveTable.isEmpty && thinker.scouts.isEmpty ? "The table" : "Chair")
                        }
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.spring(response: 0.4, dampingFraction: 0.82), value: messages.count)
            }
            .onChange(of: messages.count) { _, _ in withAnimation(.spring) { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: thinker.liveTable) { _, _ in proxy.scrollTo("end", anchor: .bottom) }   // follow the typing
        }
    }

    private func name(_ model: String) -> String {
        thinker.providers.flatMap(\.models).first { $0.id == model }?.name ?? Provider.parse(model).slug
    }

    private struct Waiting: View {
        let role: String, model: String, name: String
        var body: some View {
            HStack(spacing: Theme.s) {
                SeatAvatar(role: role, model: model, size: 24)
                Text(name).font(.tt(Theme.small, .semibold))
                TypingDots()
            }
            .transition(.scale(scale: 0.3, anchor: .leading))
        }
    }

    private struct Bubble: View {
        let message: TableMessage
        let modelName: String
        let typing: Bool

        var body: some View {
            let chair = message.role == "Chair", you = message.role == "You"
            HStack(alignment: .top, spacing: Theme.s) {
                if you { Spacer(minLength: 40) } else { SeatAvatar(role: message.role, model: message.model, size: 28) }
                VStack(alignment: you ? .trailing : .leading, spacing: Theme.xs) {
                    HStack(spacing: Theme.xs) {
                        Text(you ? "You" : message.name ?? message.role).font(.tt(Theme.body, .semibold))
                        if let to = message.to {
                            Text(to.lowercased() == "you" ? "→ you" : "↩ \(to)")
                                .font(.tt(Theme.small, .semibold))
                                .foregroundStyle(to.lowercased() == "you" ? Theme.accent : .secondary)
                        }
                        if !chair && !you {
                            Text(message.name == nil ? modelName : "\(message.role) · \(modelName)")
                                .font(.tt(Theme.small)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    if !message.text.isEmpty {
                        Text(message.text).font(.tt(Theme.body)).foregroundStyle(chair || you ? .primary : .secondary)
                            .multilineTextAlignment(you ? .trailing : .leading)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    if typing { TypingDots() }
                    if !message.proposals.isEmpty { FlowChips(items: message.proposals) }
                }
                .padding(Theme.s + 2)
                .background(RoundedRectangle(cornerRadius: Theme.rCard).fill(chair || you ? Theme.accentFill : Theme.fill))
                .overlay(RoundedRectangle(cornerRadius: Theme.rCard).stroke(chair || you ? Theme.accent.opacity(0.4) : Theme.stroke))
            }
            // A line grows out of whoever says it, never fades in.
            .transition(.scale(scale: 0.2, anchor: you ? .topTrailing : .topLeading))
        }
    }
}

/// Proposals as small pills that wrap.
private struct FlowChips: View {
    let items: [String]
    var body: some View {
        WrapLayout(spacing: 4) {
            ForEach(items, id: \.self) { t in
                Text(t).font(.tt(Theme.small, .medium)).lineLimit(1)
                    .padding(.horizontal, Theme.s - 2).frame(height: 18)
                    .background(Capsule().fill(Theme.fillStrong))
            }
        }
    }
}

private struct WrapLayout: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 260
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let d = s.sizeThatFits(.unspecified)
            if x + d.width > w, x > 0 { x = 0; y += row + spacing; row = 0 }
            x += d.width + spacing; row = max(row, d.height)
        }
        return CGSize(width: w, height: y + row)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, row: CGFloat = 0
        for s in subviews {
            let d = s.sizeThatFits(.unspecified)
            if x + d.width > b.maxX, x > b.minX { x = b.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(d))
            x += d.width + spacing; row = max(row, d.height)
        }
    }
}

/// "Someone is talking": three dots rising in turn.
struct TypingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: reduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<3) { i in
                    Circle().fill(Color.secondary).frame(width: 5, height: 5)
                        .offset(y: reduceMotion ? 0 : -3 * max(0, sin((t * 6) - Double(i) * 0.8)))
                }
            }
        }
    }
}
