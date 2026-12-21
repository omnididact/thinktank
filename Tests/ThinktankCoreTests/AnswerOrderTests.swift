import XCTest
@testable import ThinktankCore

/// The answer-order test: shuffle the shown order of a question's choices so a pick of the model's top choice
/// can be told apart from a pick of whatever is shown first.
final class AnswerOrderTests: XCTestCase {
    private func q(_ id: String, _ choices: [String] = ["a", "b", "c"], multi: Bool = false) -> ThoughtNode {
        ThoughtNode(id: id, parent: nil, kind: .question, title: "t", detail: "", turn: 1, choices: choices, multi: multi)
    }

    func testOffKeepsTheModelsOrder() {
        XCTAssertEqual(q("t1-n1").shown(shuffle: false), ["a", "b", "c"])
    }

    func testShuffledIsAStablePermutation() {
        for i in 0..<50 {
            let node = q("t\(i)-n\(i)", ["a", "b", "c", "d"])
            let s = node.shown(shuffle: true)
            XCTAssertEqual(s.sorted(), ["a", "b", "c", "d"])
            XCTAssertEqual(s, node.shown(shuffle: true), "same order on every redraw and across launches")
        }
    }

    func testTopChoiceLandsInEveryPositionAboutEvenly() {
        var at = [0, 0, 0]
        for i in 0..<600 { at[q("t\(i)-n\(i % 7)").shown(shuffle: true).firstIndex(of: "a")!] += 1 }
        for c in at { XCTAssertTrue((150...250).contains(c), "positions \(at)") }
    }

    func testPickRecordsWhereTheAnswerWasShownOnlyWhenShuffled() {
        var idea = Idea(title: "x")
        idea.nodes = [q("q1"), q("q2"), q("q3", multi: true)]
        let shown = idea.node("q1")!.shown(shuffle: true)
        idea.pick("q1", shown[2], shuffle: true)
        XCTAssertEqual(idea.node("q1")?.answer, shown[2])
        XCTAssertEqual(idea.node("q1")?.shownAt, 2)
        idea.pick("q2", "b", shuffle: false)
        XCTAssertNil(idea.node("q2")?.shownAt, "unshuffled picks are not part of the test")
        idea.pick("q3", "a; b", shuffle: true)
        XCTAssertNil(idea.node("q3")?.shownAt, "multi-answer and typed answers have no single position")
        idea.setAnswer("q1", nil)
        XCTAssertNil(idea.node("q1")?.shownAt, "clearing an answer clears its position")
    }

    func testPositionSurvivesSaveAndOldFilesStillLoad() throws {
        var node = q("q1"); node.answer = "a"; node.shownAt = 1
        let back = try JSONDecoder().decode(ThoughtNode.self, from: JSONEncoder().encode(node))
        XCTAssertEqual(back.shownAt, 1)
        let old = #"{"id":"q","kind":"question","title":"t"}"#.data(using: .utf8)!
        XCTAssertNil(try JSONDecoder().decode(ThoughtNode.self, from: old).shownAt)
    }

    func testTallySeparatesAgreementFromPosition() {
        var i1 = Idea(title: "x"), i2 = Idea(title: "y")
        var a = q("q1"); a.answer = "a"; a.shownAt = 2   // model's top, shown last
        var b = q("q2"); b.answer = "c"; b.shownAt = 0   // not the top, shown first
        var c = q("q3"); c.answer = "a"                  // unshuffled: ignored
        i1.nodes = [a, b, c]
        var d = q("q4"); d.answer = "a"; d.shownAt = 0   // both
        i2.nodes = [d]
        let t = AnswerOrderTally([i1, i2])
        XCTAssertEqual(t.picks, 3)
        XCTAssertEqual(t.top, 2)
        XCTAssertEqual(t.first, 2)
        XCTAssertEqual(t.chance, 1.0 / 3, accuracy: 1e-9, "the rate a random pick would hit")
    }
}
