import Foundation

public enum Appearance: String, Codable, CaseIterable, Sendable {
    case system, light, dark
}

/// What the owner chose for the whole app, not for one account.
public struct AppSettings: Codable, Equatable, Sendable {
    public static let codeFontSizes: ClosedRange<Double> = 9...24
    public static let defaultCodeFontSize: Double = 12

    public var appearance = Appearance.system
    /// A font family for code, diffs and blame. Nil is the system monospaced font.
    public var codeFontFamily: String?
    public var codeFontSize = AppSettings.defaultCodeFontSize
    /// A banner when a pull request starts waiting for the owner's review.
    public var notifiesReviewRequests = true
    /// Look for a newer release by itself. Installing always waits for a click.
    public var checksForUpdates = true

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case appearance, codeFontFamily, codeFontSize, notifiesReviewRequests, checksForUpdates
    }

    /// Every field is optional in the file, so a file written by an older build still loads.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appearance = try container.decodeIfPresent(Appearance.self, forKey: .appearance) ?? .system
        codeFontFamily = try container.decodeIfPresent(String.self, forKey: .codeFontFamily)
        codeFontSize = Self.clamped(try container.decodeIfPresent(Double.self, forKey: .codeFontSize) ?? Self.defaultCodeFontSize)
        notifiesReviewRequests = try container.decodeIfPresent(Bool.self, forKey: .notifiesReviewRequests) ?? true
        checksForUpdates = try container.decodeIfPresent(Bool.self, forKey: .checksForUpdates) ?? true
    }

    /// A size typed by hand into the file must not make the code unreadable.
    public static func clamped(_ size: Double) -> Double {
        min(max(size.rounded(), codeFontSizes.lowerBound), codeFontSizes.upperBound)
    }
}

/// Holds the settings and writes every change to disk.
@MainActor
@Observable
public final class SettingsStore {
    public typealias Archive = JSONArchive<AppSettings>

    public var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            save()
        }
    }
    /// Why the settings could not be read or written, shown on the settings page.
    public private(set) var error: (any Error)?

    private let archive: Archive

    public init(archive: Archive = .inApplicationSupport("settings.json")) {
        self.archive = archive
        do {
            settings = try archive.load() ?? AppSettings()
        } catch {
            // A file that does not read is not a reason to refuse to start; the defaults apply and the page says why.
            settings = AppSettings()
            self.error = error
        }
    }

    private func save() {
        do {
            try archive.save(settings)
            error = nil
        } catch {
            self.error = error
        }
    }
}
