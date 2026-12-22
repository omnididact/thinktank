import XCTest
@testable import ThinktankCore

/// The mock behind a runner that loses every word of the prompt: what it answers can only come from the request's purpose.
private final class RewordedRunner: Thinking, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [ThinkRequest] = []
    var requests: [ThinkRequest] { lock.withLock { seen } }
    func run(_ request: ThinkRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ResultInfo {
        lock.withLock { seen.append(request) }
        var r = request
        r.prompt = "reworded"; r.system = "reworded"
        return try await MockThinker(paced: false).run(r, onEvent: onEvent)
    }
}

@MainActor
final class PurposeTests: XCTestCase {
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let runner = RewordedRunner()

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func thinker() -> Thinker {
        let t = Thinker(runner: runner, store: IdeaStore(dir: dir), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        t.scanned = true
        return t
    }
    private func settle(_ t: Thinker) async throws {
        while t.isThinking { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(t.error)
    }
    private func titles(_ t: Thinker) -> [String] { t.idea?.nodes.map(\.title) ?? [] }

    func testTurnsAndConnectionsAreAnsweredByPurpose() async throws {
        let t = thinker()
        t.submit("a chat composer"); try await settle(t)
        XCTAssertTrue(titles(t).contains("Slash-command palette"))
        let parent = t.idea!.nodes[0].id
        t.expand(parent); try await settle(t)
        XCTAssertEqual(t.idea?.nodes.first { $0.title == "Start with five saved replies" }?.parent, parent)
        XCTAssertEqual(titles(t).filter { $0 == "Slash-command palette" }.count, 1)
        t.finishWithAI(); try await settle(t)
        XCTAssertNotNil(t.idea?.nodes.first { $0.title == "Who sends from it most?" }?.answer)

        t.newIdea(); t.submit("a kitchen helper"); try await settle(t)
        XCTAssertTrue(titles(t).contains("Read recipes step by step"))
        t.findBridges(between: t.ideas.map(\.id)); try await settle(t)
        XCTAssertEqual(t.territory.bridges.first?.sources.count, 2)
    }

    func testAMeetingIsAnsweredByPurpose() async throws {
        let t = thinker()
        t.seatCount = 2; t.tableRounds = 1
        for (s, slug) in zip(t.seats, ["a", "b"]) { t.cast(s.role, as: ModelOption(provider: .gemini, slug: slug, name: slug)) }
        t.depth = .roundtable
        t.submit("a chat composer"); try await settle(t)
        XCTAssertEqual(t.idea?.cast.map(\.role), ["Support team lead", "Chat UX designer"])
        XCTAssertEqual(t.idea?.table.map(\.role), [.you, .seat("Support team lead"), .seat("Chat UX designer"),
                                                   .seat("Support team lead"), .seat("Chat UX designer"), .chair])
        XCTAssertEqual(runner.requests.map(\.model).count, 6)   // casting, two openings, two replies, the chair
    }
}
