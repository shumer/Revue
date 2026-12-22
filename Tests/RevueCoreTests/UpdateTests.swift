import Foundation
import GitHubAPI
import TestSupport
import Testing
@testable import RevueCore

@MainActor
struct UpdateTests {
    private struct Refused: Error {}

    private func asset(_ name: String = "Revue-0.3.0-41-macos.zip") -> ReleaseAsset {
        ReleaseAsset(name: name, browserDownloadUrl: URL(string: "https://github.com/shumer/Revue/releases/download/v0.3.0/\(name)")!, size: 10)
    }

    private func release(_ tag: String = "v0.3.0", draft: Bool = false, prerelease: Bool = false, assets: [ReleaseAsset]? = nil) -> Release {
        Release(tagName: tag, htmlUrl: URL(string: "https://github.com/shumer/Revue/releases/tag/\(tag)")!, draft: draft,
                prerelease: prerelease, assets: assets ?? [asset()])
    }

    private func releaseJSON(_ tag: String) -> StubTransport.Reply {
        .init(body: """
        {"id": 1, "tag_name": "\(tag)", "html_url": "https://github.com/shumer/Revue/releases/tag/\(tag)", "draft": false, "prerelease": false,
         "assets": [{"name": "Revue-0.3.0-41-macos.zip", "size": 10, "browser_download_url": "https://github.com/shumer/Revue/releases/download/\(tag)/Revue.zip"}]}
        """)
    }

    @Test func versionsCompareByNumber() throws {
        let nine = try #require(SemanticVersion("0.9"))
        let ten = try #require(SemanticVersion("v0.10"))
        #expect(nine < ten && ten > nine)
        #expect(SemanticVersion("1.0") == SemanticVersion("1.0.0"))
        #expect(SemanticVersion("") == nil && SemanticVersion("1..2") == nil && SemanticVersion("1.x") == nil)
        #expect(ten.description == "0.10")
    }

    @Test func onlyANewerPublishedReleaseWithABuildCounts() {
        #expect(UpdateCheck.available(current: "0.2.0", release: release())?.version.description == "0.3.0")
        #expect(UpdateCheck.available(current: "0.3.0", release: release()) == nil)
        #expect(UpdateCheck.available(current: "0.4.0", release: release()) == nil)
        #expect(UpdateCheck.available(current: "0.2.0", release: release(draft: true)) == nil)
        #expect(UpdateCheck.available(current: "0.2.0", release: release(prerelease: true)) == nil)
        #expect(UpdateCheck.available(current: "0.2.0", release: release("nightly")) == nil)
        #expect(UpdateCheck.available(current: "0.2.0", release: release(assets: [asset("Source.zip"), asset("Revue-0.3.0.dmg")])) == nil)
        #expect(UpdateCheck.available(current: "dev", release: release()) == nil)
    }

    @Test func anUnpackedBundleMustBeThisAppAtThePromisedVersion() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "revue-tests-\(UUID().uuidString)")
        func bundle(_ name: String, identifier: String, version: String) throws -> URL {
            let url = folder.appending(path: name)
            try FileManager.default.createDirectory(at: url.appending(path: "Contents"), withIntermediateDirectories: true)
            let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": identifier, "CFBundleShortVersionString": version],
                                                           format: .xml, options: 0)
            try plist.write(to: url.appending(path: "Contents/Info.plist"))
            return url
        }
        let version = try #require(SemanticVersion("0.3.0"))
        #expect(UpdateCheck.verifyBundle(at: try bundle("Revue.app", identifier: "com.shumer.Revue", version: "0.3.0"), version: version))
        #expect(!UpdateCheck.verifyBundle(at: try bundle("Old.app", identifier: "com.shumer.Revue", version: "0.2.9"), version: version))
        #expect(!UpdateCheck.verifyBundle(at: try bundle("Other.app", identifier: "com.example.Other", version: "0.3.0"), version: version))
        #expect(!UpdateCheck.verifyBundle(at: folder.appending(path: "Missing.app"), version: version))
        #expect(UpdateCheck.bundle(inUnpacked: folder)?.pathExtension == "app")
        #expect(UpdateCheck.bundle(inUnpacked: folder.appending(path: "nothing")) == nil)
    }

    @Test func aSignedCopyAcceptsOnlyItsOwnIdentity() {
        #expect(UpdateCheck.trusts(update: .signed(identity: "TEAM"), running: .signed(identity: "TEAM")))
        #expect(!UpdateCheck.trusts(update: .signed(identity: "OTHER"), running: .signed(identity: "TEAM")))
        #expect(!UpdateCheck.trusts(update: .adHoc, running: .signed(identity: "TEAM")))
        #expect(!UpdateCheck.trusts(update: .unsigned, running: .signed(identity: "TEAM")))
        #expect(UpdateCheck.trusts(update: .adHoc, running: .adHoc))
    }

    @Test func aCopyThatCannotBeReplacedGoesToApplications() {
        let applications = URL(fileURLWithPath: "/Applications")
        let own = URL(fileURLWithPath: "/Users/me/Projects/Revue/build/Revue.app")
        #expect(UpdateCheck.installTarget(running: own, isFolderWritable: true, applications: applications)
            == .init(bundle: own, replacesRunningCopy: true))
        let translocated = URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/ABC/d/Revue 2.app")
        #expect(UpdateCheck.installTarget(running: translocated, isFolderWritable: true, applications: applications)
            == .init(bundle: URL(fileURLWithPath: "/Applications/Revue.app"), replacesRunningCopy: false))
        #expect(!UpdateCheck.installTarget(running: own, isFolderWritable: false, applications: applications).replacesRunningCopy)
        #expect(UpdateCheck.relaunchScript(waitingFor: 42, appPath: "/Apps/It's/Revue.app")
            == "while kill -0 42 2>/dev/null; do sleep 0.2; done; open '/Apps/It'\\''s/Revue.app'")
    }

    @Test func theStoreOffersAnUpdateAndInstallsOnlyWhenAsked() async {
        let transport = StubTransport(replies: ["/repos/shumer/Revue/releases/latest": releaseJSON("v0.3.0")])
        var fractions: [Double] = []
        var installed: [AvailableUpdate] = []
        let store = UpdateStore(currentVersion: "0.2.0", client: GitHubClient(token: nil, transport: transport)) { update, progress in
            installed.append(update)
            progress(0.5)
            fractions.append(0.5)
        }
        await store.install()
        #expect(installed.isEmpty && store.state == .idle)

        await store.check()
        guard case .available(let update) = store.state else {
            Issue.record("Expected an available update, got \(store.state)")
            return
        }
        #expect(update.version.description == "0.3.0" && installed.isEmpty && store.available == update)

        await store.install()
        #expect(installed == [update] && fractions == [0.5] && store.state == .installing(update) && store.error == nil)
    }

    @Test func aFailedInstallKeepsTheOfferAndAFailedCheckShowsTheError() async {
        let transport = StubTransport(sequences: ["/repos/shumer/Revue/releases/latest": [
            releaseJSON("v0.3.0"), .init(status: 500, body: #"{"message": "Server Error"}"#),
            .init(status: 404, body: #"{"message": "Not Found"}"#), releaseJSON("v0.2.0")
        ]])
        let store = UpdateStore(currentVersion: "0.2.0", client: GitHubClient(token: nil, transport: transport)) { _, _ in throw Refused() }
        await store.check()
        await store.install()
        #expect(store.error is Refused && store.available != nil && !store.isBusy)

        await store.check()
        #expect(store.error as? GitHubError == .http(status: 500, message: "Server Error") && store.state == .idle)
        // No release published yet is not an error.
        await store.check()
        #expect(store.error == nil && store.state == .upToDate)
        await store.check()
        #expect(store.state == .upToDate)

        let unbundled = UpdateStore(currentVersion: nil, client: GitHubClient(token: nil, transport: transport)) { _, _ in }
        await unbundled.check()
        #expect(unbundled.state == .idle)
    }
}
