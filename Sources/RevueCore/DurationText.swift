import Foundation

public enum DurationText {
    /// "1m 12s". Nil while the thing is running or never ran.
    public static func between(_ start: Date?, to end: Date?) -> String? {
        guard let start, let end, end >= start else { return nil }
        return Duration.seconds(end.timeIntervalSince(start).rounded())
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
    }
}
