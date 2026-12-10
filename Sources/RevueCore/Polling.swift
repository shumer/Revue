/// Repeats something for as long as the screen that asked for it is open.
public enum Polling {
    /// How often a running check is looked at again. Two requests each time, far from the rate limit.
    public static let checksInterval = Duration.seconds(15)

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
