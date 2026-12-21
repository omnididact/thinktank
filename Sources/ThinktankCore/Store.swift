import Foundation

enum AppPaths {
    static var home: URL {
        if let o = ProcessInfo.processInfo.environment["THINKTANK_HOME"] { return URL(fileURLWithPath: o) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Thinktank")
    }
    static var ideas: URL { home.appendingPathComponent("ideas") }
    static var workDir: URL { home.appendingPathComponent("work") }
}

/// One JSON file per idea. The archive is just nodes with state == .archived inside it.
final class IdeaStore {
    let dir: URL
    init(dir: URL = AppPaths.ideas) { self.dir = dir }

    private var encoder: JSONEncoder {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return e
    }
    private var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
    private func url(_ id: UUID) -> URL { dir.appendingPathComponent("\(id.uuidString).json") }

    func save(_ idea: Idea) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try encoder.encode(idea).write(to: url(idea.id), options: .atomic)
    }

    /// The same JSON as the autosave file, for "Export Idea File…" and "Open Idea File…".
    func encode(_ idea: Idea) throws -> Data { try encoder.encode(idea) }
    func decode(_ data: Data) throws -> Idea { try decoder.decode(Idea.self, from: data) }

    func delete(_ id: UUID) { try? FileManager.default.removeItem(at: url(id)) }

    // The territory (bridges between ideas) lives beside the ideas folder.
    private var territoryURL: URL { dir.deletingLastPathComponent().appendingPathComponent("territory.json") }

    func loadTerritory() -> Territory {
        (try? decoder.decode(Territory.self, from: Data(contentsOf: territoryURL))) ?? Territory()
    }

    func saveTerritory(_ t: Territory) throws {
        try FileManager.default.createDirectory(at: territoryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(t).write(to: territoryURL, options: .atomic)
    }

    /// Newest first. A file that fails to decode is skipped rather than hiding the rest.
    func list() -> [Idea] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(Idea.self, from: Data(contentsOf: $0)) }
            .sorted { $0.updated > $1.updated }
    }
}
