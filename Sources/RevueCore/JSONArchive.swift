import Foundation

/// Keeps one Codable value in a JSON file. Used for everything the app remembers between launches.
public struct JSONArchive<Value: Codable & Sendable>: Sendable {
    private let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func inApplicationSupport(_ name: String) -> JSONArchive {
        JSONArchive(fileURL: URL.applicationSupportDirectory.appending(path: "Revue").appending(path: name))
    }

    /// Nil when nothing was saved yet.
    public func load() throws -> Value? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return try JSONDecoder().decode(Value.self, from: Data(contentsOf: fileURL))
    }

    public func save(_ value: Value) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: fileURL, options: .atomic)
    }
}
