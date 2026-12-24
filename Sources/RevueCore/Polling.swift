/// Repeats something for as long as the screen that asked for it is open.
public enum Polling {
    /// How often a running check, or a review awaited from Copilot, is looked at again. Two requests each
    /// time for the checks and one for Copilot, far from the rate limit.
    public static let checksInterval = Duration.seconds(15)

    /// How often a list of pull requests or releases on screen is read again. The queues go through
    /// GitHub's search, which allows 30 requests a minute.
    public static let listInterval = Duration.seconds(60)

    /// Waits, then calls `body`, until the task is cancelled.
    @MainActor
    public static func every(_ interval: Duration, _ body: () async -> Void) async {
        while true {
            do {
                try await Task.sleep(for: interval)
            } catch {
                // Sleep only throws when the task was cancelled, which is how this loop ends.
                return
            }
            await body()
        }
    }
}
