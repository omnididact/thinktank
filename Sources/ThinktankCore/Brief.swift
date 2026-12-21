import CoreGraphics
import Foundation

/// The usable output: an organized brief of the idea. Markdown is for feeding to an AI or a repo
/// (the map becomes a Mermaid diagram); HTML is for sharing (the map is an SVG, the render is embedded).
enum Brief {
    /// Goes on every page holding model-written HTML: no scripts, nothing loaded from the network.
    static let csp = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">"#

    struct Sections {
        var decisions: [ThoughtNode]
        var open: [ThoughtNode]
        var options: [ThoughtNode]
        var risks: [ThoughtNode]
        var examples: [ThoughtNode]
        var issues: [Issue]
        var links: [Link]
        var sources: [String]
    }

    static func sections(_ idea: Idea) -> Sections {
        let live = idea.visible
        let urls = live.flatMap { urlsIn($0.detail) }
        return Sections(
            decisions: live.filter { $0.clarity == .decided },
            open: live.filter { $0.clarity == .open },
            options: live.filter { $0.clarity == .candidate && $0.kind == .option },
            risks: live.filter { $0.kind == .risk && $0.clarity != .decided },
            examples: live.filter { $0.kind == .example && $0.clarity != .decided },
            issues: idea.issues(),
            links: idea.links.filter { $0.status != .rejected },
            sources: Array(NSOrderedSet(array: urls).array as! [String]))
    }

    static func urlsIn(_ s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"https?://[^\s)\]>"']+"#) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s).map { String(s[$0]) } }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;")) }
    }

    // MARK: Markdown

    static func markdown(_ idea: Idea, bridges: [Bridge] = [], ideaTitles: [UUID: String] = [:]) -> String {
        let s = sections(idea)
        let title = idea.card?.title.isEmpty == false ? idea.card!.title : idea.title
        func t(_ id: String) -> String { idea.node(id)?.title ?? id }
        var md = "# \(title)\n\n"
        md += "_Thinktank brief · \(DateFormatter.localizedString(from: idea.updated, dateStyle: .medium, timeStyle: .short)) · \(idea.decidedCount) decided · \(idea.openCount) open · \(idea.turns) turns_\n\n"
        if let o = idea.origin { md += "> Spun out of: \(o)\n\n" }
        if let card = idea.card {
            md += "## Summary\n\n\(card.summary)\n\n"
            if !card.claims.isEmpty {
                md += "### Claims\n\n" + card.claims.map { c in
                    "- \(c.text)" + (c.nodes.isEmpty ? "" : " _(rests on: \(c.nodes.map(t).joined(separator: "; ")))_")
                }.joined(separator: "\n") + "\n\n"
            }
        }
        md += "## Decisions\n\n" + list(s.decisions) { n in
            "**\(n.title)** (\(n.kind.rawValue))" + (n.answer.map { ": \($0)" } ?? "") + (n.detail.isEmpty ? "" : " — \(n.detail)")
                + (n.byAI ? " _(assumed by the AI, not yet reviewed\(n.reason.map { ": \($0)" } ?? ""))_" : "")
        }
        md += "## Open questions\n\n" + list(s.open) { "**\($0.title)** (\($0.kind.rawValue)) — \($0.detail)" }
        if !s.issues.isEmpty {
            md += "## Unresolved consequences\n\n" + s.issues.map { "- \($0.kind == .conflict ? "⚠️ " : "")\($0.message)" }.joined(separator: "\n") + "\n\n"
        }
        if let c = idea.combinations() { md += "_\(c.remaining) of \(c.total) option combinations remain consistent._\n\n" }
        if !s.links.isEmpty {
            md += "## Dependencies\n\n" + s.links.map { "- \(t($0.from)) **\($0.kind.rawValue)** \(t($0.to)) — \($0.why) _(\($0.status.rawValue))_" }
                .joined(separator: "\n") + "\n\n"
        }
        if let g = idea.card?.glossary, !g.isEmpty {
            md += "## Glossary\n\n" + g.map { "- **\($0.term)**: \($0.definition)" }.joined(separator: "\n") + "\n\n"
        }
        md += "## Options still in play\n\n" + list(s.options) { "**\($0.title)** — \($0.detail)" }
        md += "## Risks\n\n" + list(s.risks) { "**\($0.title)** — \($0.detail)" }
        if !s.examples.isEmpty { md += "## Examples\n\n" + list(s.examples) { "**\($0.title)** — \($0.detail)" } }
        md += "## Map\n\n```mermaid\n\(mermaid(idea))```\n\n"
        let mine = bridges.filter { $0.ideas.contains(idea.id) && !$0.dismissed }
        if !mine.isEmpty {
            md += "## Bridges to other ideas\n\n" + mine.map { b in
                let others = b.ideas.filter { $0 != idea.id }.compactMap { ideaTitles[$0] }.joined(separator: ", ")
                return "- **\(b.question)** (\(b.template.label), \(b.status.label); with \(others))\n  - Might work: \(b.whyItMightWork)\n  - Might be wrong: \(b.whyItMightBeWrong)"
                    + b.priorArt.map { "\n  - Prior art: [\($0.title)](\($0.url))" }.joined()
            }.joined(separator: "\n") + "\n\n"
        }
        if !idea.archived.isEmpty {
            md += "## Set aside\n\n" + idea.archived.map { "- \($0.title)" }.joined(separator: "\n") + "\n\n"
        }
        if !s.sources.isEmpty { md += "## Sources\n\n" + s.sources.map { "- \($0)" }.joined(separator: "\n") + "\n\n" }
        for v in idea.versions.reversed() {
            md += "## Version \(v.number): \(v.title)\n\n_Settled \(DateFormatter.localizedString(from: v.date, dateStyle: .medium, timeStyle: .none))_\n\n"
            if !v.summary.isEmpty { md += v.summary + "\n\n" }
            md += v.decisions.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        }
        if idea.card?.renderHTML != nil { md += "_A rendered \(idea.card?.stage ?? "mock") is included in the HTML version of this brief._\n" }
        return md
    }

    private static func list(_ nodes: [ThoughtNode], _ f: (ThoughtNode) -> String) -> String {
        nodes.isEmpty ? "_None yet._\n\n" : nodes.map { "- " + f($0) }.joined(separator: "\n") + "\n\n"
    }

    static func mermaid(_ idea: Idea) -> String {
        func label(_ s: String) -> String { s.replacingOccurrences(of: "\"", with: "'") }
        func key(_ id: String) -> String { "n" + id.replacingOccurrences(of: "-", with: "_") }
        var out = "graph LR\n  root[\"\(label(idea.card?.title ?? idea.title))\"]\n"
        for n in idea.visible {
            let shape = n.clarity == .decided ? "([\"✓ \(label(n.title))\"])" : n.clarity == .open ? "{{\"? \(label(n.title))\"}}" : "[\"\(label(n.title))\"]"
            out += "  \(key(n.id))\(shape)\n  \(n.parent.map(key) ?? "root") --> \(key(n.id))\n"
        }
        for l in idea.links where l.status != .rejected && idea.node(l.from)?.state != .archived && idea.node(l.to)?.state != .archived {
            out += "  \(key(l.from)) -. \(l.kind.rawValue) .-> \(key(l.to))\n"
        }
        return out
    }

    // MARK: HTML

    static func html(_ idea: Idea, bridges: [Bridge] = [], ideaTitles: [UUID: String] = [:]) -> String {
        let s = sections(idea)
        let title = esc(idea.card?.title.isEmpty == false ? idea.card!.title : idea.title)
        func t(_ id: String) -> String { esc(idea.node(id)?.title ?? id) }
        func items(_ nodes: [ThoughtNode], _ f: (ThoughtNode) -> String) -> String {
            nodes.isEmpty ? "<p class=muted>None yet.</p>" : "<ul>" + nodes.map { "<li>\(f($0))</li>" }.joined() + "</ul>"
        }
        func tag(_ n: ThoughtNode) -> String { "<span class=\"k \(n.kind.rawValue)\">\(n.kind.rawValue)</span>" }
        var b = """
        <!doctype html><html lang="en"><head><meta charset="utf-8">\(csp)<title>\(title)</title><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>
        :root{color-scheme:light dark;--fg:#16181d;--mute:#5f6673;--line:#e3e6eb;--card:#f7f8fa;--bg:#fff;--link:#1d64d8;--done:#1d8a4b;--open:#b45309;--bad:#c62f2f;--q:#1d64d8;--t:#6d45d9;--e:#0e7490}
        @media(prefers-color-scheme:dark){:root{--fg:#e8eaf0;--mute:#9aa1ad;--line:#2a2e38;--card:#15171d;--bg:#0e0f13;--link:#6ea3ff;--done:#59d180;--open:#f0a53a;--bad:#ff6b6b;--q:#6ea3ff;--t:#ae93ff;--e:#3fc6d8}}
        *{box-sizing:border-box}
        body{font:16px/1.6 -apple-system,system-ui,sans-serif;color:var(--fg);background:var(--bg);max-width:880px;margin:0 auto;padding:56px 24px 40px;overflow-wrap:break-word}
        h1{font-size:clamp(28px,6vw,42px);line-height:1.12;letter-spacing:-.02em;margin:0 0 10px}
        h2{font-size:20px;letter-spacing:-.01em;margin:44px 0 12px}h3{font-size:15px;margin:0 0 8px}
        a{color:var(--link)}.muted{color:var(--mute)}.meta{color:var(--mute);font-size:13px}.lead{font-size:18px;margin:24px 0 12px}
        ul{padding-left:20px;margin:0}li{margin:8px 0}
        .bar{height:6px;border-radius:3px;background:var(--line);margin:18px 0 6px;overflow:hidden}.bar i{display:block;height:100%;background:var(--done)}
        .k{font-size:11px;font-weight:600;text-transform:capitalize;padding:1px 7px;border-radius:9px;margin-right:6px;border:1px solid currentColor}
        .question{color:var(--q)}.option{color:var(--done)}.constraint{color:var(--open)}.term{color:var(--t)}.risk{color:var(--bad)}.example{color:var(--e)}
        .grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(300px,100%),1fr));gap:16px;margin-top:32px;align-items:start}
        .box{background:var(--card);border:1px solid var(--line);border-radius:16px;padding:18px 20px}.box ul{list-style:none;padding:0}
        .map{width:100%;height:auto;border:1px solid var(--line);border-radius:16px;background:var(--card)}
        iframe{display:block;width:100%;height:420px;border:1px solid var(--line);border-radius:16px;background:#14161c}
        .warn{color:var(--bad)}dt{font-weight:600}dd{margin:0 0 12px;color:var(--mute)}
        summary{cursor:pointer}pre{white-space:pre-wrap;font-size:13px;background:var(--card);border:1px solid var(--line);border-radius:12px;padding:16px}
        footer{margin-top:56px;padding-top:16px;border-top:1px solid var(--line);color:var(--mute);font-size:13px}
        @media print{body{padding:0;max-width:none}.box,.map,li{break-inside:avoid}details{display:none}}
        </style></head><body>
        <h1>\(title)</h1>
        <div class=meta>\(esc(DateFormatter.localizedString(from: idea.updated, dateStyle: .long, timeStyle: .none)))\(idea.origin.map { " · spun out of “\(esc($0))”" } ?? "")</div>
        """
        if let card = idea.card {
            if !card.summary.isEmpty { b += "<p class=lead>\(esc(card.summary))</p>" }
            if !card.claims.isEmpty {
                b += "<ul>" + card.claims.map { c in "<li>\(esc(c.text))" + (c.nodes.isEmpty ? "" : " <span class=muted>— rests on \(c.nodes.map(t).joined(separator: "; "))</span>") + "</li>" }.joined() + "</ul>"
            }
        }
        let total = idea.decidedCount + idea.openCount
        if total > 0 {
            b += "<div class=bar><i style=\"width:\(idea.decidedCount * 100 / total)%\"></i></div><div class=meta>\(idea.decidedCount) of \(total) decided</div>"
        }
        if let card = idea.card, let html = card.renderHTML {
            b += "<h2>What it could look like</h2><iframe sandbox srcdoc=\"\(esc(html))\" title=\"\(esc(card.stage ?? "mock"))\"></iframe>"
        }
        b += "<div class=grid><div class=box><h3>Decided</h3>" + items(s.decisions) { n in
            tag(n) + "<b>\(esc(n.title))</b>" + (n.answer.map { ": \(esc($0))" } ?? "")
                + (n.byAI ? " <span class=muted>(assumed by the AI, not yet reviewed)</span>" : "")
        } + "</div><div class=box><h3>Still open</h3>" + items(s.open) { tag($0) + "<b>\(esc($0.title))</b> <span class=muted>\(esc($0.detail))</span>" } + "</div></div>"
        if !idea.visible.isEmpty { b += "<h2>Map</h2>" + svgMap(idea) }
        if !s.issues.isEmpty {
            b += "<h2>Unresolved consequences</h2><ul>" + s.issues.map { "<li class=\"\($0.kind == .conflict ? "warn" : "")\">\(esc($0.message))</li>" }.joined() + "</ul>"
        }
        if let c = idea.combinations() { b += "<p class=muted>\(c.remaining) of \(c.total) option combinations remain consistent.</p>" }
        if !s.links.isEmpty {
            b += "<h2>Dependencies</h2><ul>" + s.links.map { "<li>\(t($0.from)) <b>\($0.kind.rawValue)</b> \(t($0.to)) <span class=muted>— \(esc($0.why)) (\($0.status.rawValue))</span></li>" }.joined() + "</ul>"
        }
        if let g = idea.card?.glossary, !g.isEmpty {
            b += "<h2>Glossary</h2><dl>" + g.map { "<dt>\(esc($0.term))</dt><dd>\(esc($0.definition))</dd>" }.joined() + "</dl>"
        }
        if !s.options.isEmpty { b += "<h2>Options still in play</h2>" + items(s.options) { "<b>\(esc($0.title))</b> <span class=muted>\(esc($0.detail))</span>" } }
        if !s.risks.isEmpty { b += "<h2>Risks</h2>" + items(s.risks) { "<b>\(esc($0.title))</b> <span class=muted>\(esc($0.detail))</span>" } }
        let mine = bridges.filter { $0.ideas.contains(idea.id) && !$0.dismissed }
        if !mine.isEmpty {
            b += "<h2>Bridges to other ideas</h2><ul>" + mine.map { br in
                let others = br.ideas.filter { $0 != idea.id }.compactMap { ideaTitles[$0] }.map(esc).joined(separator: ", ")
                return "<li><b>\(esc(br.question))</b> <span class=muted>(\(br.template.label) · \(br.status.label) · with \(others))</span><br>Might work: \(esc(br.whyItMightWork))<br>Might be wrong: \(esc(br.whyItMightBeWrong))"
                    + br.priorArt.filter { $0.url.lowercased().hasPrefix("http") }.map { "<br>Prior art: <a href=\"\(esc($0.url))\">\(esc($0.title))</a>" }.joined() + "</li>"
            }.joined() + "</ul>"
        }
        if !idea.archived.isEmpty { b += "<h2>Set aside</h2><p class=muted>" + idea.archived.map { esc($0.title) }.joined(separator: " · ") + "</p>" }
        if !s.sources.isEmpty { b += "<h2>Sources</h2><ul>" + s.sources.map { "<li><a href=\"\(esc($0))\">\(esc($0))</a></li>" }.joined() + "</ul>" }
        b += "<h2>For AI</h2><details><summary>Markdown version (paste into any AI)</summary><pre>\(esc(markdown(idea, bridges: bridges, ideaTitles: ideaTitles)))</pre></details><footer>Made with Thinktank</footer>"
        return b + "</body></html>"
    }

    static func svgMap(_ idea: Idea) -> String {
        let r = TreeLayout.run(idea, all: true)
        let pos = r.positions
        let comp = TreeLayout.root
        let items = idea.visible.filter { pos[$0.id] != nil }
        var minX = -comp.width / 2, maxX = comp.width / 2, minY = -comp.height / 2, maxY = comp.height / 2
        for it in items { if let p = pos[it.id], let sz = r.sizes[it.id] {
            minX = min(minX, p.x - sz.width / 2); maxX = max(maxX, p.x + sz.width / 2)
            minY = min(minY, p.y - sz.height / 2); maxY = max(maxY, p.y + sz.height / 2)
        } }
        let pad: CGFloat = 40
        let vb = "\(Int(minX - pad)) \(Int(minY - pad)) \(Int(maxX - minX + 2 * pad)) \(Int(maxY - minY + 2 * pad))"
        let colors: [NodeKind: String] = [.question: "#4f8cff", .option: "#2fbf7a", .constraint: "#e3a03a", .term: "#9b7bff", .risk: "#ef5a5a", .example: "#2bbfd1"]
        var svg = "<svg class=map viewBox=\"\(vb)\" role=img aria-label=\"Map of the idea\" xmlns=\"http://www.w3.org/2000/svg\" font-family=\"-apple-system,system-ui,sans-serif\">"
        for it in items {
            guard let (from, to) = TreeLayout.edge(it.id, parent: it.parent, in: r) else { continue }
            let c = colors[it.kind] ?? "#888"
            let mx = Int((from.x + to.x) / 2)
            svg += "<path d=\"M\(Int(from.x)) \(Int(from.y)) C\(mx) \(Int(from.y)) \(mx) \(Int(to.y)) \(Int(to.x)) \(Int(to.y))\" stroke=\"\(c)\" stroke-opacity=\".45\" stroke-width=\"2\" fill=\"none\"/>"
        }
        for l in idea.links where l.status != .rejected {
            guard let a = pos[l.from], let z = pos[l.to] else { continue }
            let c = l.kind == .excludes ? "#ef5a5a" : l.kind == .requires ? "#e3a03a" : "#9aa1ad"
            var d = "M\(Int(a.x)) \(Int(a.y)) L\(Int(z.x)) \(Int(z.y))"
            if a.x == z.x {   // same column: bow around the rows between them, as on the map
                let side: CGFloat = a.x < 0 ? -1 : 1, x = a.x + side * TreeLayout.nodeWidth / 2
                d = "M\(Int(x)) \(Int(a.y)) Q\(Int(x + side * TreeLayout.columnGap)) \(Int((a.y + z.y) / 2)) \(Int(x)) \(Int(z.y))"
            }
            svg += "<path d=\"\(d)\" stroke=\"\(c)\" stroke-dasharray=\"6 5\" stroke-width=\"2\" fill=\"none\"/>"
        }
        svg += "<rect x=\"\(Int(-comp.width / 2))\" y=\"\(Int(-comp.height / 2))\" width=\"\(Int(comp.width))\" height=\"\(Int(comp.height))\" rx=\"18\" fill=\"#23262f\"/>"
        svg += "<text x=\"0\" y=\"6\" text-anchor=\"middle\" fill=\"#fff\" font-size=\"15\" font-weight=\"600\">\(esc(idea.name.clipped(28)))</text>"
        for it in items {
            guard let p = pos[it.id], let sz = r.sizes[it.id] else { continue }
            let n = it
            let c = colors[n.kind] ?? "#888"
            let w = sz.width, h = sz.height
            let decided = n.clarity == .decided
            svg += "<rect x=\"\(Int(p.x - w / 2))\" y=\"\(Int(p.y - h / 2))\" width=\"\(Int(w))\" height=\"\(Int(h))\" rx=\"12\" fill=\"#1b1d26\" stroke=\"\(c)\" stroke-width=\"\(decided ? 2.5 : 1)\" \(n.clarity == .open ? "stroke-dasharray=\"5 4\"" : "")/>"
            let text = (decided ? "✓ " : "") + n.name.clipped(32)   // a row is one line, as on the map
            svg += "<text x=\"\(Int(p.x - w / 2 + 12))\" y=\"\(Int(p.y) + 5)\" fill=\"#e8eaf0\" font-size=\"13\"><title>\(esc(n.title))</title>\(esc(text))</text>"
        }
        return svg + "</svg><p class=meta>Solid border = decided · dashed border = open · dashed line = dependency (orange requires, red excludes, grey implies)</p>"
    }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
