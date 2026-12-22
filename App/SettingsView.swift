import SwiftUI

/// Settings (⌘, or the gear in the toolbar), in the app's own look: a display title, frosted cards, pill choices.
struct SettingsView: View {
    @EnvironmentObject var thinker: Thinker
    @EnvironmentObject var updates: Updates
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let free = thinker.freeModels
        VStack(alignment: .leading, spacing: Theme.l) {
            VStack(alignment: .leading, spacing: Theme.xs) {
                Text("Settings").font(.tt(Theme.display, .bold)).tracking(Theme.tracking)
                Text("What each call costs, how the roundtable runs, and updates.").font(.tt(Theme.body)).foregroundStyle(.secondary)
            }

            group("Models") {
                row("Free models only",
                    free.isEmpty ? "No free models found. Install opencode: it offers free models, and OpenRouter's."
                    : "Every call, roundtable seats and the chair included, uses one of \(free.count) free models through opencode. Local models aren't included; they depend on this Mac. Your model comes back when you turn this off.") {
                    Toggle("Free models only", isOn: $thinker.freeOnly).labelsHidden().disabled(free.isEmpty && !thinker.freeOnly)
                }
            }

            group("Roundtable") {
                row("Second lap", "Seats answer again once everyone has spoken. Off: one call per seat.") {
                    Toggle("Second lap", isOn: $thinker.crosstalk).labelsHidden()
                }
                divider
                row("Seats", "One is a generalist in your idea's field. More seats, narrower specialists.") {
                    Pills(values: Array(1...6), selection: $thinker.seatCount)
                }
                divider
                row("Rounds on its own", "How many rounds the table may take before it hands back to you.") {
                    Pills(values: Array(1...3), selection: $thinker.tableRounds)
                }
            }

            group("Updates") {
                row("Check automatically", "Asks GitHub for a new version once a day. Your ideas are never part of it.") {
                    Toggle("Check for updates automatically", isOn: $updates.automatic).labelsHidden().disabled(!updates.running)
                }
            }

            HStack {
                let calls = Roundtable.calls(thinker.seats, crosstalk: thinker.crosstalk)
                Text(thinker.seats.isEmpty ? "No free model to seat at the table."
                     : Roundtable.isSolo(thinker.seats) ? "One model plays every seat: 1 call a round."
                     : "Your table: \(calls) calls a round.")
                    .font(.tt(Theme.small)).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.glow).keyboardShortcut(.defaultAction)
            }
        }
        .toggleStyle(.switch).tint(Theme.accent)
        .padding(Theme.xl)
        .frame(width: 540)
        .background(Theme.bg)
    }

    private var divider: some View { Rectangle().fill(Theme.stroke).frame(height: 1) }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: Theme.s) {
            Text(title).font(.tt(Theme.small, .semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: Theme.m) { content() }
                .padding(Theme.l)
                .card(Theme.rCard)
        }
    }

    private func row<C: View>(_ title: String, _ detail: String, @ViewBuilder control: () -> C) -> some View {
        HStack(alignment: .center, spacing: Theme.l) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.tt(Theme.body, .semibold))
                Text(detail).font(.tt(Theme.small)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Theme.m)
            control()
        }
    }
}

/// A small choice of numbers as pills, the selected one lit like a selected node.
private struct Pills: View {
    let values: [Int]
    @Binding var selection: Int
    var body: some View {
        HStack(spacing: 4) {
            ForEach(values, id: \.self) { v in
                let on = v == selection
                Button { selection = v } label: {
                    Text("\(v)").font(.tt(Theme.body, .semibold).monospacedDigit())
                        .frame(width: 30, height: 26)
                        .background(Capsule().fill(on ? AnyShapeStyle(Theme.accentFill) : AnyShapeStyle(Theme.fill)))
                        .overlay(Capsule().stroke(on ? Theme.accent : Theme.stroke, lineWidth: on ? 1.5 : 1))
                        .foregroundStyle(on ? .primary : .secondary)
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
