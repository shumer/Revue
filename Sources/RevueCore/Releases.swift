import Foundation
import GitHubAPI
import Observation

/// The decisions of the Releases tab, apart from the screens so they are under tests.
public enum ReleaseRules {
    /// Why a release with this tag cannot be sent, or nil. GitHub checks the rest of the name itself.
    public static func problem(tag: String) -> String? {
        let name = tag.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return "Choose a tag or type the name of a new one." }
        if name.contains(where: \.isWhitespace) { return "A tag name cannot contain spaces." }
        return nil
    }

    /// The releases with the one GitHub calls the latest marked, and with how their workflows ended.
    public static func marking(latest tag: String?, runs: [String: [Check]] = [:], in releases: [Release]) -> [Release] {
        releases.map { release in
            var release = release
            release.isLatest = tag != nil && release.tagName == tag && !release.draft
            // A draft has no tag yet, so a run under its name belongs to something else.
            release.build = release.draft ? nil : runs[release.tagName].flatMap(CheckSummary.init)?.state
            return release
        }
    }

    /// What is sent to publish a release as it stands.
    public static func published(_ release: Release) -> ReleaseDraft {
        ReleaseDraft(tagName: release.tagName, targetCommitish: nil, name: release.name ?? "", body: release.body ?? "",
                     draft: false, prerelease: release.prerelease)
    }
}

/// What the release screens say, the same in every app.
public enum ReleaseText {
    /// What publishing does beyond the app, said before every publication.
    public static let publishing = "Everyone who watches the repository is notified, and workflows that run on a release start. A tag that does not exist yet is created."

    /// What deleting a release takes away, said before it is deleted.
    public static func deleting(tag: String) -> String {
        "The release and its files are removed from GitHub and cannot be brought back. The tag \(tag) stays."
    }
}

extension Release {
    /// The name, or the tag for a release that has none.
    public var title: String {
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { name } else { tagName }
    }
}

extension PagedStore where Query == String, Item == Release {
    /// The releases of the repository named by the query.
    public convenience init(releasesOf repository: String, client: GitHubClient) {
        self.init(query: repository) { repository, page in
            async let latest = client.latestRelease(of: repository)
            async let started = client.releaseRunsByTag(in: repository)
            let releases = try await client.releases(of: repository, page: page)
            // A repository without a published release answers 404 here; the list then marks none.
            let tag = try? await latest.tagName
            // Actions may be off, or the token may not read them; the rows then show no build mark.
            let runs = (try? await started) ?? [:]
            return Page(items: ReleaseRules.marking(latest: tag, runs: runs, in: releases.items), hasNext: releases.hasNext,
                        pageCount: releases.pageCount)
        }
    }
}

/// The form of a new release, or of a change to one.
@MainActor
@Observable
public final class ReleaseFormStore {
    public let repository: String
    /// The release being changed. Nil for a new one.
    public let editing: Release?
    /// The branches the form was given to offer. Empty where the view searches them on GitHub instead.
    public let branches: [String]
    public var tag: String
    public var target: String
    public var title: String
    public var body: String
    public var isDraft: Bool
    public var isPrerelease: Bool
    /// The tag the generated notes start from. Nil lets GitHub take the release before.
    public var previousTag: String?
    /// The first hundred tags of the repository, newest first.
    public private(set) var tags: Loadable<[String]> = .idle
    public let sender = ChangeSender()

    private let client: GitHubClient

    public init(repository: Repository, branches: [String] = [], editing: Release? = nil, client: GitHubClient) {
        self.repository = repository.fullName
        self.branches = branches.isEmpty ? [repository.defaultBranch] : branches
        self.editing = editing
        self.client = client
        tag = editing?.tagName ?? ""
        target = repository.defaultBranch
        title = editing?.name ?? ""
        body = editing?.body ?? ""
        isDraft = editing?.draft ?? false
        isPrerelease = editing?.prerelease ?? false
    }

    private var tagName: String { tag.trimmingCharacters(in: .whitespaces) }

    /// True when publishing makes the tag. Unknown tags count as new: GitHub ignores the branch for a tag that exists.
    public var isNewTag: Bool {
        editing == nil && tags.value?.contains(tagName) != true
    }

    public var problem: String? { ReleaseRules.problem(tag: tag) }

    /// True when saving makes public something that is not public yet.
    public var publishes: Bool { !isDraft && editing?.draft != false }

    /// What the button that saves is called: it names what saving does.
    public var saveTitle: String {
        if publishes { return "Publish release" }
        if editing == nil { return "Save draft" }
        return isDraft ? "Save draft" : "Save changes"
    }

    /// What happens to the tag, which is the part of the form that is easy to get wrong. Nil until the
    /// tags are known, and for a release that already has its tag.
    public var tagNote: String? {
        guard editing == nil, problem == nil, tags.value != nil else { return nil }
        return isNewTag ? "New tag, made from \(target) when the release is published." : "Existing tag."
    }

    public func loadTags() async {
        guard tags.value == nil, !tags.isLoading else { return }
        tags = .loading
        do {
            tags = .loaded(try await client.tags(of: repository, page: 1).items.map(\.name))
        } catch {
            tags = .failed(error)
        }
    }

    /// Puts the notes GitHub writes into the description, and its title into an empty title.
    public func generateNotes() async {
        guard problem == nil else { return }
        let notes = await sender.run {
            try await self.client.generateReleaseNotes(in: self.repository, tag: self.tagName,
                                                       target: self.isNewTag ? self.target : nil, previousTag: self.previousTag)
        }
        guard let notes else { return }
        body = notes.body
        if title.trimmingCharacters(in: .whitespaces).isEmpty { title = notes.name }
    }

    /// Creates the release or saves the change. Nil when GitHub refused; the reason is in `sender`.
    public func save() async -> Release? {
        guard problem == nil else { return nil }
        let draft = ReleaseDraft(tagName: tagName, targetCommitish: isNewTag ? target : nil,
                                 name: title.trimmingCharacters(in: .whitespaces), body: body, draft: isDraft, prerelease: isPrerelease)
        return await sender.run {
            if let editing = self.editing {
                try await self.client.updateRelease(editing.id, to: draft, in: self.repository)
            } else {
                try await self.client.createRelease(draft, in: self.repository)
            }
        }
    }
}

/// One release on screen and what can be done with it.
@MainActor
@Observable
public final class ReleaseStore {
    public let repository: String
    public private(set) var release: Release
    /// The jobs of the workflows this release started.
    public private(set) var checks: Loadable<[Check]> = .idle
    public let sender = ChangeSender()

    private let client: GitHubClient

    public init(release: Release, repository: String, client: GitHubClient) {
        self.release = release
        self.repository = repository
        self.client = client
    }

    /// Takes the release as GitHub now has it. Whether it is the latest is not part of the answer, so it is kept.
    public func show(_ changed: Release) {
        var changed = changed
        changed.isLatest = release.isLatest
        release = changed
    }

    /// A draft starts nothing: its tag does not exist yet.
    public func loadChecks() async {
        guard !release.draft else { return }
        if checks.value == nil { checks = .loading }
        do {
            checks = .loaded(try await client.releaseChecks(in: repository, tag: release.tagName))
        } catch {
            checks = .failed(error)
        }
    }

    /// Called every few seconds while the screen is open. Does nothing unless a job is running.
    public func refreshRunningChecks() async {
        guard checks.value?.contains(where: { $0.state == .pending }) == true else { return }
        await loadChecks()
    }

    /// Makes a draft public. The watchers of the repository are notified.
    public func publish() async {
        if let changed = await sender.run({ try await self.client.updateRelease(self.release.id, to: ReleaseRules.published(self.release), in: self.repository) }) {
            show(changed)
            await loadChecks()
        }
    }

    /// True when the release is gone. Its tag stays.
    public func delete() async -> Bool {
        await sender.run { try await self.client.deleteRelease(self.release.id, in: self.repository) } != nil
    }

    /// Attaches a file and reads the release again, so the list of files is the one GitHub has.
    public func attach(_ data: Data, name: String, contentType: String) async {
        let changed = await sender.run {
            _ = try await self.client.uploadAsset(data, name: name, contentType: contentType, to: self.release)
            return try await self.client.release(self.release.id, in: self.repository)
        }
        if let changed { show(changed) }
    }

    /// The bytes of an attached file, or nil when GitHub refused.
    public func data(of asset: ReleaseAsset) async -> Data? {
        guard let id = asset.id else { return nil }
        return await sender.run { try await self.client.assetData(id, in: self.repository) }
    }
}
