import CoreGraphics
import XCTest
@testable import ThinktankCore

func turn(_ nodes: [NewNode], links: [NewLink] = [], claims: [Claim] = []) -> TurnResult {
    TurnResult(nodes: nodes, links: links, card: Card(title: "T", summary: "S", claims: claims))
}
func n(_ id: String, _ parent: String = "root", _ kind: NodeKind = .option, importance: Int = 3) -> NewNode {
    NewNode(id: id, parent: parent, kind: kind, title: "title \(id)", importance: importance)
}

final class GraphTests: XCTestCase {
    func testMergePrefixesIdsAndResolvesParentsLinksAndClaims() {
        var idea = Idea(title: "x")
        idea.merge(turn([n("n1"), n("n2", "n1", .question)], links: [NewLink(from: "n1", to: "n2", kind: .requires, why: "w")],
                        claims: [Claim(text: "c", nodes: ["n1", "ghost"])]))
        idea.merge(turn([n("n1", "t1-n2", .risk), n("n2", "ghost")],
                        links: [NewLink(from: "n1", to: "t1-n1", kind: .excludes, why: "w"), NewLink(from: "ghost", to: "n1", kind: .implies, why: "w")]))
        XCTAssertEqual(idea.nodes.map(\.id), ["t1-n1", "t1-n2", "t2-n1", "t2-n2"])
        XCTAssertEqual(idea.node("t2-n1")?.parent, "t1-n2")
        XCTAssertNil(idea.node("t2-n2")?.parent, "unknown parent falls back to the composer")
        XCTAssertEqual(idea.links.map(\.id), ["t1-n1>requires>t1-n2", "t2-n1>excludes>t1-n1"], "unresolvable link dropped")
        XCTAssertEqual(idea.card?.claims, [], "the card is replaced each turn")
    }

    func testClaimsResolveToPrefixedIds() {
        var idea = Idea(title: "x")
        idea.merge(turn([n("n1")], claims: [Claim(text: "c", nodes: ["n1", "ghost"])]))
        XCTAssertEqual(idea.card?.claims.first?.nodes, ["t1-n1"])
    }

    func testRejectedLinkIsNotResurrected() {
        var idea = Idea(title: "x")
        idea.merge(turn([n("a"), n("b")], links: [NewLink(from: "a", to: "b", kind: .requires, why: "w")]))
        idea.setLink("t1-a>requires>t1-b", .rejected)
        idea.merge(turn([], links: [NewLink(from: "t1-a", to: "t1-b", kind: .requires, why: "again")]))
        XCTAssertEqual(idea.links.count, 1)
        XCTAssertEqual(idea.links[0].status, .rejected)
    }

    func testArchiveCascadesAndRestoreRevivesAncestors() {
        var idea = Idea(title: "x")
        idea.merge(turn([n("a"), n("b", "a"), n("c", "b")]))
        idea.archive("t1-a")
        XCTAssertTrue(idea.nodes.allSatisfy { $0.state == .archived })
        idea.restore("t1-c")
        XCTAssertTrue(idea.nodes.allSatisfy { $0.state == .active })
    }

    func testNarrowKeepsKeptAnsweredAndTheirAncestors() {
        var idea = Idea(title: "x")
        idea.merge(turn([n("a"), n("b", "a"), n("c"), n("d", "b"), n("q", "root", .question)]))
        XCTAssertEqual(idea.narrow(), 0, "nothing kept means nothing fades")
        idea.toggleKeep("t1-b"); idea.setAnswer("t1-q", "yes")
        XCTAssertEqual(idea.narrow(), 2)
        XCTAssertEqual(idea.node("t1-a")?.state, .active)
        XCTAssertEqual(idea.node("t1-q")?.state, .active, "answered questions stay")
        XCTAssertEqual(idea.node("t1-c")?.state, .archived)
        XCTAssertEqual(idea.node("t1-d")?.state, .archived)
    }

    func testClarity() {
        var idea = Idea(title: "x")
        idea.merge(turn([n("q", "root", .question), n("o"), n("t", "root", .term)]))
        XCTAssertEqual(idea.node("t1-q")?.clarity, .open)
        XCTAssertEqual(idea.node("t1-o")?.clarity, .candidate)
        idea.setAnswer("t1-t", "  a word  ")
        XCTAssertEqual(idea.node("t1-t")?.answer, "a word")
        XCTAssertEqual(idea.node("t1-t")?.clarity, .decided)
        idea.setAnswer("t1-t", "   ")
        XCTAssertNil(idea.node("t1-t")?.answer)
        XCTAssertEqual(idea.openCount, 2)
    }

    func testDigestCarriesAnswersLinksRejectionsIssuesAndCorrections() {
        var idea = Idea(title: "x")
        idea.merge(turn([n("a"), n("b", "root", .question), n("c")],
                        links: [NewLink(from: "a", to: "b", kind: .requires, why: "because"), NewLink(from: "a", to: "c", kind: .implies, why: "w")]))
        idea.toggleKeep("t1-a"); idea.setAnswer("t1-b", "nope"); idea.setLink("t1-a>implies>t1-c", .rejected)
        idea.archive("t1-c"); idea.corrections = ["wrong claim"]
        let d = idea.digest()
        XCTAssertTrue(d.contains("USER ANSWER: nope"))
        XCTAssertTrue(d.contains("t1-a requires t1-b (proposed) — because"))
        XCTAssertTrue(d.contains("LINKS THE USER REJECTED"))
        XCTAssertTrue(d.contains("FADED NODES"))
        XCTAssertTrue(d.contains("- wrong claim"))
    }

    func testOldSavedIdeaStillDecodes() throws {
        let old = #"{"id":"6F1A2B3C-0000-0000-0000-000000000001","title":"old","created":"2026-12-21T09:00:00Z","updated":"2026-12-21T09:00:00Z","nodes":[{"id":"t1-n1","kind":"option","title":"a","detail":"","state":"kept","turn":1}],"turns":1}"#
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let idea = try d.decode(Idea.self, from: Data(old.utf8))
        XCTAssertEqual(idea.nodes.first?.importance, 3)
        XCTAssertTrue(idea.links.isEmpty)
        XCTAssertEqual(idea.kept.count, 1)
    }
}

final class ConsequenceTests: XCTestCase {
    private func idea(_ links: [NewLink]) -> Idea {
        var i = Idea(title: "x")
        i.merge(turn([n("a"), n("b", "root", .question), n("c"), n("d")], links: links))
        return i
    }

    func testRequiresFlagsUndecidedThenClearsWhenDecidedOrUnkept() {
        var i = idea([NewLink(from: "a", to: "b", kind: .requires, why: "w")])
        XCTAssertTrue(i.issues().isEmpty, "nothing kept, nothing implied")
        i.toggleKeep("t1-a")
        XCTAssertEqual(i.issues().map(\.kind), [.needsDecision])
        XCTAssertEqual(i.issues().first?.node, "t1-b")
        i.setAnswer("t1-b", "decided")
        XCTAssertTrue(i.issues().isEmpty)
        i.setAnswer("t1-b", nil); i.toggleKeep("t1-a")
        XCTAssertTrue(i.issues().isEmpty, "un-keeping withdraws the consequence")
    }

    func testRequiresOnArchivedIsAConflict() {
        var i = idea([NewLink(from: "a", to: "b", kind: .requires, why: "w")])
        i.toggleKeep("t1-a"); i.archive("t1-b")
        XCTAssertEqual(i.issues().map(\.kind), [.conflict])
    }

    func testExcludesBothKeptAndRejectedLinksIgnored() {
        var i = idea([NewLink(from: "a", to: "c", kind: .excludes, why: "w"), NewLink(from: "a", to: "d", kind: .implies, why: "w")])
        i.toggleKeep("t1-a")
        XCTAssertEqual(i.issues().map(\.kind), [.suggestion])
        i.toggleKeep("t1-c")
        XCTAssertEqual(Set(i.issues().map(\.kind)), [.conflict, .suggestion])
        i.setLink("t1-a>excludes>t1-c", .rejected)
        XCTAssertEqual(i.issues().map(\.kind), [.suggestion])
    }

    func testCombinationsPruneByExcludesRequiresAndKept() {
        var i = Idea(title: "x")
        // two dimensions: under p (a1,a2,a3) and under q (b1,b2)
        i.merge(turn([n("p", "root", .question), n("q", "root", .question),
                      n("a1", "p"), n("a2", "p"), n("a3", "p"), n("b1", "q"), n("b2", "q")],
                     links: [NewLink(from: "a1", to: "b2", kind: .excludes, why: "w"),
                             NewLink(from: "a2", to: "b1", kind: .requires, why: "w")]))
        XCTAssertEqual(i.combinations()?.total, 6)
        XCTAssertEqual(i.combinations()?.remaining, 4)   // drops a1+b2, a2+b2
        i.toggleKeep("t1-a3")
        XCTAssertEqual(i.combinations()?.remaining, 2)
        var single = Idea(title: "y"); single.merge(turn([n("x")]))
        XCTAssertNil(single.combinations())
    }

    func testLinkAccuracy() {
        var i = idea([NewLink(from: "a", to: "b", kind: .requires, why: "w"), NewLink(from: "a", to: "c", kind: .implies, why: "w")])
        XCTAssertNil(i.linkAccuracy)
        i.setLink("t1-a>requires>t1-b", .confirmed); i.setLink("t1-a>implies>t1-c", .rejected)
        i.addLink(from: "t1-c", to: "t1-d", kind: .requires, why: "mine")
        XCTAssertEqual(i.linkAccuracy?.confirmed, 1)
        XCTAssertEqual(i.linkAccuracy?.judged, 2, "user-made links don't count toward model accuracy")
    }
}

final class LayoutTests: XCTestCase {
    /// Replay random growth, with and without a focused card: never an overlap, always deterministic.
    func testTreeNeverOverlapsAndIsDeterministic() {
        let titles = ["Short", "A medium length title here", "A rather long node title that wraps onto three lines easily"]
        for seed in 0..<6 {
            var i = Idea(title: "x")
            for t in 1...6 {
                let parents = ["root"] + i.visible.map(\.id)
                let parent = parents[(seed * 7 + t * 3) % parents.count]
                i.merge(TurnResult(nodes: (1...(3 + (seed + t) % 4)).map { k in
                    NewNode(id: "n\(k)", parent: t == 1 ? "root" : parent, kind: k % 2 == 0 ? .question : .option,
                            title: titles[(k + t) % 3], detail: String(repeating: "detail ", count: k * 8), choices: ["a", "b"])
                }, card: Card(title: "", summary: "")))
                if t % 2 == 0 { i.toggleKeep(i.nodes[(seed + t) % i.nodes.count].id) }
                let focus = i.nodes[(seed * 3 + t) % i.nodes.count].id
                for (f, all) in [(nil, false), (focus, false), (nil, true)] as [(String?, Bool)] {
                    let r = TreeLayout.run(i, focus: f, all: all)
                    XCTAssertEqual(TreeLayout.overlaps(r), 0, "seed \(seed) turn \(t) focus \(f ?? "-") all \(all)")
                    XCTAssertEqual(r, TreeLayout.run(i, focus: f, all: all))
                }
            }
        }
    }

    func testBranchesCollapseUnlessFocusedDecidedNewOrOpened() {
        var i = Idea(title: "x")
        i.merge(turn([n("r1"), n("r2"), n("r3")]))
        i.merge(turn([n("a", "t1-r1"), n("b", "t1-r1"), n("c", "a")]))
        i.merge(turn([n("d", "t1-r2")]))
        var r = TreeLayout.run(i)
        XCTAssertNil(r.positions["t2-a"], "an old branch nobody is working in folds away")
        XCTAssertEqual(r.collapsed["t1-r1"], 3)
        XCTAssertNotNil(r.positions["t3-d"], "the branch that just grew stays open")
        XCTAssertNotNil(TreeLayout.run(i, focus: "t1-r1").positions["t2-a"], "focus opens it")
        XCTAssertNil(TreeLayout.run(i, focus: "t1-r1", overrides: ["t1-r1": false]).positions["t2-a"], "the person's choice wins")
        i.toggleKeep("t2-c")
        r = TreeLayout.run(i)
        XCTAssertNotNil(r.positions["t2-c"], "a decided node is never hidden")
        XCTAssertNil(r.positions["t3-d"].flatMap { _ in TreeLayout.run(i, overrides: ["t1-r2": false]).positions["t3-d"] })
    }

    func testRootBranchesAlternateSidesAndKeepThem() {
        var i = Idea(title: "x")
        i.merge(turn([n("r1"), n("r2"), n("r3")]))
        let before = TreeLayout.run(i)
        XCTAssertEqual([before.side["t1-r1"], before.side["t1-r2"], before.side["t1-r3"]], [1, -1, 1])
        i.merge(turn([n("r4"), n("x", "t1-r1")]))
        let after = TreeLayout.run(i)
        XCTAssertEqual(after.side["t1-r2"], -1)
        XCTAssertEqual(after.side["t2-x"], 1, "children grow outward on their branch's side")
        XCTAssertGreaterThan(after.positions["t2-x"]!.x, after.positions["t1-r1"]!.x)
    }

    func testArrowKeysMoveSpatially() {
        var i = Idea(title: "x")
        i.merge(turn([n("r1"), n("r2"), n("r3")]))
        i.merge(turn([n("a", "t1-r1")]))
        let r = TreeLayout.run(i)
        XCTAssertEqual(TreeLayout.neighbor(of: "t1-r1", dx: 1, dy: 0, in: r), "t2-a")
        XCTAssertEqual(TreeLayout.neighbor(of: "t2-a", dx: -1, dy: 0, in: r), "t1-r1")
        XCTAssertEqual(TreeLayout.neighbor(of: "t1-r1", dx: 0, dy: 1, in: r), "t1-r3")
        XCTAssertEqual(TreeLayout.neighbor(of: "t1-r1", dx: -1, dy: 0, in: r), "t1-r2", "left crosses the composer")
        XCTAssertNil(TreeLayout.neighbor(of: "t2-a", dx: 1, dy: 0, in: r))
    }
}

final class LiveProgressTests: XCTestCase {
    func testDraftParserReturnsOnlyCompleteNodes() {
        let full = #"{"nodes":[{"id":"n1","parent":"root","kind":"question","title":"Who {really} sends?","detail":"a \"quoted\" } brace","importance":1,"lens":"","choices":["Me"]},{"id":"n2","parent":"n1","kind":"option","title":"Team","detail":"","importance":2,"lens":"","choices":[]}],"links":[],"card":{"title":"x"#
        var seen: [Int] = []
        for cut in stride(from: 0, through: full.count, by: 7) { seen.append(DraftParser.nodes(in: String(full.prefix(cut))).count) }
        XCTAssertEqual(seen.last, 2)
        XCTAssertEqual(seen, seen.sorted(), "nodes only ever appear, never flicker away")
        XCTAssertEqual(DraftParser.nodes(in: full).map(\.title), ["Who {really} sends?", "Team"], "braces and quotes inside strings don't confuse it")
        XCTAssertTrue(DraftParser.writingCard(full))
        XCTAssertFalse(DraftParser.writingCard(String(full.prefix(40))))
    }

    func testParserReadsPartialMessagesFromTheMainThreadOnly() {
        let start = #"{"type":"stream_event","event":{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"t","name":"StructuredOutput","input":{}}},"parent_tool_use_id":null}"#
        let delta = #"{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"no"}},"parent_tool_use_id":null}"#
        let text = #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Here"}},"parent_tool_use_id":null}"#
        let scout = #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"x"}},"parent_tool_use_id":"agent1"}"#
        let think = #"{"type":"system","subtype":"thinking_tokens","estimated_tokens":50,"estimated_tokens_delta":50}"#
        let search = #"{"type":"stream_event","event":{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"w","name":"WebSearch","input":{}}},"parent_tool_use_id":null}"#
        var parser = StreamParser()
        XCTAssertEqual(parser.parse(delta), [], "only the answer's own block is the answer")
        XCTAssertEqual(parser.parse(start), [.answerStarted])
        XCTAssertEqual(parser.parse(delta), [.answer("{\"no")])
        XCTAssertEqual(parser.parse(search), [.status("Searching: the web")])
        XCTAssertEqual(parser.parse(delta), [], "another tool took over that block")
        XCTAssertEqual(parser.parse(text), [.textDelta("Here")])
        XCTAssertEqual(parser.parse(scout), [])
        XCTAssertEqual(parser.parse(think), [.thinkingTokens(50)])
        XCTAssertTrue(ClaudeCLI.arguments(for: ThinkRequest(model: "m", effort: "low", prompt: "p")).contains("--include-partial-messages"))
    }

    func testSchemaAsksForNodesFirstAndStillParses() throws {
        XCTAssertTrue(Prompt.schema.hasPrefix(#"{"additionalProperties":false,"properties":{"nodes""#))
        let obj = try JSONSerialization.jsonObject(with: Data(Prompt.schema.utf8)) as? [String: Any]
        XCTAssertEqual((obj?["required"] as? [String])?.sorted(), ["card", "lenses", "links", "nodes", "relabel", "settle"])
    }
}

final class DecisionTests: XCTestCase {
    func testNextDecisionOrder() {
        var i = Idea(title: "x")
        i.merge(turn([n("q", "root", .question, importance: 1), n("a"), n("b"), n("c"), n("risk", "root", .risk, importance: 4)],
                     links: [NewLink(from: "a", to: "b", kind: .excludes, why: "w")]))
        i.toggleKeep("t1-a"); i.toggleKeep("t1-b")
        XCTAssertEqual(i.nextDecision()?.node, "t1-b", "a conflict comes first")
        i.toggleKeep("t1-b")
        XCTAssertEqual(i.nextDecision()?.node, "t1-q", "then the question the model ranked as shaping everything")
        i.setAnswer("t1-q", "yes")
        i.merge(turn([n("x", "t1-q"), n("y", "t1-q"), n("z", "t1-q")]))
        XCTAssertEqual(i.nextDecision()?.node, "t1-q", "then the largest open option set, via its parent")
        i.toggleKeep("t2-x")
        XCTAssertEqual(i.nextDecision()?.node, "t1-risk")
        i.toggleKeep("t1-risk")
        XCTAssertNil(i.nextDecision())
    }

    func testChoicesSurviveDecodeAndMerge() throws {
        let json = #"{"id":"n1","parent":"root","kind":"question","title":"Who?","detail":"","importance":1,"lens":"","choices":[" Me ","","Team","A","B","C"]}"#
        let node = try JSONDecoder().decode(NewNode.self, from: Data(json.utf8))
        XCTAssertEqual(node.choices, ["Me", "Team", "A", "B"])
        var i = Idea(title: "x"); i.merge(turn([node]))
        XCTAssertEqual(i.node("t1-n1")?.choices, ["Me", "Team", "A", "B"])
        XCTAssertTrue(Prompt.schema.contains("\"choices\"") && Prompt.schema.contains("\"multi\""))
        let multi = try JSONDecoder().decode(NewNode.self, from: Data(#"{"id":"n1","parent":"root","kind":"question","title":"Which?","multi":true}"#.utf8))
        XCTAssertTrue(multi.multi)
    }
}

final class ParserTests: XCTestCase {
    func testRealSubagentStreamYieldsScoutLifecycle() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("subagent-stream.jsonl")
        var parser = StreamParser()
        let events = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").flatMap { parser.parse(String($0)) }
        let started = events.compactMap { if case .scoutStarted(let id, let lens) = $0 { return (id, lens) } else { return nil } }
        XCTAssertEqual(started.count, 2)
        XCTAssertTrue(started[0].1.contains("skeptic"), started[0].1)
        let finished = Set(events.compactMap { if case .scoutFinished(let id) = $0 { return id } else { return nil } })
        XCTAssertEqual(finished, Set(started.map(\.0)))
        XCTAssertTrue(events.contains { if case .result(let r) = $0 { return !r.isError } else { return false } })
    }

    func testScoutStatusAndMainStatus() {
        var parser = StreamParser()
        let sub = #"{"type":"assistant","parent_tool_use_id":"toolu_X","message":{"content":[{"type":"tool_use","name":"WebSearch","input":{"query":"q"}}]}}"#
        XCTAssertEqual(parser.parse(sub), [.scoutStatus(id: "toolu_X", status: "Searching: q")])
        let two = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"A","name":"Agent","input":{"description":"Lens: Skeptic"}},{"type":"tool_use","id":"B","name":"Task","input":{"description":"Analogy"}}]}}"#
        XCTAssertEqual(parser.parse(two), [.scoutStarted(id: "A", lens: "Skeptic"), .scoutStarted(id: "B", lens: "Analogy")])
        XCTAssertEqual(parser.parse("not json"), [])
    }

    func testResultDecodesTurnAndToleratesBadKinds() throws {
        var parser = StreamParser()
        let line = #"{"type":"result","subtype":"success","is_error":false,"session_id":"s1","result":"","structured_output":{"nodes":[{"id":"n1","parent":"root","kind":"wat","title":"t","detail":"d","importance":9,"lens":""}],"links":[{"from":"n1","to":"n2","kind":"needs","why":"w"}],"lenses":["A"],"card":{"title":"C","summary":"S","glossary":[],"claims":[],"stage":"","render_html":null}}}"#
        guard case .result(let info) = parser.parse(line).first else { return XCTFail() }
        let t = try StreamParser.decodeTurn(info)
        XCTAssertEqual(t.nodes[0].kind, .option)
        XCTAssertEqual(t.nodes[0].importance, 5)
        XCTAssertNil(t.nodes[0].lens)
        XCTAssertEqual(t.links[0].kind, .implies)
        XCTAssertNil(t.card.stage)
        XCTAssertThrowsError(try StreamParser.decodeTurn(ResultInfo(sessionID: nil, isError: false, text: "sorry", structured: nil, cost: nil)))
    }

    func testSchemasAreValidJSON() throws {
        for s in [Prompt.schema, BridgePrompt.schema, Prompt.agents(model: "m")] {
            XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any])
        }
    }

    func testDeepPromptNamesLensesAndQuickDoesNot() {
        let i = Idea(title: "x")
        XCTAssertTrue(Prompt.user(i, .seed("x"), depth: .deep, lenses: ["A", "B"]).contains("LENSES: A, B"))
        XCTAssertFalse(Prompt.user(i, .seed("x")).contains("DEEP MODE"))
    }
}

final class BridgeTests: XCTestCase {
    func testBridgesNeedProvenanceInTwoIdeasAndEvidenceForPriorArt() {
        var a = Idea(title: "A"); a.merge(turn([n("x")]))
        var b = Idea(title: "B"); b.merge(turn([n("y")]))
        typealias I = BridgeResult.Item
        let good = I(question: "What if?", template: .transfer, sources: [.init(idea: "A", node: "t1-x"), .init(idea: "b", node: "t1-y")],
                     why_it_might_work: "w", why_it_might_be_wrong: "r", prior_art: [PriorArt(title: "t", url: "notaurl")],
                     counterexample: "c", status: .priorArt)
        var oneSided = good; oneSided.sources = [.init(idea: "A", node: "t1-x"), .init(idea: "B", node: "ghost")]
        let r = BridgePrompt.bridges(from: BridgeResult(profiles: [.init(idea: "A", purpose: "p", mechanisms: [], offers: [], needs: [])],
                                                        bridges: [good, oneSided]), ideas: [a, b])
        XCTAssertEqual(r.bridges.count, 1, "a bridge citing only one real idea is dropped")
        XCTAssertEqual(r.bridges[0].status, .hypothesis, "prior-art claim without a real URL is downgraded")
        XCTAssertEqual(r.bridges[0].sources.map(\.title), ["title x", "title y"])
        XCTAssertEqual(r.profiles[a.id]?.purpose, "p")
    }

    func testBridgePromptListsIdeasByLetter() {
        var a = Idea(title: "Alpha"); a.merge(turn([n("x")]))
        let p = BridgePrompt.user([a, Idea(title: "Beta")])
        XCTAssertTrue(p.contains("IDEA A: Alpha")); XCTAssertTrue(p.contains("t1-x | option")); XCTAssertTrue(p.contains("IDEA B: Beta"))
    }
}

final class BriefTests: XCTestCase {
    func testBriefOrganizesEverythingAndEscapes() {
        var i = Idea(title: "x")
        var t = turn([n("a"), n("q", "root", .question), NewNode(id: "r", parent: "root", kind: .risk, title: "<risk>", detail: "see https://example.com/x.")],
                     links: [NewLink(from: "a", to: "q", kind: .requires, why: "because")], claims: [Claim(text: "It does A", nodes: ["a"])])
        t.card.glossary = [GlossaryEntry(term: "Term", definition: "Def")]
        t.card.renderHTML = "<b>hi</b>"; t.card.stage = "wireframe"
        i.merge(t)
        i.toggleKeep("t1-a")
        let other = UUID()
        let bridge = Bridge(ideas: [i.id, other], question: "What if B?", template: .blend, sources: [], whyItMightWork: "w",
                            whyItMightBeWrong: "r", priorArt: [], counterexample: "", status: .hypothesis)
        let md = Brief.markdown(i, bridges: [bridge], ideaTitles: [other: "Other idea"])
        for s in ["# T", "## Decisions", "**title a**", "## Open questions", "requires deciding", "## Dependencies",
                  "**Term**: Def", "```mermaid", "-. requires .->", "What if B?", "with Other idea", "https://example.com/x", "It does A _(rests on: title a)_"] {
            XCTAssertTrue(md.contains(s), "markdown missing \(s)")
        }
        let html = Brief.html(i, bridges: [bridge], ideaTitles: [other: "Other idea"])
        XCTAssertTrue(html.contains("<svg"))
        XCTAssertTrue(html.contains("&lt;risk&gt;"))
        XCTAssertFalse(html.contains("<risk>"))
        XCTAssertTrue(html.contains("<iframe sandbox srcdoc=\"&lt;b&gt;hi&lt;/b&gt;\""))
    }
}

final class StoreTests: XCTestCase {
    func testRoundTripListOrderDeleteCorruptFileAndTerritory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("ideas")
        let store = IdeaStore(dir: dir)
        var a = Idea(title: "a"); a.merge(turn([n("n", "root", .term)]))
        var b = Idea(title: "b"); b.updated = a.updated.addingTimeInterval(10)
        try store.save(a); try store.save(b)
        try Data("{oops".utf8).write(to: dir.appendingPathComponent("junk.json"))
        XCTAssertEqual(store.list().map(\.title), ["b", "a"])
        store.delete(a.id)
        XCTAssertEqual(store.list().map(\.title), ["b"])
        XCTAssertEqual(store.loadTerritory(), Territory())
        var t = Territory()
        t.bridges = [Bridge(ideas: [a.id, b.id], question: "q", template: .blend, sources: [], whyItMightWork: "", whyItMightBeWrong: "",
                            priorArt: [], counterexample: "", status: .survived, created: Date(timeIntervalSince1970: 1_800_000_000))]
        t.profiles[a.id] = IdeaProfile(purpose: "p", mechanisms: ["m"], offers: [], needs: [])
        try store.saveTerritory(t)
        XCTAssertEqual(store.loadTerritory(), t)
    }
}

final class RunnerTests: XCTestCase {
    func testArguments() {
        let quick = ClaudeCLI.arguments(for: ThinkRequest(model: "m", effort: "high", prompt: "p", resume: "sess"))
        XCTAssertEqual(quick[quick.firstIndex(of: "--model")! + 1], "m")
        XCTAssertEqual(quick[quick.firstIndex(of: "--resume")! + 1], "sess")
        XCTAssertFalse(quick.contains("--agents"))
        XCTAssertFalse(quick.contains("p"), "the prompt travels over stdin")
        let deep = ClaudeCLI.arguments(for: ThinkRequest(model: "m", effort: "low", prompt: "p", deep: true))
        XCTAssertTrue(deep.contains("--agents"))
        XCTAssertTrue(deep[deep.firstIndex(of: "--allowedTools")! + 1].hasSuffix("Agent"))
        XCTAssertFalse(quick[quick.firstIndex(of: "--allowedTools")! + 1].contains("Read"), "an allowed Read reaches every file on the Mac")
        XCTAssertTrue(quick[quick.firstIndex(of: "--disallowedTools")! + 1].contains("Bash"))
        // The person's own skills and connected services stay out of every turn.
        XCTAssertTrue(quick.contains("--strict-mcp-config") && quick.contains("--disable-slash-commands"))
        XCTAssertEqual(quick[quick.firstIndex(of: "--tools")! + 1], "WebSearch,WebFetch")
        XCTAssertEqual(deep[deep.firstIndex(of: "--tools")! + 1], "WebSearch,WebFetch,Agent")
    }

    func testAToolThatQuitsWithoutReadingItsPromptIsAnError() async throws {
        setenv("THINKTANK_CLAUDE", try fakeClaude("exec 0<&-; echo nope >&2; exit 1").path, 1); defer { unsetenv("THINKTANK_CLAUDE") }
        let huge = String(repeating: "x", count: 2_000_000)   // more than a pipe holds
        do { _ = try await ClaudeCLI(workDir: FileManager.default.temporaryDirectory).run(ThinkRequest(model: "m", effort: "low", prompt: huge)) { _ in }; XCTFail() }
        catch { XCTAssertEqual(error as? ThinkError, .failed("nope")) }
    }

    func testToolsFindTheNodeBesideThem() {
        XCTAssertTrue(Shell.environment(for: "/x/nvm/bin/codex")["PATH"]!.hasPrefix("/x/nvm/bin:"))
    }

    private func fakeClaude(_ body: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fake-claude-\(UUID().uuidString)")
        try "#!/bin/zsh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    func testStreamsEventsAndReturnsResult() async throws {
        let bin = try fakeClaude(#"""
        cat > "$TMPDIR/last-prompt.txt"
        echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"S1","name":"Agent","input":{"description":"Lens: Skeptic"}}]}}'
        echo '{"type":"result","subtype":"success","is_error":false,"session_id":"S9","structured_output":{"nodes":[],"links":[],"lenses":[],"card":{"title":"C","summary":"S","glossary":[],"claims":[],"stage":"mock","render_html":null}}}'
        """#)
        setenv("THINKTANK_CLAUDE", bin.path, 1); defer { unsetenv("THINKTANK_CLAUDE") }
        let seen = LockedBuffer()
        let info = try await ClaudeCLI(workDir: FileManager.default.temporaryDirectory.appendingPathComponent("w\(UUID().uuidString)"))
            .run(ThinkRequest(model: "m", effort: "low", prompt: "hello idea")) { e in seen.append(Data("\(e)".utf8)) }
        XCTAssertEqual(info.sessionID, "S9")
        XCTAssertEqual(try StreamParser.decodeTurn(info).card.stage, "mock")
        XCTAssertTrue(seen.string.contains("scoutStarted"))
        XCTAssertEqual(try String(contentsOfFile: NSTemporaryDirectory() + "last-prompt.txt", encoding: .utf8), "hello idea")
    }

    func testErrorsSurface() async throws {
        let cli = ClaudeCLI(workDir: FileManager.default.temporaryDirectory)
        let bin = try fakeClaude(#"echo '{"type":"result","subtype":"error","is_error":true,"result":"Not logged in"}'"#)
        setenv("THINKTANK_CLAUDE", bin.path, 1); defer { unsetenv("THINKTANK_CLAUDE") }
        do { _ = try await cli.run(ThinkRequest(model: "m", effort: "low", prompt: "p")) { _ in }; XCTFail() }
        catch { XCTAssertEqual(error as? ThinkError, .failed("Not logged in")) }
        setenv("THINKTANK_CLAUDE", try fakeClaude(#"echo boom >&2; exit 3"#).path, 1)
        do { _ = try await cli.run(ThinkRequest(model: "m", effort: "low", prompt: "p")) { _ in }; XCTFail() }
        catch { XCTAssertEqual(error as? ThinkError, .failed("boom")) }
    }

    func testCancelTerminatesTheProcess() async throws {
        setenv("THINKTANK_CLAUDE", try fakeClaude("sleep 30").path, 1); defer { unsetenv("THINKTANK_CLAUDE") }
        let cli = ClaudeCLI(workDir: FileManager.default.temporaryDirectory)
        let t = Task { try await cli.run(ThinkRequest(model: "m", effort: "low", prompt: "p")) { _ in } }
        try await Task.sleep(nanoseconds: 400_000_000)
        let start = Date(); t.cancel(); _ = await t.result
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}

/// Turns can overlap (a cancelled background turn and its replacement), so state is behind a lock.
private final class ScriptedRunner: Thinking, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [ThinkRequest] = []
    private var outcomes: [Result<ResultInfo, ThinkError>]
    var events: [StreamEvent] = []
    var delay: UInt64 = 0
    var ignoresCancel = false   // answers anyway, like a reply already on its way
    var calls: [ThinkRequest] { lock.withLock { _calls } }
    init(_ o: [Result<ResultInfo, ThinkError>]) { outcomes = o }
    func run(_ r: ThinkRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo {
        lock.withLock { _calls.append(r) }
        events.forEach(onEvent)
        if delay > 0, ignoresCancel { let d = delay; await Task.detached { try? await Task.sleep(nanoseconds: d) }.value }
        else if delay > 0 { try await Task.sleep(nanoseconds: delay) }
        return try lock.withLock { outcomes.removeFirst() }.get()
    }
}

private func ok(_ session: String?, _ t: TurnResult) -> Result<ResultInfo, ThinkError> {
    .success(ResultInfo(sessionID: session, isError: false, text: "", structured: try! JSONEncoder().encode(t), cost: nil))
}

@MainActor
final class ThinkerTests: XCTestCase {
    private func make(_ outcomes: [Result<ResultInfo, ThinkError>]) -> (Thinker, ScriptedRunner, IdeaStore) {
        let r = ScriptedRunner(outcomes)
        let store = IdeaStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("ideas"))
        return (Thinker(runner: r, store: store, defaults: UserDefaults(suiteName: UUID().uuidString)!), r, store)
    }
    private func settle(_ t: Thinker) async { while t.isThinking { await Task.yield() } ; for _ in 0..<5 { await Task.yield() } }

    func testAnswersGivenWhileWaitingReachTheNextTurnAndTimingIsLearned() async {
        let (t, r, _) = make([ok("S1", turn([n("n1")])), ok("S1", turn([n("n2")]))])
        t.submit("a chat composer")
        XCTAssertNil(t.typicalWait, "no estimate before the first turn with this model")
        t.noteWhileWaiting("Who is this for, in one line?", "support teams")
        t.noteWhileWaiting("What must it never do?", "  ")   // blank: asked, but nothing to send
        await settle(t)
        XCTAssertFalse(r.calls[0].prompt.contains("support teams"), "the running turn was already sent")
        XCTAssertEqual(t.askedWhileWaiting.count, 2)
        t.submit("make it smaller"); await settle(t)
        XCTAssertTrue(r.calls[1].prompt.contains("WHILE THE LAST TURN RAN") && r.calls[1].prompt.contains("Who is this for, in one line? support teams"))
        XCTAssertFalse(r.calls[1].prompt.contains("never do"))
        XCTAssertTrue(t.waitNotes.isEmpty)
        XCTAssertNotNil(t.typicalWait, "learned from the finished turns")
    }

    func testSeedExpandLayoutAndPersistence() async {
        let (t, r, _) = make([ok("S1", turn([n("n1"), n("n2")])), ok("S1", turn([n("n1", "t1-n1")]))])
        t.submit("a chat composer"); XCTAssertTrue(t.isThinking)
        await settle(t)
        XCTAssertEqual(t.idea?.nodes.count, 2)
        XCTAssertEqual(t.layout.positions.count, 2, "layout ran")
        t.expand("t1-n1"); await settle(t)
        XCTAssertEqual(r.calls[1].resume, "S1")
        XCTAssertTrue(r.calls[1].prompt.contains("ACTION: expand t1-n1"))
        XCTAssertEqual(t.ideas.count, 1)
    }

    func testClickingAChoiceDecidesAndGrowsTheMapInTheBackground() async {
        let (t, r, _) = make([ok("S1", turn([NewNode(id: "n1", parent: "root", kind: .question, title: "Who?", choices: ["Me", "Team"]), n("n2")])),
                              ok("S1", turn([n("n3", "t1-n1"), n("q", "root", .question, importance: 1)])), ok("S1", turn([n("n4", "t1-n2")]))])
        t.depthLocked = true; t.depth = .deep
        t.submit("idea"); await settle(t)
        t.choose("t1-n1", "Me")
        XCTAssertEqual(t.idea?.node("t1-n1")?.answer, "Me")
        XCTAssertTrue(t.isBackground)
        await settle(t)
        XCTAssertTrue(r.calls[1].prompt.contains("ACTION: update") && r.calls[1].prompt.contains("- Who?: Me"))
        XCTAssertFalse(r.calls[1].deep, "background updates stay quick")
        XCTAssertNotNil(t.idea?.node("t2-n3"))
        t.nextDecision()
        XCTAssertEqual(t.selected, "t2-q", "the new open question is next, not the answered one")
        t.act("t1-n2", .alternatives); await settle(t)
        XCTAssertTrue(r.calls[2].prompt.contains("ACTION: alternatives t1-n2"))
        XCTAssertTrue(r.calls[2].deep, "an explicit action keeps the chosen depth")
    }

    func testUndoingAnAcceptedRiskReopensIt() async {
        let (t, _, _) = make([ok("S1", turn([n("n1", "root", .risk)]))])
        t.autoThink = false
        t.submit("idea"); await settle(t)
        t.affirm("t1-n1")
        XCTAssertEqual(t.idea?.node("t1-n1")?.clarity, .decided)
        XCTAssertNil(t.next)
        t.affirm("t1-n1")   // the card's Undo button
        XCTAssertEqual(t.idea?.node("t1-n1")?.clarity, .open, "the map shows the risk as undecided")
        XCTAssertNil(t.idea?.node("t1-n1")?.answer)
        XCTAssertEqual(t.next?.node, "t1-n1", "the risk is waiting for a decision again")
    }

    func testExplicitActionReplacesABackgroundUpdate() async {
        let (t, r, _) = make([ok("S1", turn([n("n1"), n("n2")])), ok("S1", turn([n("late")])), ok("S1", turn([n("mine", "t1-n1")]))])
        t.submit("idea"); await settle(t)
        r.delay = 50_000_000
        t.affirm("t1-n1")
        XCTAssertTrue(t.isBackground)
        t.expand("t1-n1")
        XCTAssertFalse(t.isBackground, "the person's request took over")
        await settle(t)
        XCTAssertTrue(r.calls.contains { $0.prompt.contains("ACTION: expand t1-n1") })
        XCTAssertNil(t.error)
        XCTAssertEqual(t.idea?.nodes.map(\.title).filter { $0.contains("late") || $0.contains("mine") }.count, 1)
        XCTAssertEqual(t.idea?.node("t1-n1")?.state, .kept)
    }

    private func streamDraft(_ r: ScriptedRunner, of t: TurnResult) {
        let json = String(decoding: try! JSONEncoder().encode(t), as: UTF8.self)
        r.events = [.answerStarted, .answer(json)]
    }

    func testARequestThatReplacesAnUpdateLeavesNoneOfItsDraftBehind() async {
        let (t, r, _) = make([ok("S1", turn([n("n1")])), ok("S1", turn([])), ok("S1", turn([]))])
        t.submit("idea"); await settle(t)
        streamDraft(r, of: turn([n("ghost")])); r.delay = 50_000_000
        t.affirm("t1-n1")
        for _ in 0..<40 where t.draftIDs.isEmpty { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(t.layout.positions.count, 2, "the update's draft is on the map")
        r.events = []
        t.submit("something else")
        XCTAssertEqual(t.layout.positions.count, 1, "only what the idea holds")
        XCTAssertNil(t.preview)
        XCTAssertTrue(t.draftIDs.isEmpty)
        await settle(t)
    }

    func testStopLeavesNoProgressAndTheLateAnswerNeverLands() async {
        let (t, r, _) = make([ok("S1", turn([n("n1")])), ok("S2", turn([n("late")]))])
        t.submit("idea"); await settle(t)
        streamDraft(r, of: turn([n("late")])); r.delay = 30_000_000; r.ignoresCancel = true
        t.submit("more")
        for _ in 0..<40 where t.draftIDs.isEmpty { try? await Task.sleep(nanoseconds: 5_000_000) }
        t.stop()
        try? await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertFalse(t.isThinking)
        XCTAssertNil(t.status); XCTAssertNil(t.startedAt); XCTAssertNil(t.preview); XCTAssertNil(t.error)
        XCTAssertTrue(t.activity.isEmpty && t.draftIDs.isEmpty && t.scouts.isEmpty)
        XCTAssertEqual(t.layout.positions.count, 1)
        XCTAssertEqual(t.idea?.nodes.map(\.id), ["t1-n1"])
        XCTAssertEqual(t.idea?.sessionID, "S1")
    }

    func testADecisionMadeDuringATurnIsActedOnAfterItSucceeds() async {
        let (t, r, _) = make([ok("S1", turn([n("n1")])), ok("S1", turn([])), ok("S1", turn([]))])
        t.submit("idea"); await settle(t)
        t.submit("more")
        t.affirm("t1-n1")
        XCTAssertTrue(t.isThinking && !t.isBackground, "the decision waits for the running turn")
        await settle(t)
        XCTAssertEqual(r.calls.count, 3)
        XCTAssertTrue(r.calls[2].prompt.contains("ACTION: update") && r.calls[2].prompt.contains("- Chose: title n1"))
    }

    func testNodesAppearWhileBeingWrittenAndKeepTheirPlace() async {
        let final = turn([n("n1"), n("n2", "n1")])
        let json = String(decoding: try! JSONEncoder().encode(final), as: UTF8.self)
        let (t, r, _) = make([ok("S1", final)])
        let cut = json.range(of: #""id":"n2""#)!.lowerBound
        r.events = [.answerStarted, .answer(String(json[..<cut])), .textDelta("Mapping it")]
        r.delay = 80_000_000
        t.submit("idea")
        for _ in 0..<40 where t.draftIDs.isEmpty { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(t.draftIDs, ["t1-n1"], "the first complete node is on the map before the turn ends")
        XCTAssertNil(t.idea?.node("t1-n1"), "but not saved yet")
        let ghost = t.layout.positions["t1-n1"]
        XCTAssertTrue(t.activity.contains("Added “title n1”"))
        XCTAssertEqual(t.narration, "Mapping it")
        await settle(t)
        XCTAssertEqual(t.layout.positions["t1-n1"], ghost, "the real node lands exactly where its draft was")
        XCTAssertTrue(t.draftIDs.isEmpty && t.activity.isEmpty && t.startedAt == nil)
    }

    func testDeepIsPerMessageUnlessLocked() async {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let r = ScriptedRunner([ok("S1", turn([n("n1")])), ok("S1", turn([])), ok("S1", turn([])), ok("S1", turn([]))])
        let store = IdeaStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let t = Thinker(runner: r, store: store, defaults: defaults)
        XCTAssertEqual(t.depth, .quick, "Quick by default")
        t.depth = .deep; t.submit("idea"); await settle(t)
        XCTAssertTrue(r.calls[0].deep)
        XCTAssertEqual(t.depth, .quick, "Deep was for that message only")
        t.submit("more"); await settle(t)
        XCTAssertFalse(r.calls[1].deep)
        t.depthLocked = true; t.depth = .deep
        t.submit("again"); await settle(t); t.submit("and again"); await settle(t)
        XCTAssertEqual(r.calls.suffix(2).map(\.deep), [true, true], "locked Deep sticks")
        XCTAssertEqual(Thinker(runner: r, store: store, defaults: defaults).depth, .deep, "and survives a restart")
        t.depthLocked = false
        XCTAssertEqual(Thinker(runner: r, store: store, defaults: defaults).depth, .quick)
    }

    func testFollowUpQueueSkipAndAskMore() async {
        let q = { (id: String, imp: Int) in NewNode(id: id, parent: "root", kind: .question, title: "Q \(id)", importance: imp, choices: ["a", "b"]) }
        let (t, r, _) = make([ok("S1", turn([q("old", 2), n("o")])), ok("S1", turn([q("new", 2), q("top", 1)])), ok("S1", turn([]))])
        t.autoThink = false
        t.submit("idea"); await settle(t)
        t.submit("more"); await settle(t)
        XCTAssertEqual(t.idea?.followUps(skipping: t.skipped).map(\.id), ["t2-top", "t2-new", "t1-old"], "importance, then newest")
        t.skip("t2-top")
        XCTAssertEqual(t.idea?.followUps(skipping: t.skipped).first?.id, "t2-new")
        t.choose("t2-new", "a; b")
        XCTAssertEqual(t.idea?.followUps(skipping: t.skipped).map(\.id), ["t1-old"])
        t.askMore(); await settle(t)
        XCTAssertTrue(r.calls.last!.prompt.contains("ACTION: ask more"))
        XCTAssertTrue(t.skipped.isEmpty, "asking for more brings skipped questions back too")
    }

    func testDeepModeTracksScoutsAndSendsLenses() async {
        let (t, r, _) = make([ok("S1", turn([n("n1")]))])
        r.events = [.scoutStarted(id: "a", lens: "Skeptic"), .scoutStatus(id: "a", status: "Searching: x"), .scoutFinished(id: "a")]
        t.depth = .deep; t.lenses = ["Skeptic", "Cost"]
        t.submit("idea")
        await settle(t)
        XCTAssertTrue(r.calls[0].deep)
        XCTAssertTrue(r.calls[0].prompt.contains("LENSES: Skeptic, Cost"))
        XCTAssertEqual(t.scouts.first?.done, true)
        XCTAssertEqual(t.scouts.first?.lens, "Skeptic")
    }

    func testOnlyAProviderThatReadsFilesIsToldItCan() async {
        let (t, r, _) = make([ok("S1", turn([n("n1")])), ok("S1", turn([])), ok("S1", turn([]))])
        t.submit("idea"); await settle(t)
        t.attach(["/x"])
        t.submit("more"); await settle(t)
        t.model = "gemini:pro"
        t.submit("again"); await settle(t)
        XCTAssertTrue(r.calls[1].prompt.contains("Read, Grep and Glob"))
        XCTAssertTrue(r.calls[2].prompt.contains("PROJECT CONTEXT"))
        XCTAssertFalse(r.calls[2].prompt.contains("Read, Grep and Glob"))
    }

    func testFailedResumeRetriesFreshOnceAndErrorsSurface() async {
        let (t, r, _) = make([ok("S1", turn([n("n1")])), .failure(.failed("No conversation found")), ok("S2", turn([n("n2")])), .failure(.claudeNotFound)])
        t.submit("idea"); await settle(t)
        t.submit("more"); await settle(t)
        XCTAssertEqual(r.calls.map(\.resume), [nil, "S1", nil])
        XCTAssertEqual(t.idea?.sessionID, "S2")
        t.premortem(); await settle(t)
        XCTAssertEqual(t.error, ThinkError.claudeNotFound.errorDescription)
        XCTAssertTrue(r.calls.last!.prompt.contains("ACTION: premortem"))
        XCTAssertEqual(t.idea?.nodes.count, 2)
    }

    func testNarrowAndCorrectionsFlowIntoNextTurnThenClear() async {
        let (t, r, _) = make([ok("S1", turn([n("n1"), n("n2")])), ok("S1", turn([]))])
        t.submit("idea"); await settle(t)
        t.narrow(); XCTAssertFalse(t.isThinking, "nothing kept, nothing happens")
        t.markWrong(Claim(text: "bad claim"))
        t.toggleKeep("t1-n1"); t.narrow(); await settle(t)
        XCTAssertTrue(r.calls.last!.prompt.contains("ACTION: refine"))
        XCTAssertTrue(r.calls.last!.prompt.contains("- bad claim"))
        XCTAssertEqual(t.idea?.node("t1-n2")?.state, .archived)
        XCTAssertTrue(t.idea?.corrections.isEmpty ?? false)
    }

    func testBridgesSpinOutAndBrief() async {
        let bridge = BridgeResult(profiles: [], bridges: [.init(question: "What if?", template: .transfer,
            sources: [.init(idea: "A", node: "t1-n1"), .init(idea: "B", node: "t1-n1")], why_it_might_work: "w",
            why_it_might_be_wrong: "r", prior_art: [], counterexample: "c", status: .survived)])
        let (t, r, _) = make([ok("S1", turn([n("n1")])), ok("S2", turn([n("n1")])),
                              .success(ResultInfo(sessionID: nil, isError: false, text: "", structured: try! JSONEncoder().encode(bridge), cost: nil)),
                              ok("S3", turn([n("n1")]))])
        t.submit("idea one"); await settle(t)
        t.newIdea(); t.submit("idea two"); await settle(t)
        t.findBridges(between: t.ideas.map(\.id)); await settle(t)
        XCTAssertEqual(r.calls[2].purpose, .connections)
        XCTAssertEqual(t.territory.bridges.count, 1)
        t.spinOut(t.territory.bridges[0]); await settle(t)
        XCTAssertEqual(t.idea?.origin, "What if?")
        XCTAssertNotNil(t.territory.bridges[0].spunOut)
        XCTAssertTrue(r.calls[3].prompt.contains("Why it might be wrong: r"))
        XCTAssertTrue(t.briefMarkdown()?.contains("Spun out of: What if?") ?? false)
        XCTAssertTrue(t.briefHTML()?.contains("<svg") ?? false)
    }

    func testDecisionsMadeDuringAConnectionSearchAreActedOnWhenItEnds() async {
        let found = ResultInfo(sessionID: nil, isError: false, text: "", structured: try! JSONEncoder().encode(BridgeResult(profiles: [], bridges: [])), cost: nil)
        for search in [Result<ResultInfo, ThinkError>.success(found), .failure(.failed("offline"))] {
            let (t, r, _) = make([ok("S1", turn([n("n1")])), ok("S2", turn([n("n1", "root", .question)])), search, ok("S2", turn([n("n2", "t1-n1")]))])
            t.submit("idea one"); await settle(t)
            t.newIdea(); t.submit("idea two"); await settle(t)
            t.findBridges(between: t.ideas.map(\.id))
            t.choose("t1-n1", "Me")
            XCTAssertEqual(r.calls.count, 2, "the search is still running")
            await settle(t)
            XCTAssertEqual(r.calls.count, 4, "the decision got its own turn after the search")
            XCTAssertTrue(r.calls.last!.prompt.contains("ACTION: update") && r.calls.last!.prompt.contains(": Me"))
            XCTAssertNotNil(t.idea?.node("t2-n2"), "the map grew from the decision")
            if case .failure = search { XCTAssertEqual(t.error, "offline", "the search's error stays on screen") }
        }
    }

    func testUndoRedoWalksMapChangesAndTurns() async {
        let (t, _, _) = make([ok("S1", turn([n("n1"), n("n2")])), ok("S1", turn([n("n3", "t1-n1")]))])
        // The app's undo manager groups by event; here each step gets its own group by hand.
        let um = UndoManager(); um.groupsByEvent = false
        t.autoThink = false
        t.submit("idea"); await settle(t)
        t.undoManager = um
        um.beginUndoGrouping(); t.archive("t1-n2"); um.endUndoGrouping()
        XCTAssertEqual(t.idea?.node("t1-n2")?.state, .archived)
        XCTAssertEqual(um.undoActionName, "Set Aside")
        um.undo()
        XCTAssertEqual(t.idea?.node("t1-n2")?.state, .active)
        um.redo()
        XCTAssertEqual(t.idea?.node("t1-n2")?.state, .archived)
        um.beginUndoGrouping(); t.expand("t1-n1"); await settle(t); um.endUndoGrouping()
        XCTAssertEqual(t.idea?.node("t2-n3")?.cause, "You went deeper on “title n1”")
        um.undo()
        XCTAssertNil(t.idea?.node("t2-n3"), "a turn undoes as one step")
        t.newIdea()
        XCTAssertFalse(um.canUndo, "undo never reaches into another idea")
    }

    func testQuestionStaysUntilAnsweredAndEnoughStopsQuestions() async {
        let q = { (id: String, imp: Int) in NewNode(id: id, parent: "root", kind: .question, title: "q \(id)", importance: imp, choices: ["a", "b"]) }
        let (t, r, _) = make([ok("S1", turn([q("low", 3)])), ok("S1", turn([q("urgent", 1)])), ok("S1", turn([]))])
        t.autoThink = false
        t.submit("idea"); await settle(t)
        XCTAssertEqual(t.followUpID, "t1-low")
        t.submit("more"); await settle(t)
        XCTAssertEqual(t.questionCount, 2)
        XCTAssertEqual(t.followUpID, "t1-low", "a more important new question waits its turn")
        t.choose("t1-low", "a")
        XCTAssertEqual(t.followUpID, "t2-urgent")
        t.enoughQuestions()
        XCTAssertNil(t.followUpID)
        t.submit("go on"); await settle(t)
        XCTAssertTrue(r.calls[2].prompt.contains("ENOUGH QUESTIONS"))
    }

    func testReopenedBranchGrowsThenSealsAgainWhenFinished() async {
        let (t, r, _) = make([ok("S1", turn([n("q", "root", .question), n("a", "q")])), ok("S1", turn([n("x", "t1-q", .question)]))])
        t.autoThink = false
        t.submit("idea"); await settle(t)
        t.choose("t1-q", "yes"); t.affirm("t1-a")
        XCTAssertEqual(t.idea?.sealed, ["t1-q"])
        t.reopen("t1-a")
        XCTAssertEqual(t.idea?.reopened, ["t1-q"], "reopening any node reopens its top-level branch")
        XCTAssertEqual(t.idea?.sealed, [])
        XCTAssertEqual(r.calls.count, 1, "reopening alone grows nothing")
        t.submit("more"); await settle(t)
        XCTAssertNotNil(t.idea?.node("t2-x"))
        XCTAssertEqual(t.idea?.reopened, [], "it changed, so it will seal once complete again")
        t.choose("t2-x", "ok")
        XCTAssertEqual(t.idea?.sealed, ["t1-q"])
    }

    func testRejectingKeepingAndUnpickingTheAIsChoicesGrowsNothing() async {
        var settled = turn([])
        settled.settle = [Settle(id: "t1-q", answer: "yes", reason: "why"), Settle(id: "t1-a", pick: true), Settle(id: "t1-b", pick: true)]
        let (t, r, _) = make([ok("S1", turn([n("q", "root", .question), n("a"), n("b")])), ok("S1", settled)])
        t.submit("idea"); await settle(t)
        t.finishWithAI(); await settle(t)
        t.rejectAI("t1-q")
        XCTAssertNil(t.idea?.node("t1-q")?.answer); XCTAssertEqual(t.idea?.node("t1-q")?.byAI, false)
        t.rejectAI("t1-a")
        XCTAssertEqual(t.idea?.node("t1-a")?.state, .active)
        t.affirm("t1-b")   // keeps the AI's pick
        XCTAssertEqual(t.idea?.node("t1-b")?.state, .kept); XCTAssertEqual(t.idea?.node("t1-b")?.byAI, false)
        t.affirm("t1-b")   // and takes it back
        XCTAssertEqual(t.idea?.node("t1-b")?.state, .active)
        XCTAssertEqual(r.calls.count, 2, "none of these asked for more map")
    }

    func testCombineAndImport() async throws {
        let (t, r, store) = make([ok("S1", turn([n("a")])), ok("S2", turn([n("b")])), ok("S3", turn([n("x", "i1-t1-a")]))])
        t.submit("first"); await settle(t)
        t.newIdea(); t.submit("second"); await settle(t)
        let ids = t.ideas.reversed().map(\.id)   // oldest first: "first" is i1
        t.combine(ids); await settle(t)
        XCTAssertTrue(r.calls[2].prompt.contains("I combined these ideas"))
        XCTAssertNil(r.calls[2].resume, "a combined map starts a fresh session")
        let c = t.idea!
        XCTAssertEqual(Set(c.nodes.map(\.id)), ["i1-t1-a", "i2-t1-b", "t2-x"])
        XCTAssertEqual(c.node("t2-x")?.parent, "i1-t1-a")
        XCTAssertTrue(c.node("i1-t1-a")?.cause?.hasPrefix("From “") ?? false)
        XCTAssertEqual(t.ideas.count, 3, "originals untouched")
        // Re-importing an idea that's already here makes a copy instead of overwriting it.
        let data = t.ideaFile()!
        t.importIdea(data)
        XCTAssertEqual(t.ideas.count, 4)
        XCTAssertNotEqual(t.idea?.id, c.id)
        XCTAssertEqual(try store.decode(data).id, c.id)
        var hostile = Idea(title: "h"); hostile.context = ["/etc/passwd"]; hostile.sessionID = "s"
        t.importIdea(try store.encode(hostile))
        XCTAssertEqual(t.idea?.id, hostile.id)
        XCTAssertEqual(t.idea?.context, [], "an opened file can't pick which local files are sent to an AI")
        XCTAssertNil(t.idea?.sessionID)
        t.importIdea(Data("nope".utf8))
        XCTAssertNotNil(t.error)
    }
}

/// Opt-in: spends a little real subscription usage. THINKTANK_LIVE=1 swift test --filter LiveTests
final class LiveTests: XCTestCase {
    func testRealTurnThenExpand() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["THINKTANK_LIVE"] == "1")
        var idea = Idea(title: "a chat composer for my app")
        let cli = ClaudeCLI(workDir: FileManager.default.temporaryDirectory.appendingPathComponent("tt-live"))
        let draft = LockedBuffer()
        let r1 = try await cli.run(ThinkRequest(model: "claude-haiku-5-5", effort: "low", prompt: Prompt.user(idea, .seed(idea.title)))) { e in
            if case .answer(let j) = e { draft.append(Data(j.utf8)) }
        }
        let streamed = draft.string
        print("STREAMED:", streamed.count, "chars;", DraftParser.nodes(in: streamed).count, "nodes recoverable mid-stream")
        XCTAssertFalse(DraftParser.nodes(in: streamed).isEmpty, "nodes arrive while the answer is still being written")
        idea.merge(try StreamParser.decodeTurn(r1)); idea.sessionID = r1.sessionID
        print("NODES:", idea.nodes.map { "\($0.importance) \($0.kind.rawValue) [\($0.lens ?? "-")]: \($0.title) \($0.choices)" })
        print("LINKS:", idea.links.map { "\(idea.node($0.from)!.title) \($0.kind.rawValue) \(idea.node($0.to)!.title)" })
        print("CARD:", idea.card!.stage ?? "-", idea.card!.claims.count, "claims")
        XCTAssertGreaterThanOrEqual(idea.nodes.count, 3)
        XCTAssertLessThanOrEqual(idea.nodes.count, 6)
        let r2 = try await cli.run(ThinkRequest(model: "claude-haiku-5-5", effort: "low", prompt: Prompt.user(idea, .expand(idea.nodes[0].id)), resume: idea.sessionID)) { _ in }
        idea.merge(try StreamParser.decodeTurn(r2))
        XCTAssertTrue(idea.nodes.contains { $0.turn == 2 && $0.parent == idea.nodes[0].id })
    }
}

final class DensityTests: XCTestCase {
    func testBranchProgressCountsTheBranchOnly() {
        var i = Idea(title: "x")
        i.merge(turn([n("a"), n("b"), n("c", "a", .question), n("d", "b")]))
        i.toggleKeep("t1-a")
        XCTAssertTrue(i.progress(of: "t1-a") == (1, 2))
        XCTAssertTrue(i.progress(of: "t1-b") == (0, 2))
        i.setAnswer("t1-c", "yes")
        XCTAssertTrue(i.progress(of: "t1-a") == (2, 2))
    }

    /// The one text box: a selected open question takes an answer, any other selection is talked about,
    /// otherwise the waiting question takes it; removing the chip falls back to steering the idea.
    @MainActor func testComposerTarget() {
        var i = Idea(title: "x")
        i.merge(turn([n("q", "root", .question), n("o")]))
        let q = i.node("t1-q")!, o = i.node("t1-o")!
        XCTAssertEqual(Thinker.target(selected: nil, followUp: nil, dismissed: nil), .idea)
        XCTAssertEqual(Thinker.target(selected: nil, followUp: q, dismissed: nil), .answer("t1-q"))
        XCTAssertEqual(Thinker.target(selected: nil, followUp: q, dismissed: "t1-q"), .idea)
        XCTAssertEqual(Thinker.target(selected: q, followUp: nil, dismissed: nil), .answer("t1-q"))
        XCTAssertEqual(Thinker.target(selected: o, followUp: q, dismissed: nil), .about("t1-o"))
        XCTAssertEqual(Thinker.target(selected: o, followUp: q, dismissed: "t1-o"), .idea)
        i.setAnswer("t1-q", "yes")
        XCTAssertEqual(Thinker.target(selected: i.node("t1-q"), followUp: nil, dismissed: nil), .about("t1-q"))
    }
}

final class CompletionTests: XCTestCase {
    /// root branch: question q, with two options a/b under it.
    private func idea() -> Idea {
        var i = Idea(title: "x")
        i.merge(turn([n("q", "root", .question), n("a", "q"), n("b", "q"), n("r", "root", .risk)]))
        return i
    }

    func testABranchIsCompleteOnlyWhenNothingInItIsOpen() {
        var i = idea()
        XCTAssertFalse(i.isComplete("t1-q"))
        i.setAnswer("t1-q", "yes")
        XCTAssertFalse(i.isComplete("t1-q"), "an option set with no pick is unfinished")
        i.toggleKeep("t1-a")
        XCTAssertTrue(i.isComplete("t1-q"), "the unpicked sibling is resolved by the pick")
        XCTAssertTrue(i.sealed.isEmpty, "sealing waits for a calm moment")
        i.sealComplete()
        XCTAssertEqual(i.sealed, ["t1-q"])
        XCTAssertFalse(i.isComplete, "the risk branch is still open")
        i.archive("t1-r")
        XCTAssertTrue(i.isComplete)
    }

    func testSealedBranchesTakeNoNewNodesAndFinishAddsNone() {
        var i = idea()
        i.setAnswer("t1-q", "yes"); i.toggleKeep("t1-a")
        i.merge(turn([n("u", "t1-q", .example)]))
        XCTAssertNotNil(i.node("t2-u"), "the update right after a decision still lands")
        XCTAssertEqual(i.sealed, ["t1-q"], "and the turn landing seals what is complete")
        i.merge(turn([n("x", "t1-q"), n("y", "x"), n("z", "t1-r")]))
        XCTAssertNil(i.node("t3-x")); XCTAssertNil(i.node("t3-y"), "children of a dropped node go too")
        XCTAssertNotNil(i.node("t3-z"), "open branches still grow")
        i.merge(turn([n("w", "t1-r")]), addNodes: false)
        XCTAssertNil(i.node("t4-w"))
    }

    func testClaudesChoicesAreUnfinishedUntilAccepted() {
        var i = idea()
        var t = turn([])
        t.settle = [Settle(id: "t1-q", answer: "yes", reason: "why"), Settle(id: "t1-b", pick: true),
                    Settle(id: "t1-r", setAside: true), Settle(id: "ghost", pick: true)]
        i.merge(t, addNodes: false)
        XCTAssertEqual(i.node("t1-q")?.answer, "yes"); XCTAssertEqual(i.node("t1-q")?.reason, "why")
        XCTAssertEqual(i.node("t1-b")?.state, .kept); XCTAssertEqual(i.node("t1-r")?.state, .archived)
        XCTAssertEqual(i.pendingAI.count, 2)
        XCTAssertFalse(i.isComplete("t1-q")); XCTAssertFalse(i.isComplete)
        XCTAssertFalse(i.commitVersion(), "a version never holds unreviewed work")
        i.acceptAI()
        XCTAssertTrue(i.isComplete)
    }

    func testSuggestedAnswersFillOnlyOpenQuestionsWithChoices() {
        var i = Idea(title: "x")
        var q = n("q", "root", .question); q.choices = ["first", "second"]
        i.merge(turn([q, n("bare", "root", .question)]))
        XCTAssertEqual(i.fillSuggested(), 1)
        XCTAssertEqual(i.node("t1-q")?.answer, "first"); XCTAssertTrue(i.node("t1-q")!.byAI)
        let reviewed = { var r = i; r.acceptAI(); return r }()
        XCTAssertLessThan(i.decidedCount, reviewed.decidedCount, "the AI's choices count as open until kept")
        XCTAssertEqual(i.decidedCount + i.openCount, reviewed.decidedCount + reviewed.openCount)
        i.setAnswer("t1-q", "second")
        XCTAssertFalse(i.node("t1-q")!.byAI, "the person's own answer replaces Claude's mark")
    }

    func testVersionFreezesDecisionsAndClearsTheMap() {
        var i = idea()
        i.setAnswer("t1-q", "yes"); i.toggleKeep("t1-a"); i.archive("t1-r")
        XCTAssertTrue(i.commitVersion())
        XCTAssertEqual(i.versions.count, 1)
        XCTAssertTrue(i.versions[0].decisions.contains("title q: yes"))
        XCTAssertTrue(i.nodes.isEmpty); XCTAssertNil(i.card)
        XCTAssertTrue(i.digest().contains("SETTLED VERSIONS — v1"))
        XCTAssertTrue(Prompt.user(i, .nextVersion).contains("version 2"))
    }

    func testFinishPromptAndSchemaCarrySettle() {
        XCTAssertTrue(Prompt.schema.contains("\"settle\""))
        let i = idea()
        XCTAssertTrue(Prompt.user(i, .finish("t1-q")).contains("Add NO nodes"))
    }
}

final class LocalTests: XCTestCase {
    func testModelIdsRouteByPrefix() {
        XCTAssertEqual(LocalModel.parse("ollama:qwen3.5:4b")?.1, "qwen3.5:4b")
        XCTAssertEqual(LocalModel.parse("lmstudio:qwen/qwen3-4b")?.0, .lmstudio)
        XCTAssertNil(LocalModel.parse("claude-opus-5-5"))
        XCTAssertEqual(LocalModel(provider: .ollama, name: "a:b").id, "ollama:a:b")
    }

    func testFitAgainstMemory() {
        let gb: Int64 = 1 << 30
        XCTAssertEqual(LocalModel(provider: .ollama, name: "x", bytes: 3 * gb).fit(memory: 8 << 30), .good)
        XCTAssertEqual(LocalModel(provider: .ollama, name: "x", bytes: 5 * gb).fit(memory: 8 << 30), .tight)
        XCTAssertEqual(LocalModel(provider: .ollama, name: "x", bytes: 9 * gb).fit(memory: 8 << 30), .tooLarge)
        XCTAssertEqual(LocalModel(provider: .lmstudio, name: "x").fit(memory: 8 << 30), .unknown)
    }

    func testScanParsesBothServersAndSkipsEmbeddings() {
        let o = #"{"models":[{"name":"qwen3.5:4b","size":3400000000,"details":{"parameter_size":"4.7B"}},{"name":"nomic-embed-text:latest","size":1}]}"#
        let m = LocalModels.ollamaModels(Data(o.utf8))
        XCTAssertEqual(m.map(\.name), ["qwen3.5:4b"])
        XCTAssertEqual(m.first?.bytes, 3_400_000_000); XCTAssertEqual(m.first?.params, "4.7B")
        let l = #"{"data":[{"id":"qwen/qwen3-4b"},{"id":"text-embedding-nomic"}]}"#
        XCTAssertEqual(LocalModels.lmStudioModels(Data(l.utf8)).map(\.id), ["lmstudio:qwen/qwen3-4b"])
        XCTAssertTrue(LocalModels.ollamaModels(Data("nope".utf8)).isEmpty)
    }

    func testPullProgress() {
        XCTAssertEqual(LocalModels.pullProgress(#"{"status":"pulling abc","total":200,"completed":50}"#)?.fraction, 0.25)
        XCTAssertNil(LocalModels.pullProgress(#"{"status":"pulling manifest"}"#)?.fraction)
        XCTAssertEqual(LocalModels.pullProgress(#"{"error":"pull model manifest: file does not exist"}"#)?.status,
                       "error: pull model manifest: file does not exist")
    }

    func testRequestsConstrainToTheSchemaAndStreamParses() throws {
        let r = ThinkRequest(model: "ollama:qwen3.5:4b", effort: "medium", prompt: "IDEA: x")
        let o = try JSONSerialization.jsonObject(with: LocalRunner.request(r, provider: .ollama, model: "qwen3.5:4b").httpBody!) as! [String: Any]
        XCTAssertEqual(o["model"] as? String, "qwen3.5:4b")
        XCTAssertEqual(o["think"] as? Bool, false)
        XCTAssertEqual((o["options"] as? [String: Any])?["num_ctx"] as? Int, LocalRunner.contextTokens)
        XCTAssertEqual(((o["format"] as? [String: Any])?["required"] as? [String])?.contains("nodes"), true)
        let raw = String(decoding: try LocalRunner.request(r, provider: .ollama, model: "qwen3.5:4b").httpBody!, as: UTF8.self)
        XCTAssertTrue(raw.contains(Prompt.schema), "schema sent in its own key order, nodes first")
        let l = try JSONSerialization.jsonObject(with: LocalRunner.request(r, provider: .lmstudio, model: "m").httpBody!) as! [String: Any]
        XCTAssertNotNil(((l["response_format"] as? [String: Any])?["json_schema"] as? [String: Any])?["schema"])

        XCTAssertEqual(try LocalRunner.chunk(#"{"message":{"role":"assistant","content":"{\"no"},"done":false}"#, provider: .ollama)?.get(), #"{"no"#)
        XCTAssertEqual(try LocalRunner.chunk(#"data: {"choices":[{"delta":{"content":"des"}}]}"#, provider: .lmstudio)?.get(), "des")
        XCTAssertNil(LocalRunner.chunk("data: [DONE]", provider: .lmstudio))
        XCTAssertNil(LocalRunner.chunk(": keep-alive", provider: .lmstudio))
        if case .failure(let e)? = LocalRunner.chunk(#"{"error":"model 'x' not found"}"#, provider: .ollama) {
            XCTAssertEqual(e, .failed("model 'x' not found"))
        } else { XCTFail("an error line should fail the turn") }
    }

    func testALocalReplyMustBeJSONAndNothingElse() {
        XCTAssertNotNil(LocalRunner.result(#"{"nodes":[]}"#))
        XCTAssertNil(LocalRunner.result("Sure:\n```json\n{\"nodes\":[]}\n```"))
        XCTAssertNil(LocalRunner.result(#"{"nodes":["#))
    }

    func testRouterSendsLocalIdsToTheLocalRunner() async throws {
        struct Tag: Thinking {
            let name: String
            func run(_ r: ThinkRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo {
                ResultInfo(sessionID: nil, isError: false, text: name, structured: nil, cost: nil)
            }
        }
        let router = RoutingRunner(claude: Tag(name: "claude"), codex: Tag(name: "codex"), gemini: Tag(name: "gemini"), opencode: Tag(name: "opencode"), local: Tag(name: "local"))
        let a = try await router.run(ThinkRequest(model: "claude-haiku-5-5", effort: "low", prompt: "")) { _ in }
        let b = try await router.run(ThinkRequest(model: "ollama:qwen3.5:4b", effort: "low", prompt: "")) { _ in }
        XCTAssertEqual([a.text, b.text], ["claude", "local"])
    }
}

/// Opt-in: a real turn on any provider's model, e.g. a local one already installed (downloads nothing) or a CLI's.
/// THINKTANK_LOCAL=ollama:qwen3.5:4b swift test --filter LocalLiveTests
final class LocalLiveTests: XCTestCase {
    func testLocalTurnStreamsAndDecodes() async throws {
        let model = try XCTUnwrap(ProcessInfo.processInfo.environment["THINKTANK_LOCAL"].flatMap { $0.isEmpty ? nil : $0 },
                                  "set THINKTANK_LOCAL to a local model id")
        var idea = Idea(title: "a chat composer for my app")
        let draft = LockedBuffer()
        let started = Date()
        let r = try await RoutingRunner().run(ThinkRequest(model: model, effort: "low", prompt: Prompt.user(idea, .seed(idea.title)))) { e in
            if case .answer(let j) = e { draft.append(Data(j.utf8)) }
        }
        if Provider.parse(model).provider != .codex {   // Codex sends its answer whole, at the end
            XCTAssertFalse(DraftParser.nodes(in: draft.string).isEmpty, "nodes arrive while the answer is still being written")
        }
        idea.merge(try StreamParser.decodeTurn(r))
        print("LOCAL \(model): \(Int(Date().timeIntervalSince(started)))s,", idea.nodes.map { "\($0.kind.rawValue): \($0.title)" })
        XCTAssertGreaterThanOrEqual(idea.nodes.count, 3)
    }

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["THINKTANK_LOCAL"] != nil)
    }
}

final class ProviderTests: XCTestCase {
    func testModelIdsNameTheirProvider() {
        XCTAssertEqual(Provider.parse("claude-opus-5-5").provider, .claude)
        XCTAssertEqual(Provider.parse("codex:gpt-6.3-astra").slug, "gpt-6.3-astra")
        XCTAssertEqual(Provider.parse("ollama:qwen3.5:4b").slug, "qwen3.5:4b")
        XCTAssertEqual(Provider.parse("opencode:openrouter/~anthropic/claude-opus-latest").provider, .opencode)
        XCTAssertEqual(ModelOption(provider: .claude, slug: "claude-haiku-5-5", name: "Haiku").id, "claude-haiku-5-5")
        XCTAssertEqual(ModelOption(provider: .gemini, slug: "pro", name: "Pro").id, "gemini:pro")
    }

    func testCodexCatalogKeepsListedModelsInOrderWithUsableEfforts() {
        let json = #"{"models":[{"slug":"b","display_name":"B","priority":2,"visibility":"list","default_reasoning_level":"ultra","supported_reasoning_levels":[{"effort":"low"},{"effort":"ultra"}]},{"slug":"hidden","priority":0,"visibility":"hide"},{"slug":"a","display_name":"A","priority":1,"visibility":"list","default_reasoning_level":"medium","supported_reasoning_levels":[{"effort":"low"},{"effort":"medium"},{"effort":"max"},{"effort":"persistent"}]}]}"#
        let m = Providers.codexModels(Data(json.utf8))
        XCTAssertEqual(m.map(\.slug), ["a", "b"])
        XCTAssertEqual(m[0].efforts, ["low", "medium", "max"])
        XCTAssertEqual(m[0].defaultEffort, "medium")
        XCTAssertEqual(m[1].defaultEffort, "low", "an unusable default falls back to the first usable level")
    }

    func testSignInAndModelListParsing() {
        XCTAssertEqual(Providers.claudeSignedIn(#"{"loggedIn": true}"#), true)
        XCTAssertEqual(Providers.claudeSignedIn(#"{"loggedIn": false}"#), false)
        XCTAssertNil(Providers.claudeSignedIn("not json"))
        XCTAssertEqual(Providers.openCodeModels("opencode/big-pickle\nopenrouter/~x/y\n\u{1B}[0m\nsome warning text\n").map(\.slug),
                       ["opencode/big-pickle", "openrouter/~x/y"])
    }

    func testCodexEventsAndStrictSchema() {
        XCTAssertEqual(CodexRunner.parse(#"{"type":"item.completed","item":{"id":"i","type":"agent_message","text":"{\"a\":1}"}}"#), .answer(#"{"a":1}"#))
        XCTAssertEqual(CodexRunner.parse(#"{"type":"item.started","item":{"type":"reasoning"}}"#), .status("Thinking…"))
        XCTAssertEqual(CodexRunner.parse(#"{"type":"turn.failed","error":{"message":"You’ve hit your usage limit."}}"#), .failed("You’ve hit your usage limit."))
        XCTAssertNil(CodexRunner.parse(#"{"type":"item.completed","item":{"type":"error","message":"warning","severity":"warning"}}"#))
        let strict = CodexRunner.strictSchema(Prompt.schema)
        XCTAssertFalse(strict.contains("minimum")); XCTAssertFalse(strict.contains("maximum"))
        XCTAssertNotNil(try? JSONSerialization.jsonObject(with: Data(strict.utf8)))
        let args = CodexRunner.arguments(model: "gpt-6.3-astra", effort: "high", schemaFile: "/tmp/s.json")
        XCTAssertTrue(args.contains("model_reasoning_effort=high")); XCTAssertTrue(args.contains("read-only")); XCTAssertEqual(args.last, "-")
        XCTAssertFalse(CodexRunner.arguments(model: "m", effort: "", schemaFile: "f").contains("-c"))
    }

    func testGeminiAndOpenCodeEvents() {
        XCTAssertEqual(GeminiRunner.parse(#"{"type":"message","role":"assistant","content":"{\"nodes\"","delta":true}"#), .text(#"{"nodes""#))
        XCTAssertNil(GeminiRunner.parse(#"{"type":"message","role":"user","content":"hi"}"#))
        XCTAssertNil(GeminiRunner.parse(#"{"type":"error","severity":"warning","message":"slow"}"#))
        XCTAssertEqual(GeminiRunner.parse(#"{"type":"result","status":"error","error":{"type":"x","message":"quota"}}"#), .failed("quota"))
        XCTAssertEqual(GeminiRunner.parse(#"{"type":"result","status":"success"}"#), .done)
        // Captured from a real `opencode run --format json`.
        XCTAssertEqual(OpenCodeRunner.parse(#"{"type":"text","part":{"type":"text","text":"{\"nodes\":[\"a\"]}"}}"#), .text(#"{"nodes":["a"]}"#))
        XCTAssertEqual(OpenCodeRunner.parse(#"{"type":"step_finish","part":{"type":"step-finish","reason":"stop"}}"#), .done)
        XCTAssertNil(OpenCodeRunner.parse(#"{"type":"step_finish","part":{"reason":"tool-calls"}}"#))
        XCTAssertEqual(OpenCodeRunner.arguments(model: "a/b", effort: "", prompt: "p"), ["run", "--format", "json", "--pure", "-m", "a/b", "p"])
    }

    func testJSONIsFoundInsideFencesAndProse() {
        XCTAssertNotNil(extractJSON("Here you go:\n```json\n{\"a\": {\"b\": 1}}\n```"))
        XCTAssertNil(extractJSON("no json here"))
        XCTAssertNil(extractJSON("{ broken"))
        let p = combinedPrompt(ThinkRequest(model: "gemini:pro", effort: "", prompt: "IDEA: x"), schemaInPrompt: true)
        XCTAssertTrue(p.contains(Prompt.schema)); XCTAssertTrue(p.hasSuffix("IDEA: x"))
    }

    @MainActor func testEffortFollowsTheModel() async {
        let d = UserDefaults(suiteName: "tt-effort-\(UUID())")!
        let t = Thinker(runner: MockThinker(), defaults: d)
        t.model = "claude-haiku-5-5"; t.effort = "xhigh"
        XCTAssertEqual(t.efforts, ["low", "medium", "high", "xhigh", "max"])
        t.model = "gemini:pro"
        XCTAssertEqual(t.efforts, [], "Gemini has no effort setting")
        XCTAssertFalse(t.provider.hasScouts)
        t.model = "claude-haiku-5-5"
        XCTAssertEqual(t.effort, "xhigh", "an effort the model accepts is kept")
    }
}

final class LabelTests: XCTestCase {
    func testUsableLabelsAndFallback() {
        XCTAssertEqual(ThoughtNode.usable(" Audience "), "Audience")
        XCTAssertEqual(ThoughtNode.usable("Must: feel safe"), "Must: feel safe")
        XCTAssertNil(ThoughtNode.usable(""))
        XCTAssertEqual(ThoughtNode.usable("Must: run while awake"), "Must: run while awake")
        XCTAssertNil(ThoughtNode.usable("Who is this app really for"))          // five words
        XCTAssertNil(ThoughtNode.usable("Internationalization-readiness"))    // too long for a row
        var n = ThoughtNode(id: "a", parent: nil, kind: .question, title: "Who is this for?", detail: "", turn: 1)
        XCTAssertEqual(n.name, "Who is this for?")
        n.label = "Audience"
        XCTAssertEqual(n.name, "Audience")
    }

    func testLabelFlowsFromTurnAndOldFilesStillDecode() throws {
        let json = #"{"id":"n1","parent":"root","kind":"question","title":"Who is this for?","label":"Audience","detail":"","importance":1,"lens":"","choices":[],"multi":false}"#
        let new = try JSONDecoder().decode(NewNode.self, from: Data(json.utf8))
        XCTAssertEqual(new.label, "Audience")
        var idea = Idea(title: "x")
        idea.merge(TurnResult(nodes: [new], card: Card(title: "", summary: "")))
        XCTAssertEqual(idea.nodes.first?.name, "Audience")
        let old = #"{"id":"a","kind":"question","title":"Who is this for?","turn":1}"#
        XCTAssertNil(try JSONDecoder().decode(ThoughtNode.self, from: Data(old.utf8)).label)
        XCTAssertTrue(Prompt.schema.contains("\"label\""))
    }

    func testRelabelSharpensExistingNodesOnly() {
        var idea = Idea(title: "x")
        idea.merge(TurnResult(nodes: [NewNode(id: "n1", parent: "root", kind: .question, title: "Who is this for?")], card: Card(title: "", summary: "")))
        let id = idea.nodes[0].id
        var t = TurnResult(nodes: [], card: Card(title: "", summary: ""))
        t.relabel = [Relabel(id: id, label: "Audience"), Relabel(id: "nope", label: "Ghost")]
        idea.merge(t)
        XCTAssertEqual(idea.nodes[0].name, "Audience")
        t.relabel = [Relabel(id: id, label: "A label that is far too long to fit")]
        idea.merge(t)
        XCTAssertEqual(idea.nodes[0].name, "Audience")   // unusable renames are ignored
        XCTAssertTrue(idea.digest().contains("| Audience | Who is this for?"))
        XCTAssertTrue(Prompt.schema.contains("\"relabel\""))
    }
}

/// Answers by model; records every request. A model listed in `failing` throws.
final class TableRunner: Thinking, @unchecked Sendable {
    let lock = NSLock()
    var requests: [ThinkRequest] = []
    var failing: Set<String> = []
    var verdict = NodeKind.question
    var atChair: (@Sendable () async throws -> Void)?
    func run(_ request: ThinkRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo {
        lock.lock(); requests.append(request); lock.unlock()
        if request.purpose == .chair(solo: false) { try await atChair?() }
        if failing.contains(request.model) { throw ThinkError.failed("down") }
        var text: String
        if case .reply = request.purpose {
            text = #"{"replies":[{"to":"Vera","says":"No, \#(request.model) disagrees."}]}"#
        } else {
            var isChair = false
            if case .chair = request.purpose { isChair = true }
            var t = TurnResult(nodes: [NewNode(id: "n1", parent: "root", kind: isChair ? verdict : .option,
                                               title: isChair ? "Which idea source?" : "From \(request.model)")],
                               card: Card(title: "T", summary: ""))
            if request.purpose == .chair(solo: true) {
                t.table = [SeatSays(seat: "skeptic", to: "\"\"", says: "Who asked for this?"), SeatSays(seat: "Builder", to: "Vera", says: "Users did.")]
            }
            if case .seat = request.purpose { t.says = "Opening from \(request.model)" }
            text = String(decoding: try JSONEncoder().encode(t), as: UTF8.self)
            // The talk goes first, as the schemas ask.
            for key in ["says", "table"] {
                if let obj = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let v = obj[key],
                   !(v as? String ?? "x").isEmpty, !((v as? [Any])?.isEmpty ?? false) {
                    var rest = obj; rest[key] = nil
                    let restText = String(decoding: try JSONSerialization.data(withJSONObject: rest), as: UTF8.self)
                    let vText = String(decoding: try JSONSerialization.data(withJSONObject: [v]), as: UTF8.self).dropFirst().dropLast()
                    text = "{\"\(key)\":\(vText)," + restText.dropFirst()
                }
            }
        }
        onEvent(.answerStarted)
        var i = text.startIndex
        while i < text.endIndex {   // stream it in small pieces, like a provider
            let j = text.index(i, offsetBy: 5, limitedBy: text.endIndex) ?? text.endIndex
            onEvent(.answer(String(text[i..<j]))); i = j
        }
        return ResultInfo(sessionID: "s", isError: false, text: "", structured: Data(text.utf8), cost: nil)
    }
}

/// Seats whoever it's told to.
struct CastRunner: Thinking {
    let roles: [String]
    func run(_ request: ThinkRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo {
        let o = ["seats": roles.map { ["role": $0, "brief": "You know \($0)."] }]
        return ResultInfo(sessionID: nil, isError: false, text: "", structured: try JSONSerialization.data(withJSONObject: o), cost: nil)
    }
}

/// Runs whole meetings: seats the next pick each time it's asked to cast, and lets TableRunner do the talking.
final class MeetingRunner: Thinking, @unchecked Sendable {
    private let lock = NSLock()
    private var picks: [String]
    private var casts = 0
    private let table = TableRunner()
    var castCalls: Int { lock.withLock { casts } }
    init(picks: [String]) { self.picks = picks }
    func run(_ request: ThinkRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo {
        guard request.purpose == .cast else { return try await table.run(request, onEvent: onEvent) }
        let pick = lock.withLock { casts += 1; return picks.removeFirst() }
        return try await CastRunner(roles: [pick]).run(request, onEvent: onEvent)
    }
}

final class RoundtableTests: XCTestCase {
    let claude = ProviderStatus(provider: .claude, state: .ready, models: [ModelOption(provider: .claude, slug: "claude-opus-5-5", name: "Opus", efforts: ["low", "medium"])])
    let gemini = ProviderStatus(provider: .gemini, state: .ready, models: [ModelOption(provider: .gemini, slug: "pro", name: "Pro")])
    let ollama = ProviderStatus(provider: .ollama, state: .ready, models: [ModelOption(provider: .ollama, slug: "qwen", name: "Qwen")])

    func testSeatsMixAcrossCloudProvidersAndSoloOtherwise() {
        let mixed = Roundtable.defaultSeats(current: "gemini:pro", ready: [claude, gemini, ollama])
        XCTAssertEqual(mixed.map(\.model), ["gemini:pro", "claude-opus-5-5", "gemini:pro", "claude-opus-5-5"])   // current first, no local
        XCTAssertEqual(mixed[1].effort, "medium")
        XCTAssertFalse(Roundtable.isSolo(mixed))
        XCTAssertEqual(Roundtable.calls(mixed), 9)
        let solo = Roundtable.defaultSeats(current: "claude-opus-5-5", ready: [claude, ollama])
        XCTAssertTrue(Roundtable.isSolo(solo))
        XCTAssertEqual(Roundtable.calls(solo), 1)
        XCTAssertEqual(solo.map(\.role), ["Skeptic", "User advocate", "Builder", "Wildcard"])
    }

    func testSettingsShapeTheTable() {
        let oc = { ModelOption(provider: .opencode, slug: $0, name: $0) }
        let all = ["anthropic/claude-opus-5.5", "openrouter/liquid/lfm-3-1.7b:free", "openrouter/z-ai/glm-5.3:free",
                   "opencode/big-pickle", "openrouter/google/gemma-4-26b-a4b-it:free", "opencode/iceman-free"].map(oc)
        XCTAssertEqual(ModelOption.free(all).map(\.slug),
                       ["opencode/big-pickle", "opencode/iceman-free", "openrouter/z-ai/glm-5.3:free", "openrouter/google/gemma-4-26b-a4b-it:free"])   // paid and tiny left out
        XCTAssertFalse(ModelOption(provider: .ollama, slug: "qwen-free", name: "").isFree)   // local never counts
        let free = ModelOption.free(all)
        let seats = Roundtable.defaultSeats(current: "claude-opus-5-5", ready: [], roles: Roundtable.cast(for: [], count: 6), free: free)
        XCTAssertEqual(seats.count, 6)
        XCTAssertTrue(seats.allSatisfy { s in free.contains { $0.id == s.model } })
        XCTAssertFalse(Roundtable.isSolo(seats))
        XCTAssertEqual(Roundtable.cast(for: ["UI designer"], count: 2), ["Skeptic", "UI designer"])
        XCTAssertEqual(Roundtable.calls(seats, crosstalk: false), 7)
    }

    func testPartialJSONKeepsTheStringBeingTyped() {
        XCTAssertEqual(DraftParser.partial(#"{"says":"Who ask"#)?["says"] as? String, "Who ask")
        XCTAssertEqual(DraftParser.partial(#"{"says":"a\"#)?["says"] as? String, "a")             // a cut escape
        XCTAssertEqual(DraftParser.partial(#"{"says":"caf\u00"#)?["says"] as? String, "caf")       // half a \u escape
        let rows = DraftParser.partial(#"{"table":[{"seat":"Skeptic","to":"","says":"No."},{"seat":"Buil"#)?["table"] as? [[String: Any]]
        XCTAssertEqual(rows?.count, 2)
        XCTAssertEqual(rows?[1]["seat"] as? String, "Buil")
        let cutKey = DraftParser.partial(#"{"table":[{"seat":"Skeptic","sa"#)?["table"] as? [[String: Any]]
        XCTAssertEqual(cutKey?.first?["seat"] as? String, "Skeptic")                                   // a half-written key is dropped
        XCTAssertNil(DraftParser.partial(#"{"#)?["says"])
        XCTAssertEqual(DraftParser.partial(#"{"a":"x"} trailing"#)?["a"] as? String, "x")
    }

    func testCharactersAreStableAndNeverTwoAlike() {
        let a = Roundtable.personas(["Skeptic", "UI designer", "UX researcher", "Builder"])
        XCTAssertEqual(a["Skeptic"]?.name, "Vera")
        XCTAssertEqual(a["Builder"]?.name, "Bo")
        XCTAssertEqual(Set(a.values.map(\.name)).count, 4)
        XCTAssertEqual(Roundtable.personas(["UX researcher", "Builder", "UI designer", "Skeptic"]), a)   // order doesn't matter
        let h = Roundtable.history([TableMessage(round: 1, role: .you, model: "", text: "Keep it small"),
                                    TableMessage(round: 1, role: .seat("Skeptic"), model: "m", text: "No.", name: "Vera", to: "you")])
        XCTAssertTrue(h.contains("- The person: Keep it small") && h.contains("- Vera (Skeptic) → you: No."))
        XCTAssertEqual(Roundtable.history([]), "")
    }
}

/// "Free models only", driven the way the app drives it: real provider detection over stand-in CLIs, a recording runner.
@MainActor
final class FreeOnlyTests: XCTestCase {
    private var dir: URL!
    private let runner = TableRunner()

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try cli("claude", #"echo '{"loggedIn":true}'"#)
        try cli("gemini", "true"); setenv("GEMINI_API_KEY", "test", 1)
        try cli("codex", "exit 1")
        try cli("opencode", "echo openrouter/some/paid-model")
    }
    override func tearDown() async throws {
        for n in ["THINKTANK_CLAUDE", "THINKTANK_GEMINI", "THINKTANK_CODEX", "THINKTANK_OPENCODE", "GEMINI_API_KEY"] { unsetenv(n) }
        try? FileManager.default.removeItem(at: dir)
    }
    private func cli(_ name: String, _ body: String) throws {
        let f = dir.appendingPathComponent(name)
        try "#!/bin/sh\n\(body)\n".write(to: f, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
        setenv("THINKTANK_\(name.uppercased())", f.path, 1)
    }
    /// The setting was left on, with a paid model picked.
    private func thinker() -> Thinker {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        d.set(true, forKey: "freeOnly"); d.set("claude-opus-5-5", forKey: "model")
        return Thinker(runner: runner, store: IdeaStore(dir: dir.appendingPathComponent("ideas")), defaults: d)
    }
    private func settle(_ t: Thinker) async throws { while t.isThinking { try await Task.sleep(nanoseconds: 5_000_000) } }

    func testNoFreeModelMeansNoRoundtableAndAReason() async throws {
        let t = thinker()
        await t.scanProviders()
        XCTAssertGreaterThanOrEqual(t.readyProviders.count, 2, "paid providers are there to be tempted by")
        XCTAssertEqual(t.seats.map(\.model), [], "nobody paid is seated")
        t.depth = .roundtable
        t.submit("a chat composer"); try await settle(t)
        XCTAssertEqual(runner.requests.map(\.model), [])
        XCTAssertTrue(t.error?.contains("free model") ?? false, "says why nothing ran")
    }

    func testNoFreeModelStopsSingleTurnsAndBridgesEvenBeforeTheFirstScan() async throws {
        let t = thinker()
        t.submit("a chat composer"); try await settle(t)   // sent before any provider was looked for
        XCTAssertTrue(t.error?.contains("free model") ?? false)
        t.error = nil
        t.submit("make it smaller"); try await settle(t)
        XCTAssertTrue(t.error?.contains("free model") ?? false)

        let early = thinker()
        for title in ["One", "Two"] { early.importIdea(try IdeaStore().encode(Idea(title: title))) }
        for _ in 0..<2 {   // before the scan, then after it
            early.error = nil
            early.findBridges(between: early.ideas.map(\.id)); try await settle(early)
            XCTAssertTrue(early.error?.contains("free model") ?? false)
        }
        XCTAssertEqual(runner.requests.map(\.model), [])
    }

    func testAPaidModelLeftPickedGivesWayToAFreeOneForEveryCall() async throws {
        try cli("opencode", "echo opencode/big-pickle")
        for depth in [Depth.quick, .roundtable] {
            let t = thinker()
            t.depth = depth
            t.submit("a chat composer"); try await settle(t)
            XCTAssertNil(t.error)
            t.model = "claude-opus-5-5"   // setup can still pick a paid model
            t.submit("make it smaller"); try await settle(t)
            t.freeOnly = false
            XCTAssertEqual(t.model, "claude-opus-5-5", "the person's model comes back")
        }
        XCTAssertEqual(Set(runner.requests.map(\.model)), ["opencode:opencode/big-pickle"])
    }
}

final class HandoffTests: XCTestCase {
    func testPromptTurnsTheMapIntoInstructions() {
        var idea = Idea(title: "Date night")
        idea.merge(TurnResult(nodes: [
            NewNode(id: "q", parent: "root", kind: .question, title: "Who is this for?", label: "Audience"),
            NewNode(id: "c", parent: "root", kind: .constraint, title: "Must feel safe for first dates"),
            NewNode(id: "o", parent: "root", kind: .option, title: "Learn from ratings"),
            NewNode(id: "x", parent: "root", kind: .option, title: "Voice input"),
            NewNode(id: "open", parent: "root", kind: .question, title: "How will you pay for lookups?"),
        ], card: Card(title: "Date night", summary: "Ideas for couples.")))
        let id = { (s: String) in idea.nodes.first { $0.id.hasSuffix("-" + s) }!.id }
        idea.setAnswer(id("q"), "Couples")
        idea.toggleKeep(id("c"))
        idea.apply([Settle(id: id("o"), pick: true, reason: "Fits")])   // the AI picked it: not yet confirmed
        idea.archive(id("x"))
        let p = Handoff.prompt(idea)
        func section(_ head: String) -> String {
            let parts = p.components(separatedBy: "## ")
            return parts.first { $0.hasPrefix(head) } ?? ""
        }
        XCTAssertTrue(section("Goal").contains("Ideas for couples."))
        XCTAssertTrue(section("Requirements").contains("**Audience**: Couples (Who is this for?)"))
        XCTAssertTrue(section("Constraints").contains("Must feel safe"))
        XCTAssertTrue(section("Assumed by an AI").contains("Learn from ratings"))
        XCTAssertFalse(section("Requirements").contains("Learn from ratings"))   // unconfirmed AI picks are never requirements
        XCTAssertTrue(section("Open questions").contains("pay for lookups"))
        XCTAssertTrue(section("Out of scope").contains("Voice input"))
        XCTAssertTrue(p.contains("## How to start"))
        let files = Handoff.files(idea, brief: "B", html: "<p>", ideaFile: Data("{}".utf8))
        XCTAssertEqual(Set(files.keys), ["PROMPT.md", "BRIEF.md", "brief.html", "idea.thinktank"])
    }
}

final class TableAndContextTests: XCTestCase {
    func testTableFitsTheIdeaAndAlwaysSeatsASkeptic() {
        XCTAssertEqual(Roundtable.cast(for: ["UI designer", "skeptic", "UX researcher", "Backend engineer", "Data"]),
                       ["Skeptic", "UI designer", "UX researcher", "Backend engineer"])
        XCTAssertEqual(Roundtable.cast(for: []), ["Skeptic", "User advocate", "Builder", "Wildcard"])
        XCTAssertTrue(Roundtable.brief("UI designer").contains("UI designer"))
        let seats = Roundtable.defaultSeats(current: "m", ready: [], roles: ["Skeptic", "UI designer"])
        XCTAssertEqual(seats.map(\.role), ["Skeptic", "UI designer"])
    }

    func testOpenSeatsAreFilledForTheIdeaAndNarrowWithSize() async throws {
        XCTAssertTrue(Roundtable.specialists(1).contains("generalist"))
        XCTAssertTrue(Roundtable.specialists(6).contains("6 narrow specialists"))
        let base = ThinkRequest(model: "m", effort: "", prompt: "BASE", resume: "old")
        let table = [Seat(role: Seat.open(0), model: "a"), Seat(role: "Baker", model: "b"), Seat(role: Seat.open(2), model: "c")]
        XCTAssertEqual(Roundtable.calls(table), 8)   // two laps, the chair, and picking who sits
        let picked = try await Roundtable.fill(table, digest: "IDEA: a bakery", lenses: [], base: base, runner: CastRunner(roles: ["baker", "Food safety inspector", "Miller"]))
        XCTAssertEqual(picked.map(\.role), ["Food safety inspector", "Baker", "Miller"])   // the named seat stays; no doubles
        XCTAssertEqual(picked.map(\.model), ["a", "b", "c"])
        XCTAssertEqual(picked[0].brief, "You know Food safety inspector.")
        let prompt = Roundtable.seatPrompt("BASE", seat: picked[0], seats: picked)
        XCTAssertTrue(prompt.contains("You know Food safety inspector.") && prompt.contains("argue against"))
        XCTAssertFalse(Roundtable.seatPrompt("BASE", seat: picked[1], seats: picked).contains("argue against"))
        // Nobody could be picked: the suggested angles sit in, and no seat is left open.
        let down = TableRunner(); down.failing = ["m"]
        let standIn = try await Roundtable.fill((0..<6).map { Seat(role: Seat.open($0), model: "m") }, digest: "", lenses: ["Miller"], base: base, runner: down)
        XCTAssertEqual(Set(standIn.map(\.role)).count, 6)
        XCTAssertFalse(standIn.contains(where: \.isOpen))
        XCTAssertTrue(Roundtable.soloPrompt("BASE", seats: [Seat(role: "Baker", model: "m")]).contains("one seat"))
    }

    @MainActor func testSpecialistsStayWithTheirIdea() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let t = Thinker(runner: CastRunner(roles: ["Baker", "Miller"]), store: IdeaStore(dir: dir), defaults: defaults)
        t.seatCount = 2
        XCTAssertTrue(t.seats.allSatisfy(\.isOpen))
        t.rename(Seat.open(1), to: "Grocer")
        XCTAssertEqual(t.seats.map(\.role), [Seat.open(0), "Grocer"])   // named before sending: kept
        t.newIdea()
        XCTAssertTrue(t.seats.allSatisfy(\.isOpen))                    // another idea, another table
        t.seatCount = 1
        XCTAssertEqual(t.seats.count, 1)
        try? FileManager.default.removeItem(at: dir)
    }

    @MainActor func testAJobTitleBeginningWithSpecialistKeepsItsSeatAtTheNextMeeting() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let runner = MeetingRunner(picks: ["Specialist nurse", "Someone else"])
        let store = IdeaStore(dir: dir)
        let t = Thinker(runner: runner, store: store, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        t.scanned = true   // don't look for this Mac's real providers
        t.seatCount = 1; t.tableRounds = 1
        func meet(_ text: String) async throws {
            t.depth = .roundtable; t.submit(text)
            while t.isThinking { try await Task.sleep(nanoseconds: 5_000_000) }
            XCTAssertNil(t.error)
        }
        try await meet("a ward handover app")
        XCTAssertEqual(t.seats.map(\.role), ["Specialist nurse"])
        XCTAssertEqual(store.list().first?.cast, [CastRole(role: "Specialist nurse", brief: "You know Specialist nurse.")])   // saved with the idea
        try await meet("make it work offline")
        XCTAssertEqual(t.seats.map(\.role), ["Specialist nurse"])
        XCTAssertEqual(runner.castCalls, 1)   // nobody is picked again
    }

    @MainActor func testASeatThatCannotAnswerIsReported() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let runner = TableRunner()
        let t = Thinker(runner: runner, store: IdeaStore(dir: dir), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        t.scanned = true; t.seatCount = 2; t.tableRounds = 1
        t.rename(Seat.open(0), to: "Baker"); t.rename(Seat.open(1), to: "Miller")
        t.cast("Baker", as: ModelOption(provider: .gemini, slug: "a", name: "A"))
        t.cast("Miller", as: ModelOption(provider: .gemini, slug: "b", name: "B"))
        runner.failing = ["gemini:b"]
        t.depth = .roundtable
        t.submit("a bakery")
        while t.isThinking { await Task.yield() }
        XCTAssertEqual(t.error, "Miller couldn’t answer: down")
    }

    @MainActor func testAFailedMeetingRunsOnceAndKeepsWhatWasSaid() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("ideas")
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        let runner = TableRunner()
        let t = Thinker(runner: runner, store: IdeaStore(dir: dir), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        t.scanned = true   // don't look for this Mac's real providers
        t.submit("a bakery")
        while t.isThinking { await Task.yield() }
        XCTAssertEqual(t.idea?.sessionID, "s")

        t.seatCount = 2
        t.rename(Seat.open(0), to: "Baker"); t.rename(Seat.open(1), to: "Miller")
        t.cast("Baker", as: ModelOption(provider: .gemini, slug: "a", name: "A"))
        t.cast("Miller", as: ModelOption(provider: .gemini, slug: "b", name: "B"))
        runner.requests = []; runner.failing = [t.model]   // the seats speak and reply, then the chair fails
        t.depth = .roundtable
        t.submit("keep it small")
        while t.isThinking { await Task.yield() }

        XCTAssertEqual(t.error, "down")
        XCTAssertEqual(runner.requests.map(\.model), ["gemini:a", "gemini:b", "gemini:a", "gemini:b", t.model], "one meeting")
        let reopened = Thinker(runner: runner, store: IdeaStore(dir: dir), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        XCTAssertEqual(reopened.ideas.first?.table.map(\.text),
                       ["keep it small", "Opening from gemini:a", "Opening from gemini:b", "No, gemini:a disagrees.", "No, gemini:b disagrees."])
    }

    /// One seat, or every seat, recast to another provider's model: that model answers, and every label says so.
    @MainActor func testARecastSoloTableCallsTheModelTheTranscriptShows() async throws {
        let codex = ModelOption(provider: .codex, slug: "gpt", name: "GPT", efforts: ["high"], defaultEffort: "high")
        for count in [1, 2] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            let runner = TableRunner()
            let t = Thinker(runner: runner, store: IdeaStore(dir: dir), defaults: UserDefaults(suiteName: UUID().uuidString)!)
            t.scanned = true   // don't look for this Mac's real providers
            t.model = "claude-opus-5-5"
            t.seatCount = count
            for s in t.seats { t.cast(s.role, as: codex) }
            t.depth = .roundtable
            t.submit("a bakery")
            while t.isThinking { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertNil(t.error)
            XCTAssertFalse(runner.requests.isEmpty)
            XCTAssertEqual(Set(runner.requests.map(\.model)), [codex.id], "\(count) seat(s)")
            XCTAssertEqual(Set(runner.requests.map(\.effort)), ["high"])
            let spoken = (t.idea?.table ?? []).filter { $0.role != .you }
            XCTAssertEqual(spoken.last?.role, .chair)
            XCTAssertEqual(Set(spoken.map(\.model)), [codex.id])
        }
    }

    func testProjectContextReadsLayoutAndKeyFilesButSkipsNoise() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("node_modules/x"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        try "# My app\nDoes things.".write(to: dir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try "let x = 1".write(to: dir.appendingPathComponent("Sources/main.swift"), atomically: true, encoding: .utf8)
        let big = dir.appendingPathComponent("notes.txt")
        try String(repeating: "a", count: 20_000).write(to: big, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = ProjectContext.section([dir.path, big.path, "/nope/gone"])
        XCTAssertTrue(s.contains("PROJECT CONTEXT") && s.contains("Sources/") && s.contains("main.swift") && s.contains("Does things."))
        XCTAssertFalse(s.contains("node_modules"))
        XCTAssertTrue(s.contains("(truncated)") && s.contains("no longer exists"))
        XCTAssertLessThanOrEqual(s.count, ProjectContext.budget + 200)
        XCTAssertEqual(ProjectContext.section([]), "")
    }

    func testSharedIdeasLeaveLocalPathsBehind() throws {
        var i = Idea(title: "x")
        i.context = ["/Users/someone/secret-project"]; i.sessionID = "s"
        i.table = [TableMessage(round: 1, role: .seat("Skeptic"), model: "m", text: "No.")]
        let back = try JSONDecoder().decode(Idea.self, from: try JSONEncoder().encode(i.shareable))
        XCTAssertEqual(back.context, []); XCTAssertNil(back.sessionID)
        XCTAssertEqual(back.table.first?.text, "No.")   // the conversation travels; the paths don't
    }
}

final class ShareAndSoloTests: XCTestCase {
    func testSharingTakesOnlyWhatYouChose() {
        var i = Idea(title: "x")
        i.merge(TurnResult(nodes: [NewNode(id: "a", parent: "root", kind: .option, title: "Keep", detail: "See https://example.com/a."),
                                   NewNode(id: "b", parent: "root", kind: .option, title: "Dropped")],
                           links: [NewLink(from: "a", to: "b", kind: .excludes, why: "w")],
                           card: Card(title: "x", summary: "s")))
        i.card?.renderHTML = "<p>mock</p>"
        i.archive(i.nodes[1].id)
        i.context = ["/Users/me/p"]; i.table = [TableMessage(round: 1, role: .seat("Skeptic"), model: "m", text: "No.")]
        i.card?.claims = [Claim(text: "c", nodes: i.nodes.map(\.id))]
        i.versions = [Version(number: 1, title: "v", summary: "", decisions: [])]
        let none = i.redacted(ShareOptions(render: false, sources: false, setAside: false, conversation: false))
        XCTAssertNil(none.card?.renderHTML); XCTAssertTrue(none.table.isEmpty); XCTAssertTrue(none.context.isEmpty)
        XCTAssertEqual(none.nodes.count, 1); XCTAssertTrue(none.links.isEmpty)
        XCTAssertFalse(none.nodes[0].detail.contains("example.com"))
        let out = String(decoding: try! JSONEncoder().encode(none), as: UTF8.self) + Brief.html(none)
        XCTAssertFalse(out.contains("Dropped") || out.contains("example.com"), "nothing left out may slip through")
        XCTAssertEqual(none.card?.claims[0].nodes, [i.nodes[0].id])
        XCTAssertFalse(ShareOptions().connections, "other ideas are never named unless asked")
        let all = i.redacted(ShareOptions(render: true, sources: true, setAside: true, conversation: true))
        XCTAssertEqual(all.nodes.count, 2); XCTAssertEqual(all.table.count, 1); XCTAssertNotNil(all.card?.renderHTML)
        XCTAssertTrue(all.context.isEmpty)   // never shared, whatever you choose
        XCTAssertEqual(ShareOptions(), ShareOptions(render: true, sources: true, setAside: false, conversation: false))
    }

    func testSoloCastSpeaksAndClaudeGetsAttachedFolders() throws {
        let o = try JSONSerialization.jsonObject(with: Data(Roundtable.soloSchema.utf8)) as? [String: Any]
        XCTAssertEqual((o?["required"] as? [String])?.first, "table")
        XCTAssertNotNil((o?["properties"] as? [String: Any])?["table"])
        let t = try JSONDecoder().decode(TurnResult.self, from: Data(#"{"table":[{"seat":"Skeptic","says":"Too broad."}],"nodes":[],"card":{"title":"","summary":""}}"#.utf8))
        XCTAssertEqual(t.table.first?.says, "Too broad.")
        let args = ClaudeCLI.arguments(for: ThinkRequest(model: "m", effort: "e", prompt: "p", dirs: ["/a", "/b"]))
        XCTAssertEqual(args.indices.filter { args[$0] == "--add-dir" }.map { args[$0 + 1] }, ["/a", "/b"])
    }
}

/// Whole meetings, driven the way the app drives them: what a person sees at the table and which AIs were called.
@MainActor
final class MeetingTests: XCTestCase {
    private var dir: URL!
    private let runner = TableRunner()
    private var defaults: UserDefaults!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defaults = UserDefaults(suiteName: UUID().uuidString)!
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    /// A thinker with named seats, each on its own model, so nobody is picked and this Mac's providers are never read.
    private func table(_ seats: [(role: String, model: String)]) -> Thinker {
        let t = Thinker(runner: runner, store: IdeaStore(dir: dir), defaults: defaults)
        t.scanned = true
        t.seatCount = seats.count; t.tableRounds = 1
        for (i, s) in seats.enumerated() {
            t.rename(Seat.open(i), to: s.role)
            let m = Provider.parse(s.model)
            t.cast(s.role, as: ModelOption(provider: m.provider, slug: m.slug, name: m.slug))
        }
        return t
    }
    private func meet(_ t: Thinker, _ text: String) async throws {
        t.depth = .roundtable; t.submit(text)
        while t.isThinking { try await Task.sleep(nanoseconds: 5_000_000) }
    }

    private struct Seen { var seats: [Roundtable.SeatState?] = []; var status: [String] = []; var lines: [TableMessage] = []; var live = false }

    func testAMixedMeetingTakesTurnsShowsEachSeatsStateAndLeavesATranscript() async throws {
        let t = table([("Baker", "gemini:a"), ("Miller", "codex:x"), ("Grocer", "gemini:c")])
        runner.failing = ["codex:x"]
        let box = Box(Seen())
        runner.atChair = { [weak t] in
            try await Task.sleep(nanoseconds: 250_000_000)   // the last words reach the screen
            await MainActor.run {
                box.value = Seen(seats: t?.scouts.map(\.seat) ?? [], status: t?.scouts.map(\.status) ?? [],
                                 lines: t?.liveTable ?? [], live: t?.tableLive ?? false)
            }
        }
        try await meet(t, "keep it small")
        XCTAssertEqual(t.error, "Miller couldn’t answer: down")

        let seen = box.value
        XCTAssertTrue(seen.live)
        XCTAssertEqual(seen.seats, [.replied, .failed("down"), .replied])
        XCTAssertEqual(seen.status, ["Replied", "Couldn't answer", "Replied"])
        XCTAssertEqual(seen.lines.map(\.role), [.seat("Baker"), .seat("Grocer"), .seat("Baker"), .seat("Grocer")])
        XCTAssertEqual(seen.lines.first?.proposals, ["From gemini:a"])

        let said = t.idea?.table ?? []
        XCTAssertEqual(said.map(\.role), [.you, .seat("Baker"), .seat("Grocer"), .seat("Baker"), .seat("Grocer"), .chair])
        XCTAssertEqual(said.map(\.model), ["", "gemini:a", "gemini:c", "gemini:a", "gemini:c", t.model])
        XCTAssertEqual(said.last?.text, "Split on “Which idea source?”. Your call.")
        XCTAssertEqual(said[3].to, "Vera")
        XCTAssertFalse(t.tableLive)
        XCTAssertTrue(t.liveTable.isEmpty)

        // Turn by turn: 3 first turns (one fails), 2 replies, the chair.
        XCTAssertEqual(runner.requests.map(\.model), ["gemini:a", "codex:x", "gemini:c", "gemini:a", "gemini:c", t.model])
        let first = said[1].name!, prompts = runner.requests.map(\.prompt)
        XCTAssertTrue(prompts[0].contains("You speak first") && !prompts[0].contains("Opening from"))
        XCTAssertTrue(prompts[2].contains("\(first) (Baker) → the table: Opening from gemini:a"))   // heard past a failed seat
        XCTAssertTrue(prompts[0..<5].allSatisfy { $0.contains("keep it small") })
        XCTAssertTrue(prompts[3].contains("Opening from gemini:c"))                               // the second lap hears everyone
        XCTAssertTrue(prompts[4].contains("No, gemini:a disagrees."))                             // and the replies before it
        XCTAssertTrue(prompts[5].contains("SEAT A — Baker") && prompts[5].contains("From gemini:c"))
        XCTAssertTrue(prompts[5].contains("WHAT THEY SAID TO EACH OTHER") && prompts[5].contains("No, gemini:c disagrees."))
        XCTAssertFalse(prompts[5].contains("codex:x"))
        XCTAssertTrue(runner.requests.allSatisfy { $0.resume == nil })

        runner.requests = []; runner.atChair = nil
        try await meet(t, "go on")
        XCTAssertTrue(runner.requests[0].prompt.contains("- The person: keep it small"))   // the last round carries over
    }

    func testWithoutASecondLapNobodyReplies() async throws {
        let t = table([("Baker", "gemini:a"), ("Miller", "gemini:b")])
        t.crosstalk = false
        try await meet(t, "a bakery")
        XCTAssertEqual(runner.requests.map(\.model), ["gemini:a", "gemini:b", t.model])
    }

    func testEverySeatFailingIsAnError() async throws {
        let t = table([("Baker", "gemini:a"), ("Miller", "gemini:b")])
        runner.failing = ["gemini:a", "gemini:b"]
        try await meet(t, "a bakery")
        XCTAssertEqual(t.error, "No seat at the roundtable could answer. Check the seats' providers.")
        XCTAssertEqual(t.idea?.table.map(\.role), [.you])
    }

    func testASoloMeetingIsOneCallAndEachSeatKeepsItsOwnLines() async throws {
        let t = table([("Skeptic", "gemini:a"), ("Builder", "gemini:a")])
        try await meet(t, "a bakery")
        XCTAssertEqual(runner.requests.count, 1)
        XCTAssertTrue(runner.requests[0].prompt.contains("Skeptic holds out") && runner.requests[0].prompt.contains("Vera, the Skeptic"))
        let said = t.idea?.table ?? []
        XCTAssertEqual(said.map(\.role), [.you, .seat("Skeptic"), .seat("Builder"), .chair])
        XCTAssertEqual(said.map(\.to), [nil, nil, "Vera", nil])   // "", even with its quote marks, means the whole table
    }

    func testTheTableTakesAnotherRoundOnlyWhileThereIsNothingToDecide() async throws {
        for (verdict, limit, rounds) in [(NodeKind.option, 2, 2), (.option, 1, 1), (.question, 2, 1)] {
            runner.requests = []; runner.verdict = verdict
            let t = table([("Baker", "gemini:a"), ("Miller", "gemini:a")])
            t.tableRounds = limit
            try await meet(t, "a bakery")
            XCTAssertEqual(runner.requests.count, rounds, "\(verdict) with a limit of \(limit)")
            XCTAssertEqual(t.idea?.table.filter { $0.role == .chair }.count, rounds)
            t.newIdea()
        }
    }

    func testASavedConversationStillLoads() throws {
        let line = { (role: String) in #"{"id":"\#(UUID())","round":1,"role":"\#(role)","model":"m","text":"x","proposals":[]}"# }
        let json = #"{"id":"\#(UUID())","title":"Old","table":[\#(line("You")),\#(line("Skeptic")),\#(line("Chair"))]}"#
        let store = IdeaStore(dir: dir)
        let idea = try store.decode(Data(json.utf8))
        XCTAssertEqual(idea.table.map(\.role), [.you, .seat("Skeptic"), .chair])
        let written = try JSONSerialization.jsonObject(with: store.encode(idea)) as? [String: Any]
        XCTAssertEqual((written?["table"] as? [[String: Any]])?.map { $0["role"] as? String }, ["You", "Skeptic", "Chair"])
    }
}

private final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ v: T) { stored = v }
    var value: T {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

final class NodeActionTests: XCTestCase {
    func testAChoiceTheAIMadeCanBeKeptWhateverTheKind() {
        var idea = Idea(title: "t")
        var q = ThoughtNode(id: "q", parent: nil, kind: .question, title: "Who?", detail: "", turn: 1)
        q.answer = "Me"; q.byAI = true
        idea.nodes = [q]
        XCTAssertEqual(idea.actions(for: "q"), [.affirm, .reject, .expand, .act(.alternatives), .act(.simplify),
                                                .act(.missing), .act(.show), .archive])
    }
}
