import AppKit
import SwiftUI

/// The payoff moment. The idea's decisions fly into a box, the box seals with a stamp, then it's delivered to the
/// corner as a receipt with what you got and where it is. No fades: everything grows, flies or slides.
struct DeliveryView: View {
    @EnvironmentObject var thinker: Thinker
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let delivery: Delivery
    /// 0 nothing · 1 decisions and an open box appear · 2 they fly in · 3 sealed · 4 delivered
    @State private var phase = 0
    static let cardWidth: CGFloat = 340

    var body: some View {
        GeometryReader { g in
            let center = CGPoint(x: g.size.width / 2, y: g.size.height * 0.42)
            // The receipt sits top-right under the toolbar; the box lands in its icon slot.
            let slot = CGPoint(x: g.size.width - Theme.l - Self.cardWidth + Theme.l + 22, y: Theme.toolbarH + Theme.s + Theme.l + 22)
            ZStack(alignment: .topTrailing) {
                ForEach(Array(delivery.chips.enumerated()), id: \.offset) { i, t in
                    let a = Double(i) / Double(max(1, delivery.chips.count)) * 2 * .pi - .pi / 2
                    let start = CGPoint(x: center.x + cos(a) * 300, y: center.y + sin(a) * 190)
                    Text(t).font(.tt(Theme.small, .semibold)).lineLimit(1)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(Capsule().fill(.ultraThinMaterial))
                        .overlay(Capsule().stroke(Theme.accent.opacity(0.55)))
                        .shadow(color: Theme.accent.opacity(0.35), radius: 8)
                        .scaleEffect(phase == 1 ? 1 : 0.01)
                        .position(phase >= 2 ? center : start)
                        .animation(.spring(response: 0.5, dampingFraction: 0.78).delay(Double(i) * 0.045), value: phase)
                }

                PackageBox(sealed: phase >= 3, kind: delivery.kind)
                    .scaleEffect(phase == 0 ? 0.01 : phase >= 4 ? 0.42 : 1)
                    .position(phase >= 4 ? slot : center)
                    .animation(.spring(response: 0.6, dampingFraction: 0.72), value: phase)
                    .zIndex(1)   // stays above the receipt once it lands in the slot

                if phase >= 4 {
                    Receipt(delivery: delivery, close: close)
                        .frame(width: Self.cardWidth)
                        .padding(.top, Theme.toolbarH + Theme.s).padding(.trailing, Theme.l)
                        .transition(.move(edge: .trailing))
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topTrailing)
        }
        .task { await play() }
    }

    private func play() async {
        if reduceMotion { phase = 4; return }
        func at(_ p: Int, after s: Double) async {
            try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000))
            withAnimation(.spring(response: 0.55, dampingFraction: 0.8)) { phase = p }
        }
        await at(1, after: 0.02)
        await at(2, after: 0.55)
        await at(3, after: 0.6)
        NSSound(named: "Glass")?.play()
        await at(4, after: 0.7)
        try? await Task.sleep(nanoseconds: 14_000_000_000)
        if thinker.delivery?.id == delivery.id { close() }
    }

    private func close() { withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { thinker.delivery = nil } }
}

/// The box: open while things go in, then closed with a stamp and a ring.
private struct PackageBox: View {
    let sealed: Bool
    let kind: Delivery.Kind
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: sealed ? "shippingbox.fill" : "shippingbox")
                .font(.system(size: 76, weight: .regular))
                .foregroundStyle(LinearGradient(colors: [Theme.accent, Color(hex: "8E75B2")], startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: Theme.accent.opacity(0.6), radius: sealed ? 28 : 14)
                .frame(width: 110, height: 110)
            if sealed {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 34, weight: .bold)).foregroundStyle(Theme.done)
                    .background(Circle().fill(Theme.bg).padding(4))
                    .offset(x: 8, y: -4)
                    .transition(.scale(scale: 2.6))   // stamped on, not faded in
                RippleRing(color: Theme.done).frame(width: 130, height: 130).offset(x: 10, y: -10)
            }
        }
        .allowsHitTesting(false)
    }
}

/// What you got, where it is, and the one or two things to do with it.
private struct Receipt: View {
    let delivery: Delivery
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.m) {
            HStack(alignment: .top, spacing: Theme.m) {
                Color.clear.frame(width: 44, height: 44)   // the box lands here
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline).font(.tt(Theme.title, .bold))
                    Text(delivery.title).font(.tt(Theme.small, .medium)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button(action: close) { Label("Done", systemImage: "xmark").labelStyle(.iconOnly) }.buttonStyle(.plain).foregroundStyle(.secondary).help("Done")
            }
            Text(note).font(.tt(Theme.small)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if delivery.kind != .copy {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(delivery.files, id: \.self) { f in
                        Label(f, systemImage: f.hasSuffix(".html") ? "safari" : f.hasSuffix(".thinktank") ? "point.3.connected.trianglepath.dotted" : "doc.text")
                            .font(.tt(Theme.small, .medium)).lineLimit(1)
                    }
                }
            }
            HStack(spacing: Theme.s) {
                if let url = delivery.location {
                    if [.page, .brief].contains(delivery.kind) {
                        Button("Open") { NSWorkspace.shared.open(url); close() }.buttonStyle(.glow)
                    }
                    let finder = {
                        let target = delivery.kind == .handoff ? url.appendingPathComponent("PROMPT.md") : url
                        NSWorkspace.shared.activateFileViewerSelecting([target]); close()
                    }
                    if [.page, .brief].contains(delivery.kind) {
                        Button("Show in Finder", action: finder).buttonStyle(.plain).foregroundStyle(Theme.accent)
                    } else {
                        Button("Show in Finder", action: finder).buttonStyle(.glow)
                    }
                }
                Spacer()
                Button("Done", action: close).buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .font(.tt(Theme.small, .semibold))
        }
        .padding(Theme.l)
        .card(Theme.rPanel)
        .floating()
    }

    private var headline: String {
        switch delivery.kind {
        case .handoff: return "Your handoff is ready"
        case .page: return "Your page is ready"
        case .brief: return "Brief saved"
        case .copy: return "Brief copied"
        case .ideaFile: return "Idea file saved"
        case .share: return "Shared"
        }
    }

    private var note: String {
        switch delivery.kind {
        case .handoff: return "PROMPT.md is on your clipboard. Paste it into any AI, or point an agent at the folder."
        case .page: return "A self-contained page anyone can open. Only what you chose is in it."
        case .brief: return "Markdown with a map, for a repo or any AI."
        case .copy: return "Paste it into any AI."
        case .ideaFile: return "Anyone with Thinktank can open it with ⌘O. Your attached folders stay on this Mac."
        case .share: return "Only what you chose went out."
        }
    }
}

/// Choose what goes out on the left, see exactly that on the right, then share or save. Private until you send it.
struct ShareSheet: View {
    @EnvironmentObject var thinker: Thinker
    @Environment(\.dismiss) private var dismiss
    @State private var o = ShareOptions()
    @State private var format = Format.page
    @State private var failure: String?   // shown here: the window's own error banner is behind this sheet
    @State private var anchor = NSView()
    enum Format: CaseIterable { case page, idea }

    var body: some View {
        if let idea = thinker.idea {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: Theme.l) {
                    VStack(alignment: .leading, spacing: Theme.xs) {
                        Text("Share").font(.tt(Theme.display, .bold)).tracking(Theme.tracking)
                        Text("Nothing leaves your Mac until you send it.").font(.tt(Theme.body)).foregroundStyle(.secondary)
                    }
                    VStack(spacing: Theme.s) {
                        choice(.page, "Web page", "Anyone can read it in a browser", "safari")
                        choice(.idea, "Idea file", "To keep working on it in Thinktank", "point.3.connected.trianglepath.dotted")
                    }
                    VStack(alignment: .leading, spacing: Theme.s + 2) {
                        Text("Include").font(.tt(Theme.small, .semibold)).foregroundStyle(.secondary)
                        if idea.card?.renderHTML != nil { toggle("Visual mock", $o.render) }
                        toggle("Links to sources", $o.sources)
                        if !idea.archived.isEmpty { toggle("Set-aside nodes (\(idea.archived.count))", $o.setAside) }
                        if format == .idea, !idea.table.isEmpty { toggle("Roundtable conversation", $o.conversation) }
                        if format == .page, thinker.hasConnections {
                            toggle("Connections", $o.connections).help("Bridges to your other ideas. This names those ideas.")
                        }
                    }
                    Spacer(minLength: 0)
                    if let failure { Text(failure).font(.tt(Theme.small)).foregroundStyle(Theme.conflict).fixedSize(horizontal: false, vertical: true) }
                    Label("Attached files, their paths and your AI session are never included.", systemImage: "lock.fill")
                        .font(.tt(Theme.small)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: Theme.s) {
                        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                        Spacer()
                        Button("Save…") { save() }
                        Button { share() } label: { Label("Share…", systemImage: "square.and.arrow.up").fixedSize() }
                            .buttonStyle(.glow).keyboardShortcut(.defaultAction)
                            .background(Anchor(view: anchor))
                    }.lineLimit(1).fixedSize(horizontal: false, vertical: true)
                }
                .padding(Theme.xl).frame(width: 330)
                Rectangle().fill(Theme.stroke).frame(width: 1)
                preview(idea)
            }
            .frame(width: 940, height: 600).background(Theme.bg)
        }
    }

    private func choice(_ f: Format, _ title: String, _ detail: String, _ icon: String) -> some View {
        let on = format == f
        return Button { format = f } label: {
            HStack(spacing: Theme.m) {
                Image(systemName: icon).font(.tt(Theme.title)).foregroundStyle(on ? Theme.accent : .secondary).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.tt(Theme.body, .semibold))
                    Text(detail).font(.tt(Theme.small)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.m)
            .background(RoundedRectangle(cornerRadius: Theme.rCard).fill(on ? Theme.accentFill : Theme.fill))
            .overlay(RoundedRectangle(cornerRadius: Theme.rCard).stroke(on ? Theme.accent : Theme.stroke, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func toggle(_ title: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { Text(title).font(.tt(Theme.body)).frame(maxWidth: .infinity, alignment: .leading) }
            .toggleStyle(.switch).controlSize(.small).tint(Theme.accent)
    }

    private func preview(_ idea: Idea) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(name(idea)).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("Preview")
            }
            .font(.tt(Theme.small, .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, Theme.l).frame(height: Theme.toolbarH)
            Rectangle().fill(Theme.stroke).frame(height: 1)
            switch format {
            case .page: HTMLView(html: thinker.sharedHTML(idea, o), frames: true)
            case .idea: contents(idea.redacted(o))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// An idea file has no page to show, so say what's in it.
    private func contents(_ i: Idea) -> some View {
        let links = i.links.filter { $0.status != .rejected }.count
        let rows = [(i.visible.count, "node"), (i.archived.count, "set-aside node"), (links, "dependency"), (i.versions.count, "earlier version"),
                    (i.table.count, "roundtable message"), (i.card?.renderHTML == nil ? 0 : 1, "visual mock")].filter { $0.0 > 0 }
        return VStack(spacing: Theme.l) {
            Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 44)).foregroundStyle(Theme.accent)
            Text(i.name).font(.tt(Theme.heading, .bold)).multilineTextAlignment(.center).lineLimit(3)
            VStack(alignment: .leading, spacing: Theme.s) {
                ForEach(rows, id: \.1) { n, what in
                    Label("\(n) " + (n == 1 ? what : what.hasSuffix("y") ? what.dropLast() + "ies" : what + "s"), systemImage: "checkmark")
                }
            }.font(.tt(Theme.body))
            Text("They open it in Thinktank with ⌘O and get their own copy.").font(.tt(Theme.small)).foregroundStyle(.secondary)
        }
        .padding(Theme.xl).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func name(_ idea: Idea) -> String { Export.fileName(idea) + (format == .page ? ".html" : ".thinktank") }

    private func data(_ idea: Idea) -> Data? {
        format == .page ? Data(thinker.sharedHTML(idea, o).utf8) : thinker.ideaFile(idea.redacted(o))
    }

    private func save() {
        guard let idea = thinker.idea, let d = data(idea) else { failure = "Couldn't make the file."; return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name(idea)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try d.write(to: url, options: .atomic)
            dismiss()
            thinker.deliver(format == .page ? .page : .ideaFile, files: [url.lastPathComponent], at: url)
        } catch { failure = "Couldn't save: \(error.localizedDescription)" }
    }

    /// The system share menu (AirDrop, Mail, Messages…) on a copy in a private temporary folder.
    private func share() {
        guard let idea = thinker.idea, let d = data(idea) else { failure = "Couldn't make the file."; return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Thinktank-share-\(UUID().uuidString)")
        let url = dir.appendingPathComponent(name(idea))
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try d.write(to: url, options: .atomic)
        } catch { failure = "Couldn't prepare the file: \(error.localizedDescription)"; return }
        failure = nil
        let picker = NSSharingServicePicker(items: [url])
        SharePicked.shared.onPick = { [thinker] in
            dismiss()
            thinker.deliver(.share, files: [url.lastPathComponent])
        }
        picker.delegate = SharePicked.shared
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }
}

/// Puts an AppKit view behind the Share button, so the system menu opens from the button itself.
private struct Anchor: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ v: NSView, context: Context) {}
}

/// Hears which share service the person picked, so the delivery plays only when something is actually sent.
private final class SharePicked: NSObject, NSSharingServicePickerDelegate {
    static let shared = SharePicked()
    var onPick: (() -> Void)?
    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if service != nil { onPick?() }
        onPick = nil
    }
}
