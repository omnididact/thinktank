import SwiftUI

/// What fills a slow turn (free models can take a minute): how long this model usually takes, honestly, and a
/// question about the idea to answer meanwhile. Answers go into the next step, so the wait becomes input time.
struct WaitingCard: View {
    @EnvironmentObject var thinker: Thinker
    @State private var answer = ""
    @State private var skip = 0
    @FocusState private var typing: Bool

    static let warmUps = [
        "Who is this for, in one line?",
        "What would make this a failure?",
        "What's the smallest version you'd be happy with?",
        "What must it never do?",
        "What have you already tried or ruled out?",
        "Is there a deadline or a budget?",
        "Who would argue against it, and why?",
        "What would make you drop the idea?",
    ]

    var body: some View {
        let start = thinker.startedAt ?? Date()
        // Ticks move the bar. Animating it restarted an animation every second, and the card could then never finish leaving.
        TimelineView(.periodic(from: start, by: 0.25)) { ctx in
            let elapsed = ctx.date.timeIntervalSince(start)
            VStack(alignment: .leading, spacing: Theme.m) {
                header(elapsed)
                if let q = question {
                    Rectangle().fill(Theme.stroke).frame(height: 1)
                    VStack(alignment: .leading, spacing: Theme.s) {
                        HStack {
                            Text("Meanwhile").font(.tt(Theme.small, .semibold)).foregroundStyle(Theme.accent)
                            Spacer()
                            Button("Another question") { skip += 1; answer = "" }
                                .buttonStyle(.plain).font(.tt(Theme.small, .medium)).foregroundStyle(.secondary)
                        }
                        Text(q).font(.tt(Theme.title, .semibold)).tracking(Theme.tracking / 2)
                        HStack(spacing: Theme.s) {
                            TextField("A few words…", text: $answer)
                                .textFieldStyle(.plain).font(.tt(Theme.body)).focused($typing)
                                .padding(.horizontal, Theme.m).frame(height: 32)
                                .background(Capsule().fill(Theme.fill)).overlay(Capsule().stroke(Theme.stroke))
                                .onSubmit { save(q) }
                            Button("Add") { save(q) }.buttonStyle(.glow).disabled(answer.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        Text(thinker.waitNotes.isEmpty ? "Your answer goes into the next step, as your own words."
                             : "\(thinker.waitNotes.count) answer\(thinker.waitNotes.count == 1 ? "" : "s") will go into the next step.")
                            .font(.tt(Theme.small)).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(Theme.l)
            .frame(width: 560)
            .onAppear { typing = true }   // the text box below is off while the AI works; this is where typing goes
            .card(Theme.rPanel)
            .floating()
        }
    }

    private func header(_ elapsed: TimeInterval) -> some View {
        let typical = thinker.typicalWait
        return VStack(alignment: .leading, spacing: Theme.s) {
            HStack(spacing: Theme.s) {
                ProviderLogo(provider: thinker.provider).frame(width: 14, height: 14)
                Text(thinker.tableLive ? "The roundtable is meeting" : "\(thinker.modelName) is thinking").font(.tt(Theme.body, .semibold))
                Spacer()
                Text(timing(elapsed, typical)).font(.tt(Theme.small).monospacedDigit()).foregroundStyle(.secondary)
            }
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.fill)
                if let typical, typical > 1 {
                    // Fills toward the usual time; past it, the bar waits at the end rather than pretending.
                    GeometryReader { g in
                        Capsule().fill(LinearGradient(colors: [Theme.accent, Theme.accent.opacity(0.6)], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(8, g.size.width * min(0.97, elapsed / typical)))
                    }
                } else {
                    Capsule().fill(Theme.accent.opacity(0.35)).modifier(Shimmer())   // first time with this model: no estimate yet
                }
            }
            .frame(height: 5).clipShape(Capsule())
            if let s = thinker.status { Text(s).font(.tt(Theme.small)).foregroundStyle(.secondary).lineLimit(1) }
        }
    }

    private func timing(_ elapsed: TimeInterval, _ typical: TimeInterval?) -> String {
        let e = "\(Int(elapsed))s"
        guard let t = typical else { return "\(e) · first time with this model" }
        return elapsed > t * 1.3 ? "\(e) · slower than its usual \(Int(t.rounded()))s" : "\(e) of about \(Int(t.rounded()))s"
    }

    /// The next warm-up not yet asked, starting somewhere different for each idea.
    private var question: String? {
        let qs = Self.warmUps.filter { !thinker.askedWhileWaiting.contains($0) }
        guard !qs.isEmpty else { return nil }
        let seed = abs(thinker.idea?.id.hashValue ?? 0)
        return qs[(seed + skip) % qs.count]
    }

    private func save(_ q: String) {
        guard !answer.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        thinker.noteWhileWaiting(q, answer)
        answer = ""; typing = true
    }
}
