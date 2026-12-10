import AppKit
import GitHubAPI
import RevueCore

/// Puts a newer copy in place: download, unpack, check that what came out is this app at the promised
/// version and signed by the same identity, move the old bundle to the Trash, put the new one where it
/// was and relaunch. Every decision is `UpdateCheck` in RevueCore; this is only the doing.
/// The running copy is untouched until the new one has been unpacked and checked.
@MainActor
enum Updater {
    /// Nil under `swift run`, which has no bundle to replace.
    static var currentVersion: String? {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    static func install(_ update: AvailableUpdate, progress: @escaping @MainActor (Double) -> Void) async throws {
        let running = Bundle.main.bundleURL
        let folder = FileManager.default.temporaryDirectory.appending(path: "Revue-update-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let archive = folder.appending(path: "update.zip")
        try await download(update.asset, progress: progress).write(to: archive)
        progress(1)

        guard try await run("/usr/bin/ditto", ["-x", "-k", archive.path, folder.path]) == 0 else { throw UpdateError.unpack }
        guard let fresh = UpdateCheck.bundle(inUnpacked: folder) else { throw UpdateError.noApplication }
        guard UpdateCheck.verifyBundle(at: fresh, version: update.version) else {
            throw UpdateError.wrongBundle(expected: update.version.description)
        }
        guard UpdateCheck.trusts(update: CodeIdentity.kind(ofBundleAt: fresh), running: CodeIdentity.current()) else {
            throw UpdateError.untrusted
        }
        let target = UpdateCheck.installTarget(
            running: running,
            isFolderWritable: FileManager.default.isWritableFile(atPath: running.deletingLastPathComponent().path),
            applications: try applicationsFolder())
        try await swap(fresh, for: target.bundle)
        try relaunch(at: target.bundle)
    }

    /// Off the main actor: megabytes arrive as a stream, and counting them is not something the window waits behind.
    private nonisolated static func download(_ asset: ReleaseAsset, progress: @escaping @MainActor (Double) -> Void) async throws -> Data {
        // The same rule as for API calls: no cookies and no disk cache.
        let session = URLSession(configuration: .ephemeral)
        let (bytes, response) = try await session.bytes(from: asset.browserDownloadUrl)
        guard let http = response as? HTTPURLResponse else { throw UpdateError.download(status: 0) }
        guard (200..<300).contains(http.statusCode) else { throw UpdateError.download(status: http.statusCode) }
        var data = Data()
        data.reserveCapacity(asset.size)
        var reported = 0.0
        for try await byte in bytes {
            data.append(byte)
            // Every five percent, not every byte. Never 1: that is said once the file is on disk.
            let fraction = min(0.99, Double(data.count) / Double(max(asset.size, 1)))
            if fraction - reported >= 0.05 {
                reported = fraction
                await progress(fraction)
            }
        }
        return data
    }

    private nonisolated static func run(_ tool: String, _ arguments: [String]) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }

    /// The old bundle goes to the Trash rather than away: an update that turns out wrong is one drag from undone.
    private static func swap(_ fresh: URL, for current: URL) async throws {
        do {
            if FileManager.default.fileExists(atPath: current.path) {
                _ = try await NSWorkspace.shared.recycle([current])
            }
            try FileManager.default.moveItem(at: fresh, to: current)
        } catch {
            throw UpdateError.replace(error.localizedDescription)
        }
    }

    /// `/Applications` when this user may write there, and their own `~/Applications` when not.
    private static func applicationsFolder() throws -> URL {
        let shared = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if FileManager.default.isWritableFile(atPath: shared.path) { return shared }
        let own = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        return own
    }

    /// Leaves a shell behind that opens the new bundle once this process is gone, then quits.
    private static func relaunch(at bundle: URL) throws {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", UpdateCheck.relaunchScript(waitingFor: ProcessInfo.processInfo.processIdentifier, appPath: bundle.path)]
        shell.standardOutput = FileHandle.nullDevice
        shell.standardError = FileHandle.nullDevice
        try shell.run()
        NSApp.terminate(nil)
    }
}
