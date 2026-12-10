import Observation

/// Runs changes sent to GitHub one at a time and keeps the last refusal for the screen to show.
/// Every store that writes uses this, so "busy" and "what went wrong" behave the same everywhere.
@MainActor
@Observable
public final class ChangeSender {
    public private(set) var isSending = false
    /// The last change GitHub refused. The screen shows it and clears it.
    public var error: (any Error)?

    public init() {}

    /// Returns the result, or nil when another change is on its way or GitHub refused.
    public func run<Value>(_ change: () async throws -> Value) async -> Value? {
        guard !isSending else { return nil }
        isSending = true
        defer { isSending = false }
        error = nil
        do {
            return try await change()
        } catch {
            self.error = error
            return nil
        }
    }
}
