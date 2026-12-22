import AppKit
import SwiftUI

/// The only text box. A chip says what Return will do with it: answer the question in the dock, talk about the
/// selected node, or (no chip) steer the whole idea. Esc or ⌫ on an empty box drops the chip.
struct ComposerView: View {
    @EnvironmentObject var thinker: Thinker
    var field: FocusState<CanvasField?>.Binding
    @State private var text = ""
    @State private var dismissed: String?   // the node whose chip was dropped
    @State private var newLens = ""
    @State private var addingLens = false

    private var target: Thinker.Target {
        Thinker.target(selected: thinker.selected.flatMap { thinker.idea?.node($0) }, followUp: thinker.followUp, dismissed: dismissed)
    }

    var body: some View {
        let target = target
        VStack(alignment: .leading, spacing: Theme.s) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.s) {
                if let chip = chip(target) {
                    Button { dismiss(target) } label: {
                        HStack(spacing: Theme.xs) { Text(chip.clipped(36)); Image(systemName: "xmark").font(.tt(8, .bold)) }
                            .font(.tt(Theme.small, .medium)).foregroundStyle(Theme.accent)
                            .padding(.horizontal, Theme.s - 2).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: Theme.rChip).fill(Theme.accentFill))
                    }
                    .buttonStyle(.plain).fixedSize()
                    .help(chip + "\nRemove to steer the whole idea instead (Esc)")
                }
                TextField(placeholder(target), text: $text, axis: .vertical)
                    .textFieldStyle(.plain).font(.tt(Theme.title))
                    .lineLimit(1...5)
                    .focused(field, equals: .composer)
                    .onSubmit { send(target) }
                    .onExitCommand { if text.isEmpty { dismiss(target) } }
                    .onKeyPress(.delete) { text.isEmpty && chip(target) != nil ? (dismiss(target), .handled).1 : .ignored }
                    .disabled(!thinker.canAct && !isAnswer(target))
            }

            if let ctx = thinker.idea?.context, !ctx.isEmpty { contextRow(ctx) }
            if thinker.depth == .deep { lensRow }
            if thinker.depth == .roundtable { seatRow }

            HStack(spacing: Theme.s) {
                Button { attach() } label: { Label("Attach a project folder or file", systemImage: "paperclip").labelStyle(.iconOnly) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).disabled(thinker.idea == nil)
                    .help("Point this idea at an existing project folder or file. Its layout and key files are sent to your AI each turn.")
                HStack(spacing: 5) {
                    ProviderLogo(provider: thinker.provider).frame(width: 12, height: 12)
                    menu(thinker.modelName) {
                        // Every provider that can run a turn now, each with the models it offers.
                        ForEach(thinker.pickableProviders) { p in
                            Section(p.provider.name) {
                                ForEach(p.models.prefix(thinker.freeOnly ? 30 : 15)) { m in
                                    Button { thinker.model = m.id } label: {
                                        if m.id == thinker.model { Label(m.name, systemImage: "checkmark") } else { Text(m.name) }
                                    }
                                }
                            }
                        }
                        Divider()
                        Button("Set up another AI…") { UserDefaults.standard.set(false, forKey: "setupSeen") }
                    }
                }
                if !thinker.efforts.isEmpty { menu(thinker.effort) {
                    ForEach(thinker.efforts, id: \.self) { e in
                        Button { thinker.effort = e } label: {
                            if e == thinker.effort { Label(e, systemImage: "checkmark") } else { Text(e) }
                        }
                    }
                } }
                // Deep's scouts need Claude Code; Roundtable runs on any provider.
                Picker("", selection: $thinker.depth) {
                    ForEach(Depth.allCases.filter { $0 != .deep || thinker.provider.hasScouts }, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                .help("Quick: one call. "
                      + (thinker.provider.hasScouts ? "Deep: parallel scouts research each lens. " : "")
                      + "Roundtable: several thinkers argue it out in turn, a chair weighs them, and you decide where they split. "
                      + "Applies to the next message only.")
                Spacer()
                if thinker.isThinking && !thinker.isBackground {
                    Button { thinker.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                        .controlSize(.small).keyboardShortcut(".", modifiers: .command).help("Stop (⌘.)")
                }
                Button { send(target) } label: { Label(isAnswer(target) ? "Answer" : "Think", systemImage: "arrow.up").labelStyle(.iconOnly).font(.tt(Theme.body, .bold)) }
                    .buttonStyle(.glow).controlSize(.small)
                    // Only while typing here: a draft left in this box must not swallow Return in ⌘K or ⌘F.
                    .keyboardShortcut(field.wrappedValue == .composer ? KeyboardShortcut(.return, modifiers: []) : nil)
                    .disabled(!canSend(target))
                    .help(isAnswer(target) ? "Answer" : "Think")
            }
        }
        .padding(.horizontal, Theme.l).padding(.top, Theme.s).padding(.bottom, Theme.m)
        .frame(width: 600)
        .onAppear { field.wrappedValue = .composer }
        .onChange(of: thinker.selected) { _, _ in dismissed = nil }   // a dropped chip stays dropped only while you're on that node
    }

    /// Steering waits for the running turn; an answer never does.
    private func canSend(_ t: Thinker.Target) -> Bool {
        (thinker.canAct || isAnswer(t)) && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func isAnswer(_ t: Thinker.Target) -> Bool { if case .answer = t { return true }; return false }

    private func chip(_ t: Thinker.Target) -> String? {
        switch t {
        case .idea: return nil
        case .answer(let id): return "Answering: " + (thinker.idea?.node(id)?.title ?? "")
        case .about(let id): return "About: " + (thinker.idea?.node(id)?.title ?? "")
        }
    }

    private func placeholder(_ t: Thinker.Target) -> String {
        if thinker.idea == nil { return "What are you thinking about?" }
        switch t {
        case .idea: return thinker.depth == .roundtable ? "Say something to the table…" : "Steer the whole idea: a constraint, a direction, a doubt…"
        case .answer: return "Your answer…"
        case .about: return "Ask about it, or steer this branch…"
        }
    }

    private func dismiss(_ t: Thinker.Target) {
        switch t {
        case .idea: thinker.selected = nil   // Esc again: back to the questions
        case .answer(let id), .about(let id): dismissed = id
        }
    }

    private func send(_ t: Thinker.Target) {
        guard canSend(t) else { return }   // keep the draft: a turn may have started since it was typed
        thinker.send(text, to: t)
        text = ""
    }

    private func menu<C: View>(_ label: String, @ViewBuilder _ items: () -> C) -> some View {
        Menu { items() } label: {
            HStack(spacing: Theme.xs) {
                Text(label)
                Image(systemName: "chevron.up.chevron.down").font(.tt(8)).opacity(0.5)
            }
            .font(.tt(Theme.small, .medium)).foregroundStyle(.secondary)
        }
        // Drawn as a plain button: the borderless style rebuilds the label and moves the chevron in front of it.
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }

    private func attach() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.allowsMultipleSelection = true
        panel.prompt = "Attach"
        panel.message = "Choose a project folder or files. Thinktank sends their text to the AI you picked; nothing else leaves your Mac."
        guard panel.runModal() == .OK else { return }
        thinker.attach(panel.urls.map(\.path))
    }

    /// A row of chips that scrolls when it outgrows the box, instead of widening it.
    private func chips<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: Theme.s - 2) { content() } }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func contextRow(_ paths: [String]) -> some View {
        HStack(spacing: Theme.s - 2) {
            Image(systemName: "paperclip").foregroundStyle(.secondary)
            chips { ForEach(paths, id: \.self) { p in
                var dir: ObjCBool = false
                let isDir = FileManager.default.fileExists(atPath: p, isDirectory: &dir) && dir.boolValue
                Button { thinker.detach(p) } label: {
                    HStack(spacing: 3) {
                        Image(systemName: isDir ? "folder" : "doc.text")
                        Text((p as NSString).lastPathComponent).lineLimit(1)
                        Image(systemName: "xmark").font(.tt(8))
                    }
                    .padding(.horizontal, Theme.s).padding(.vertical, 2)
                    .background(Capsule().fill(Theme.fill))
                }.buttonStyle(.plain).help("\(p)\nClick to detach")
            } }
        }
        .font(.tt(Theme.small, .medium))
    }

    /// Who sits at the table, each recastable, and what a round costs, before it runs.
    private var seatRow: some View {
        let seats = thinker.seats
        let calls = Roundtable.calls(seats, crosstalk: thinker.crosstalk)
        return HStack(spacing: Theme.s - 2) {
            Text(seats.isEmpty ? "Empty table" : Roundtable.isSolo(seats) ? "Solo cast" : "Mixed table").foregroundStyle(.secondary).fixedSize()
                .help(Roundtable.isSolo(seats) ? "One model plays every seat in a single call. Give seats different models for a mixed table."
                      : "Each seat runs on its own model, then a chair (your selected model) weighs them.")
            chips { ForEach(seats) { s in
                let m = thinker.providers.flatMap(\.models).first { $0.id == s.model }
                HStack(spacing: 5) {
                    SeatAvatar(speaker: Speaker(s.role), model: s.model, size: 16)
                    Menu(s.role) {
                        ForEach(thinker.pickableProviders) { p in
                            Section(p.provider.name) {
                                ForEach(p.models.prefix(thinker.freeOnly ? 30 : 15)) { o in
                                    Button { thinker.cast(s.role, as: o) } label: {
                                        if o.id == s.model { Label(o.name, systemImage: "checkmark") } else { Text(o.name) }
                                    }
                                }
                            }
                        }
                        Divider()
                        Button("Rename specialty…") { renameSeat(s.role) }
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
                .padding(.leading, 2).padding(.trailing, Theme.s).frame(height: 20)
                .background(Capsule().fill(Theme.fill))
                .help("\(s.isOpen ? "Picked for your idea when you send." : "\(s.role): \(s.brief.isEmpty ? Roundtable.brief(s.role) : s.brief)") Played by \(m?.name ?? Provider.parse(s.model).slug). Click to recast.")
            } }
            Text(seats.isEmpty ? "No free model to seat" : "\(calls) call\(calls == 1 ? "" : "s") a round").foregroundStyle(.secondary).fixedSize()
            Button { thinker.resetSeats() } label: { Label("Reset the seats", systemImage: "arrow.counterclockwise").labelStyle(.iconOnly) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Reset the models and pick new specialists next time")
            Menu { TableSettings() } label: { Label("Roundtable settings", systemImage: "gearshape").labelStyle(.iconOnly) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Roundtable settings")
        }
        .font(.tt(Theme.small, .medium))
    }

    /// A specialty is a free name ("iOS engineer"); the seat keeps its model and gets a character to match.
    private func renameSeat(_ role: String) {
        let a = NSAlert()
        a.messageText = "Rename the \(role)"
        a.informativeText = "What this seat brings to the table, e.g. “iOS engineer” or “Accessibility specialist”."
        let field = NSTextField(string: role); field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        a.accessoryView = field
        a.addButton(withTitle: "Rename"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        if a.runModal() == .alertFirstButtonReturn { thinker.rename(role, to: field.stringValue) }
    }

    /// Lenses are chosen before scouts run, so the person steers where the research goes.
    private var lensRow: some View {
        HStack(spacing: Theme.s - 2) {
            Text("Scouts").foregroundStyle(.secondary)
            ForEach(thinker.lenses, id: \.self) { l in
                Button { thinker.lenses.removeAll { $0 == l } } label: {
                    HStack(spacing: 3) { Text(l); Image(systemName: "xmark").font(.tt(8)) }
                        .padding(.horizontal, Theme.s).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: Theme.rChip).fill(Theme.fill))
                }.buttonStyle(.plain).help("Remove lens")
            }
            if thinker.lenses.count < 4 {
                if addingLens {
                    TextField("lens", text: $newLens).textFieldStyle(.roundedBorder).frame(width: 90)
                        .onSubmit {
                            let l = newLens.trimmingCharacters(in: .whitespaces)
                            if !l.isEmpty, !thinker.lenses.contains(l) { thinker.lenses.append(l) }
                            newLens = ""; addingLens = false
                        }
                } else {
                    Button { addingLens = true } label: { Label("Add a lens", systemImage: "plus").labelStyle(.iconOnly) }.buttonStyle(.plain).help("Add a lens")
                }
            }
        }
        .font(.tt(Theme.small, .medium))
    }
}


/// The roundtable's options, as menu items (the gear by the seats) or in Settings.
struct TableSettings: View {
    @EnvironmentObject var thinker: Thinker
    var body: some View {
        Toggle("Second lap: seats answer again", isOn: $thinker.crosstalk)
        Picker("Seats", selection: $thinker.seatCount) { ForEach(1...6, id: \.self) { Text("\($0)").tag($0) } }
        Picker("Rounds before handing back", selection: $thinker.tableRounds) { ForEach(1...3, id: \.self) { Text("\($0)").tag($0) } }
        Toggle("Free models only", isOn: $thinker.freeOnly)
        Divider()
        Button("All Settings…") { thinker.showSettings = true }
    }
}
