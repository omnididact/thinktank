import XCTest
@testable import ThinktankCore

/// The three cheap tests from the plan. Opt-in, spends real subscription usage:
///   THINKTANK_EXPERIMENT=1 swift test --filter ExperimentTests
/// Optional: THINKTANK_EXP_MODEL (default claude-sonnet-5-5), THINKTANK_EXP_EFFORT (default low),
/// THINKTANK_EXP_SEEDS ("a|b|c"), THINKTANK_OUT (default ./experiments-out).
/// Writes results.json, blind rating sheets (sheet-*.html) and key.json. Open key.json only after rating.
/// Test 2 (link precision) lives in the app: confirm/reject links, Issues popover shows accuracy vs the 70% bar.
enum Experiment {
    /// 1 - mean pairwise Jaccard overlap of word sets. 1 = no shared words, 0 = identical.
    static func distinctness(_ texts: [String]) -> Double {
        let sets = texts.map { Set($0.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 2 }) }
        var total = 0.0, pairs = 0
        for i in sets.indices { for j in sets.indices where j > i {
            let u = sets[i].union(sets[j]).count
            total += u == 0 ? 1 : Double(sets[i].intersection(sets[j]).count) / Double(u); pairs += 1
        } }
        return pairs == 0 ? 0 : 1 - total / Double(pairs)
    }

    static func sheet(title: String, intro: String, blocks: [(label: String, items: [String])], scale: Bool) -> String {
        let body = blocks.enumerated().map { bi, b in
            let rows = b.items.enumerated().map { ii, t in
                let input = scale
                    ? (1...5).map { "<label><input type=radio name=r\(bi)_\(ii) value=\($0)>\($0)</label>" }.joined(separator: " ")
                    : "<input type=checkbox data-b='\(Brief.esc(b.label))'>"
                return "<li>\(input) \(Brief.esc(t))</li>"
            }.joined()
            return "<section><h2>\(Brief.esc(b.label))</h2><ul>\(rows)</ul></section>"
        }.joined()
        let tally = scale ? "" : """
        <button onclick="const c={};document.querySelectorAll('input[type=checkbox]').forEach(e=>{c[e.dataset.b]=(c[e.dataset.b]||0)+(e.checked?1:0)});document.getElementById('t').textContent=JSON.stringify(c)">Tally keeps</button><pre id=t></pre>
        """
        return """
        <!doctype html><meta charset=utf-8><title>\(Brief.esc(title))</title>
        <style>body{font:15px system-ui;max-width:760px;margin:40px auto;padding:0 16px}li{margin:6px 0;list-style:none}section{border-top:1px solid #8884;margin-top:20px}</style>
        <h1>\(Brief.esc(title))</h1><p>\(Brief.esc(intro))</p>\(body)\(tally)
        """
    }
}

final class ExperimentMetricTests: XCTestCase {
    func testDistinctness() {
        XCTAssertEqual(Experiment.distinctness(["voice input mode", "voice input mode"]), 0)
        XCTAssertEqual(Experiment.distinctness(["voice input mode", "slash palette commands"]), 1)
        XCTAssertGreaterThan(Experiment.distinctness(["a b c ddd eee", "ddd fff"]), 0.5)
    }

    func testSheetEscapesText() {
        let html = Experiment.sheet(title: "T", intro: "i", blocks: [("List 1", ["<script>x</script>"])], scale: false)
        XCTAssertFalse(html.contains("<script>x"))
    }
}

final class ExperimentTests: XCTestCase {
    struct Arm: Codable { var seed: String; var arm: String; var titles: [String]; var seconds: Double; var cost: Double?; var scouts: Int; var distinctness: Double }
    struct BridgeArm: Codable { var arm: String; var questions: [String]; var kept: Int; var seconds: Double; var cost: Double? }

    func testRunAll() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["THINKTANK_EXPERIMENT"] == "1")
        let model = env["THINKTANK_EXP_MODEL"] ?? "claude-sonnet-5-5"
        let effort = env["THINKTANK_EXP_EFFORT"] ?? "low"
        let seeds = (env["THINKTANK_EXP_SEEDS"] ?? "a chat composer for my app|a voice assistant for the kitchen|a habit tracker for a small team")
            .split(separator: "|").map(String.init)
        let out = URL(fileURLWithPath: env["THINKTANK_OUT"] ?? "experiments-out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let cli = ClaudeCLI(workDir: FileManager.default.temporaryDirectory.appendingPathComponent("tt-exp"))

        // Test 1: one verbalized-sampling call vs parallel lens scouts, same seed, same model.
        var arms: [Arm] = [], quickIdeas: [Idea] = []
        for seed in seeds {
            for deep in [false, true] {
                var idea = Idea(title: seed)
                let scoutLog = LockedBuffer()
                let start = Date()
                let r = try await cli.run(ThinkRequest(model: model, effort: effort,
                                                       prompt: Prompt.user(idea, .seed(seed), depth: deep ? .deep : .quick, lenses: Prompt.defaultLenses),
                                                       deep: deep)) { if case .scoutStarted(let id, _) = $0 { scoutLog.append(Data((id + "\n").utf8)) } }
                let scouts = Set(scoutLog.string.split(separator: "\n"))
                idea.merge(try StreamParser.decodeTurn(r))
                let titles = idea.nodes.map { "\($0.title) — \($0.detail)" }
                arms.append(Arm(seed: seed, arm: deep ? "scouts" : "single", titles: titles, seconds: Date().timeIntervalSince(start),
                                cost: r.cost, scouts: scouts.count, distinctness: Experiment.distinctness(titles)))
                if !deep { quickIdeas.append(idea) }
                print("T1", seed, deep ? "scouts" : "single", titles.count, "nodes", String(format: "%.0fs", Date().timeIntervalSince(start)), "scouts:", scouts.count)
            }
        }

        // Test 3: structured bridge templates vs free prompting on the same two ideas.
        var bridgeArms: [BridgeArm] = []
        let pair = Array(quickIdeas.prefix(2))
        for (arm, system) in [("templates", BridgePrompt.system), ("free", BridgePrompt.freeSystem)] {
            let start = Date()
            let r = try await cli.run(ThinkRequest(model: model, effort: effort, prompt: BridgePrompt.user(pair),
                                                   system: system, schema: BridgePrompt.schema)) { _ in }
            let raw = try StreamParser.decode(BridgeResult.self, r)
            let kept = BridgePrompt.bridges(from: raw, ideas: pair).bridges
            bridgeArms.append(BridgeArm(arm: arm, questions: raw.bridges.map(\.question), kept: kept.count,
                                        seconds: Date().timeIntervalSince(start), cost: r.cost))
            print("T3", arm, raw.bridges.count, "bridges,", kept.count, "kept after provenance filter")
        }

        // Blind sheets: arm order shuffled per seed, labels neutral; the key goes in a separate file.
        var key: [String: String] = [:]
        var blocks: [(label: String, items: [String])] = []
        for seed in seeds {
            for (n, a) in arms.filter({ $0.seed == seed }).shuffled().enumerated() {
                let label = "\(seed) · List \(n + 1)"
                key[label] = a.arm; blocks.append((label, a.titles))
            }
        }
        let bridgeItems = bridgeArms.flatMap { a in a.questions.map { (a.arm, $0) } }.shuffled()
        for (i, b) in bridgeItems.enumerated() { key["Bridge \(i + 1)"] = b.0 }

        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        struct Results: Codable { var model: String; var effort: String; var arms: [Arm]; var bridges: [BridgeArm] }
        try enc.encode(Results(model: model, effort: effort, arms: arms, bridges: bridgeArms)).write(to: out.appendingPathComponent("results.json"))
        try enc.encode(key).write(to: out.appendingPathComponent("key.json"))
        try Experiment.sheet(title: "Which list would you keep more from?",
                             intro: "Tick every node you would keep. Don't open key.json until you're done. Then press Tally.",
                             blocks: blocks, scale: false).write(to: out.appendingPathComponent("sheet-scouts.html"), atomically: true, encoding: .utf8)
        try Experiment.sheet(title: "Would you explore this bridge?",
                             intro: "Rate each 1 (no) to 5 (yes, now). Ideas: \(pair.map(\.title).joined(separator: " + ")). Key in key.json.",
                             blocks: bridgeItems.enumerated().map { ("Bridge \($0.offset + 1)", [$0.element.1]) },
                             scale: true).write(to: out.appendingPathComponent("sheet-bridges.html"), atomically: true, encoding: .utf8)
        print("Wrote", out.path)
        XCTAssertEqual(arms.count, seeds.count * 2)
    }
}
