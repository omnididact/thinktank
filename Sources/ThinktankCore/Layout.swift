import CoreGraphics
import Foundation

/// Two-sided tidy tree around the idea's root node: root branches alternate right and left, each depth is a
/// column, and every node owns a vertical band at least as tall as its children's bands.
/// Bands never intersect, so nodes can't overlap, and the same map always lays out the same way.
/// Branches the person isn't working in collapse into a "+N" pill instead of taking space.
enum TreeLayout {
    static let root = CGSize(width: 240, height: 36)   // the idea's own node at the centre
    static let nodeWidth: CGFloat = 250   // a row: mark, title, answer, marks
    static let rowHeight: CGFloat = 24
    static let columnGap: CGFloat = 40
    static let rowGap: CGFloat = 4

    struct Result: Equatable {
        var positions: [String: CGPoint] = [:]
        var sizes: [String: CGSize] = [:]
        var side: [String: CGFloat] = [:]       // +1 right of the root, -1 left
        var collapsed: [String: Int] = [:]      // shown node -> live descendants folded into its pill
    }

    /// Which branches are open. An explicit choice wins; otherwise a branch opens when it leads to the focus,
    /// holds something decided or flagged, or just grew this turn.
    static func expanded(_ idea: Idea, focus: String?, overrides: [String: Bool], all: Bool = false, issues: [Issue]? = nil) -> Set<String> {
        let flagged = Set((issues ?? idea.issues()).filter { $0.kind != .suggestion }.map(\.node))
        var open = Set<String>()
        if let f = focus { open.insert(f); open.formUnion(idea.ancestors(of: f)) }
        for n in idea.visible {
            if n.clarity == .decided || flagged.contains(n.id) { open.formUnion(idea.ancestors(of: n.id)) }
            if n.turn == idea.turns, let p = n.parent { open.insert(p) }
        }
        let parents = Set(idea.visible.compactMap(\.parent))
        var out = Set<String>()
        for id in parents where overrides[id] ?? (all || open.contains(id)) { out.insert(id) }
        // A sealed (complete) branch folds into its one summary row, unless the person opened it or is working in it.
        let focusTop = focus.map { idea.top(of: $0) }
        for id in idea.sealed where overrides[id] != true {
            let workingInside = focusTop == id && focus != id
            if !workingInside { out.remove(id) }
        }
        return out
    }

    /// Every node is one row; NodeView draws inside this box. The selected node acts in the dock, so it never grows here.
    static func size(_ n: ThoughtNode, flagged: Bool) -> CGSize { CGSize(width: nodeWidth, height: rowHeight) }

    static func run(_ idea: Idea, focus: String? = nil, overrides: [String: Bool] = [:], all: Bool = false, issues: [Issue]? = nil) -> Result {
        let live = idea.visible
        let liveIDs = Set(live.map(\.id))
        let issues = issues ?? idea.issues()
        let open = expanded(idea, focus: focus, overrides: overrides, all: all, issues: issues)
        let flagged = Set(issues.filter { $0.kind != .suggestion }.map(\.node))
        var kids: [String: [ThoughtNode]] = [:]
        for n in live { kids[n.parent.flatMap { liveIDs.contains($0) ? $0 : nil } ?? "root", default: []].append(n) }

        var r = Result()
        func shownKids(_ id: String) -> [ThoughtNode] { id == "root" || open.contains(id) ? kids[id] ?? [] : [] }
        for n in live { r.sizes[n.id] = size(n, flagged: flagged.contains(n.id)) }

        var bands: [String: CGFloat] = [:]
        func band(_ id: String) -> CGFloat {
            if let b = bands[id] { return b }
            let ks = shownKids(id)
            let span = ks.map { band($0.id) }.reduce(0, +) + rowGap * CGFloat(max(0, ks.count - 1))
            let b = max(r.sizes[id]?.height ?? 0, span)
            bands[id] = b
            return b
        }
        func place(_ n: ThoughtNode, depth: Int, side: CGFloat, top: CGFloat) {
            let b = band(n.id)
            let column = root.width / 2 + columnGap + nodeWidth / 2 + CGFloat(depth) * (nodeWidth + columnGap)
            r.positions[n.id] = CGPoint(x: side * column, y: top + b / 2)
            r.side[n.id] = side
            let ks = shownKids(n.id)
            if ks.isEmpty, let all = kids[n.id], !all.isEmpty {
                r.collapsed[n.id] = idea.descendants(of: n.id).filter(liveIDs.contains).count
            }
            let span = ks.map { band($0.id) }.reduce(0, +) + rowGap * CGFloat(max(0, ks.count - 1))
            var y = top + (b - span) / 2
            for k in ks { place(k, depth: depth + 1, side: side, top: y); y += band(k.id) + rowGap }
        }

        // Root branches alternate sides by creation order, so a branch never flips sides as the map grows.
        let roots = kids["root"] ?? []
        for side: CGFloat in [1, -1] {
            let mine = roots.enumerated().filter { ($0.offset % 2 == 0) == (side > 0) }.map(\.element)
            let total = mine.map { band($0.id) }.reduce(0, +) + rowGap * CGFloat(max(0, mine.count - 1))
            var y = -total / 2
            for n in mine { place(n, depth: 0, side: side, top: y); y += band(n.id) + rowGap }
        }
        return r
    }

    /// Where a node's tree edge attaches: the root or parent's outer edge to the node's inner edge.
    static func edge(_ id: String, parent: String?, in r: Result) -> (CGPoint, CGPoint)? {
        guard let p = r.positions[id], let s = r.side[id], let size = r.sizes[id] else { return nil }
        let to = CGPoint(x: p.x - s * size.width / 2, y: p.y)
        if let pid = parent, let pp = r.positions[pid], let ps = r.sizes[pid] {
            return (CGPoint(x: pp.x + s * ps.width / 2, y: pp.y), to)
        }
        return (CGPoint(x: s * root.width / 2, y: 0), to)
    }

    static func overlaps(_ r: Result) -> Int {
        let boxes = r.positions.map { id, p in CGRect(x: p.x - r.sizes[id]!.width / 2, y: p.y - r.sizes[id]!.height / 2,
                                                       width: r.sizes[id]!.width, height: r.sizes[id]!.height) }
        let comp = CGRect(x: -root.width / 2, y: -root.height / 2, width: root.width, height: root.height)
        var n = 0
        for i in boxes.indices {
            if boxes[i].intersects(comp) { n += 1 }
            for j in boxes.indices where j > i && boxes[i].intersects(boxes[j]) { n += 1 }
        }
        return n
    }

    /// Arrow-key movement: the nearest shown node in that direction, preferring ones straight ahead.
    static func neighbor(of id: String?, dx: CGFloat, dy: CGFloat, in r: Result) -> String? {
        let from = id.flatMap { r.positions[$0] } ?? .zero
        var best: (String, CGFloat)?
        for (other, p) in r.positions where other != id {
            let ahead = (p.x - from.x) * dx + (p.y - from.y) * dy
            guard ahead > 1 else { continue }
            let side = abs((p.x - from.x) * dy - (p.y - from.y) * dx)
            let score = ahead + side * 2.5
            if best == nil || score < best!.1 || (score == best!.1 && other < best!.0) { best = (other, score) }
        }
        return best?.0
    }
}
