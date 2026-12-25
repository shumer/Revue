// Only the Mac app updates itself; an iPhone app is updated by the system.
#if os(macOS)
import Foundation
import GitHubAPI

/// A version as a tag and `VERSION` state it: `v0.10`, `0.9.1`.
/// Compared by number, not by string: `0.10` is newer than `0.9`.
public struct SemanticVersion: Comparable, Sendable, CustomStringConvertible {
    public let components: [Int]

    public init?(_ text: String) {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") { trimmed.removeFirst() }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, !parts.contains(nil) else { return nil }
        components = parts.compactMap { $0 }
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        for index in 0..<max(lhs.components.count, rhs.components.count) {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    public static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }

    public var description: String { components.map(String.init).joined(separator: ".") }
}

/// A release worth installing: newer than what is running, with a build attached.
public struct AvailableUpdate: Sendable, Equatable {
    public let version: SemanticVersion
    /// The release page, for "what's new".
    public let pageURL: URL
    public let asset: ReleaseAsset

    public init(version: SemanticVersion, pageURL: URL, asset: ReleaseAsset) {
        self.version = version
        self.pageURL = pageURL
        self.asset = asset
    }
}

/// Why an update stopped. The running copy is untouched in every case but the last.
public enum UpdateError: Error, Equatable {
    case download(status: Int)
    case unpack
    case noApplication
    case wrongBundle(expected: String)
    case untrusted
    case replace(String)
}

/// Every decision about an update that does not need AppKit: which release counts, whether what was
/// unpacked is really this app, where it goes and how the app comes back up. `Updater` in the app does
/// the downloading and the swapping; the decisions are here so they are under tests.
public enum UpdateCheck {
    public static let repository = "shumer/Revue"
    /// What an unpacked update has to carry to be trusted.
    public static let bundleIdentifier = "com.shumer.Revue"
    public static let bundleName = "Revue.app"
    /// A release is a rare thing, and the anonymous limit is sixty requests an hour per address.
    public static let interval: Duration = .seconds(6 * 60 * 60)
    /// Not at launch: the app is busy putting itself on screen, and an update is the least urgent thing it does.
    public static let firstCheckDelay: Duration = .seconds(30)

    /// The build `scripts/release.sh` attaches: `Revue-<version>-<build>-macos.zip`.
    public static func asset(in release: Release) -> ReleaseAsset? {
        release.assets.first { $0.name.hasPrefix("Revue-") && $0.name.hasSuffix("-macos.zip") }
    }

    /// Nil when there is nothing to do: a draft, a prerelease, no build attached, a tag that is not a
    /// version, or not newer than what is running. Not newer rather than not equal: a copy built from a
    /// commit past the last tag runs a version the tag also names, and must not be offered itself.
    public static func available(current: String, release: Release) -> AvailableUpdate? {
        guard !release.draft, !release.prerelease,
              let latest = SemanticVersion(release.tagName), let running = SemanticVersion(current), latest > running,
              let asset = asset(in: release) else { return nil }
        return AvailableUpdate(version: latest, pageURL: release.htmlUrl, asset: asset)
    }

    /// Whether what was unpacked is this app at the version the release promised, read from the bundle's
    /// own Info.plist rather than trusted from the file name.
    public static func verifyBundle(at bundle: URL, version: SemanticVersion) -> Bool {
        // Any failure to read the plist is the same answer: this is not the promised build.
        guard let data = try? Data(contentsOf: bundle.appending(path: "Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == bundleIdentifier,
              let short = info["CFBundleShortVersionString"] as? String, let found = SemanticVersion(short) else { return false }
        return found == version
    }

    /// Whether a build about to replace this one was signed by the same hand. A signed copy accepts only
    /// its own identity. An ad-hoc copy has nothing to compare against, and HTTPS to GitHub is its trust.
    public static func trusts(update: CodeIdentity.Kind, running: CodeIdentity.Kind) -> Bool {
        guard case .signed(let own) = running else { return true }
        guard case .signed(let theirs) = update else { return false }
        return own == theirs
    }

    /// The application inside an unpacked archive.
    public static func bundle(inUnpacked folder: URL) -> URL? {
        // A folder that cannot be listed holds no application, which is what the caller reports.
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return contents.first { $0.pathExtension == "app" }
    }

    /// Where an update goes, and whether that is the copy that is running.
    public struct InstallTarget: Sendable, Equatable {
        public let bundle: URL
        public let replacesRunningCopy: Bool
    }

    /// The running copy's own place, unless macOS will not let it be replaced there: a copy opened from
    /// Downloads while quarantined runs from a read-only folder (App Translocation), and so does one on a
    /// disk image. Those go to Applications under the app's own name.
    public static func installTarget(running: URL, isFolderWritable: Bool, applications: URL) -> InstallTarget {
        let translocated = running.path.contains("/AppTranslocation/")
        guard translocated || !isFolderWritable else { return InstallTarget(bundle: running, replacesRunningCopy: true) }
        return InstallTarget(bundle: applications.appending(path: bundleName), replacesRunningCopy: false)
    }

    /// A shell that waits for the old process to be gone and then opens the new bundle. Waiting rather
    /// than sleeping: opening the bundle while the old process still holds it brings the old one forward.
    public static func relaunchScript(waitingFor pid: Int32, appPath: String) -> String {
        let quoted = "'" + appPath.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; open \(quoted)"
    }
}

/// Watches for a newer release and hands it to the installer when the owner clicks.
/// Nothing is downloaded or replaced without that click.
@MainActor
@Observable
public final class UpdateStore {
    public enum State: Equatable, Sendable {
        case idle
        case checking
        case upToDate
        case available(AvailableUpdate)
        case downloading(AvailableUpdate, Double)
        case installing(AvailableUpdate)
    }

    /// Puts the update in place and quits the app. Reports the downloaded fraction on the way.
    public typealias Installer = @MainActor (AvailableUpdate, @escaping @MainActor (Double) -> Void) async throws -> Void

    public private(set) var state = State.idle
    /// Why the last check or install failed.
    public private(set) var error: (any Error)?
    /// Nil when the app runs without a bundle (`swift run`): there is nothing to compare or replace.
    public let currentVersion: String?

    private let client: GitHubClient
    private let repository: String
    private let installer: Installer

    /// The client is anonymous on purpose: the repository is public, and a token would tie the check to an account.
    public init(currentVersion: String?, client: GitHubClient = GitHubClient(token: nil), repository: String = UpdateCheck.repository,
                installer: @escaping Installer) {
        self.currentVersion = currentVersion
        self.client = client
        self.repository = repository
        self.installer = installer
    }

    public var available: AvailableUpdate? {
        switch state {
        case .available(let update), .downloading(let update, _), .installing(let update): update
        case .idle, .checking, .upToDate: nil
        }
    }

    public var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: true
        case .idle, .upToDate, .available: false
        }
    }

    public func check() async {
        guard let currentVersion, !isBusy else { return }
        state = .checking
        error = nil
        do {
            let release = try await client.latestRelease(of: repository)
            state = UpdateCheck.available(current: currentVersion, release: release).map(State.available) ?? .upToDate
        } catch GitHubError.http(status: 404, _) {
            // No release was published yet, so there is nothing newer.
            state = .upToDate
        } catch {
            self.error = error
            state = .idle
        }
    }

    public func install() async {
        guard case .available(let update) = state else { return }
        error = nil
        state = .downloading(update, 0)
        do {
            try await installer(update) { [weak self] fraction in
                self?.state = fraction < 1 ? .downloading(update, fraction) : .installing(update)
            }
            state = .installing(update)
        } catch {
            self.error = error
            state = .available(update)
        }
    }
}
#endif
