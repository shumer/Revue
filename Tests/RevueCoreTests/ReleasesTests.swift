import Foundation
import GitHubAPI
import TestSupport
import Testing
@testable import RevueCore

@MainActor
@Suite struct ReleasesTests {
    private let repository = Repository(id: 1, name: "revue", fullName: "octo/revue", owner: Owner(login: "octo"),
                                        htmlUrl: URL(string: "https://github.com/octo/revue")!)

    private func json(id: Int = 30, tag: String = "v1.0.0", draft: Bool = false, assets: String = "") -> String {
        """
        {"id": \(id), "tag_name": "\(tag)", "name": "One", "body": "Notes", "html_url": "https://github.com/octo/revue/releases/tag/\(tag)",
         "draft": \(draft), "prerelease": false, "assets": [\(assets)],
         "upload_url": "https://uploads.github.com/repos/octo/revue/releases/\(id)/assets{?name,label}"}
        """
    }

    private func sent(_ request: URLRequest?) throws -> [String: Any] {
        let data = try #require(request?.httpBody)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func decoded(_ text: String) throws -> Release {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Release.self, from: Data(text.utf8))
    }

    @Test func aReleaseIsCalledByItsNameOrByItsTag() throws {
        #expect(try decoded(json()).title == "One")
        let unnamed = Release(tagName: "v2", htmlUrl: repository.htmlUrl, assets: [], name: "  ")
        #expect(unnamed.title == "v2")
        #expect(ReleaseText.deleting(tag: "v2").contains("The tag v2 stays"))
    }

    @Test func theSaveButtonNamesWhatSavingDoes() throws {
        let client = GitHubClient(token: "t", transport: StubTransport(replies: [:]))
        let new = ReleaseFormStore(repository: repository, branches: ["main"], client: client)
        // A new release starts as one that is published at once.
        #expect(new.publishes == !new.isDraft)
        new.isDraft = true
        #expect(!new.publishes)
        #expect(new.saveTitle == "Save draft")
        new.isDraft = false
        #expect(new.publishes)
        #expect(new.saveTitle == "Publish release")
        // The tags are not known yet, so nothing is said about the tag.
        #expect(new.tagNote == nil)

        let published = ReleaseFormStore(repository: repository, branches: ["main"], editing: try decoded(json()), client: client)
        #expect(!published.publishes)
        #expect(published.saveTitle == "Save changes")
        #expect(published.tagNote == nil)
        let draft = ReleaseFormStore(repository: repository, branches: ["main"], editing: try decoded(json(draft: true)), client: client)
        #expect(draft.saveTitle == "Save draft")
        draft.isDraft = false
        #expect(draft.publishes)
    }

    @Test func aTagIsNeededAndCannotHoldSpaces() {
        #expect(ReleaseRules.problem(tag: "") != nil)
        #expect(ReleaseRules.problem(tag: "   ") != nil)
        #expect(ReleaseRules.problem(tag: "v 1") != nil)
        #expect(ReleaseRules.problem(tag: " v1.0.0 ") == nil)
    }

    @Test func theListMarksTheLatestAndLivesWithoutOne() async throws {
        let list = "[\(json(id: 31, tag: "v1.1.0", draft: true)), \(json())]"
        let transport = StubTransport(replies: [
            "/repos/octo/revue/releases": .init(body: list),
            "/repos/octo/revue/releases/latest": .init(body: json())
        ])
        let store = PagedStore(releasesOf: "octo/revue", client: GitHubClient(token: "t", transport: transport))
        await store.load("octo/revue")
        #expect(store.items.map(\.isLatest) == [false, true])
        // Without an answer about the workflows the rows have no build mark.
        #expect(store.items.map(\.build) == [nil, nil])

        let none = StubTransport(replies: [
            "/repos/octo/revue/releases": .init(body: "[\(json(draft: true))]"),
            "/repos/octo/revue/releases/latest": .init(status: 404, body: #"{"message": "Not Found"}"#)
        ])
        let drafts = PagedStore(releasesOf: "octo/revue", client: GitHubClient(token: "t", transport: none))
        await drafts.load("octo/revue")
        #expect(drafts.items.map(\.isLatest) == [false] && drafts.state.error == nil)

        let broken = StubTransport(replies: ["/repos/octo/revue/releases": .init(status: 500, body: "{}")])
        let failed = PagedStore(releasesOf: "octo/revue", client: GitHubClient(token: "t", transport: broken))
        await failed.load("octo/revue")
        #expect(failed.state.error != nil && failed.items.isEmpty)
    }

    @Test func aNewTagIsMadeFromTheChosenBranchAndAnExistingOneIsLeftAlone() async throws {
        let transport = StubTransport(replies: [
            "/repos/octo/revue/tags": .init(body: #"[{"name": "v1.0.0"}]"#),
            "/repos/octo/revue/releases/generate-notes": .init(body: #"{"name": "v1.1.0", "body": "Changes"}"#),
            "/repos/octo/revue/releases": .init(status: 201, body: json(id: 31, tag: "v1.1.0"))
        ])
        let form = ReleaseFormStore(repository: repository, branches: ["main", "next"], client: GitHubClient(token: "t", transport: transport))
        #expect(form.target == "main" && form.problem != nil)
        #expect(await form.save() == nil && transport.requests.isEmpty)

        await form.loadTags()
        form.tag = " v1.1.0 "
        form.target = "next"
        #expect(form.isNewTag)
        await form.generateNotes()
        #expect(form.body == "Changes" && form.title == "v1.1.0")
        var payload = try sent(transport.requests[1])
        #expect(payload["tag_name"] as? String == "v1.1.0" && payload["target_commitish"] as? String == "next")

        // A title that is typed already is kept.
        form.title = "Mine"
        form.previousTag = "v1.0.0"
        await form.generateNotes()
        #expect(form.title == "Mine")
        #expect(try sent(transport.requests[2])["previous_tag_name"] as? String == "v1.0.0")

        form.isDraft = true
        #expect(await form.save()?.id == 31)
        payload = try sent(transport.requests[3])
        #expect(payload["name"] as? String == "Mine" && payload["draft"] as? Bool == true && payload["target_commitish"] as? String == "next")

        form.tag = "v1.0.0"
        #expect(!form.isNewTag)
        _ = await form.save()
        #expect(try sent(transport.requests[4])["target_commitish"] == nil)
    }

    @Test func aChangeIsSentToTheReleaseAndARefusalStaysInTheForm() async throws {
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/releases/30": [.init(body: json()), .init(status: 422, body: #"{"message": "Validation Failed"}"#)]
        ])
        let form = ReleaseFormStore(repository: repository, branches: [], editing: try decoded(json()), client: GitHubClient(token: "t", transport: transport))
        #expect(form.tag == "v1.0.0" && form.title == "One" && form.body == "Notes" && !form.isNewTag && form.branches == ["main"])
        form.isPrerelease = true
        #expect(await form.save() != nil)
        #expect(transport.requests[0].httpMethod == "PATCH")
        #expect(try sent(transport.requests[0])["prerelease"] as? Bool == true)

        #expect(await form.save() == nil)
        #expect(form.sender.error as? GitHubError == .http(status: 422, message: "Validation Failed"))
    }

    @Test func aDraftIsPublishedFilesComeAndGoAndTheReleaseIsDeleted() async throws {
        let asset = #"{"id": 9, "name": "a.zip", "size": 3, "browser_download_url": "https://github.com/octo/revue/releases/download/v1.0.0/a.zip"}"#
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/releases/30": [.init(body: json()), .init(body: json(assets: asset)), .init(status: 204, body: "")],
            "/repos/octo/revue/releases/30/assets": [.init(status: 201, body: asset)],
            "/repos/octo/revue/releases/assets/9": [.init(body: "zip"), .init(status: 404, body: #"{"message": "Not Found"}"#)]
        ])
        var draft = try decoded(json(draft: true))
        draft.isLatest = true
        let store = ReleaseStore(release: draft, repository: "octo/revue", client: GitHubClient(token: "t", transport: transport))

        await store.publish()
        #expect(!store.release.draft && store.release.isLatest == true)
        let payload = try sent(transport.requests[0])
        #expect(payload["draft"] as? Bool == false && payload["tag_name"] as? String == "v1.0.0" && payload["name"] as? String == "One")

        await store.attach(Data("zip".utf8), name: "a.zip", contentType: "application/zip")
        #expect(store.release.assets.map(\.name) == ["a.zip"])
        let file = try #require(store.release.assets.first)
        #expect(await store.data(of: file) == Data("zip".utf8))
        #expect(await store.data(of: file) == nil && store.sender.error != nil)

        #expect(await store.delete())
        #expect(transport.requests.last?.httpMethod == "DELETE")
    }

    @Test func aRowSumsUpTheWorkflowsOfItsTagAndADraftHasNone() throws {
        let failed = Check(id: "a", name: "Release", state: .failure)
        let passed = Check(id: "b", name: "Notify", state: .success)
        let running = Check(id: "c", name: "Release", state: .pending)
        let releases = [try decoded(json(id: 1, tag: "v3")), try decoded(json(id: 2, tag: "v2")), try decoded(json(id: 3, tag: "v1")),
                        try decoded(json(id: 4, tag: "v0", draft: true))]
        let marked = ReleaseRules.marking(latest: "v3", runs: ["v3": [passed, running], "v2": [failed, passed], "v0": [passed]], in: releases)
        #expect(marked.map(\.build) == [.pending, .failure, nil, nil])
        #expect(marked.map(\.isLatest) == [true, false, false, false])
    }

    @Test func theJobsOfAReleaseAreLoadedAndReadAgainOnlyWhileOneRuns() async throws {
        func runs(_ status: String, _ conclusion: String) -> String {
            #"{"workflow_runs": [{"id": 5, "name": "Release", "head_branch": "v1.0.0", "status": "\#(status)", "conclusion": \#(conclusion)}]}"#
        }
        let transport = StubTransport(sequences: [
            "/repos/octo/revue/actions/runs": [.init(body: runs("in_progress", "null")), .init(body: runs("completed", #""success""#)),
                                                .init(status: 500, body: "{}")],
            "/repos/octo/revue/actions/runs/5/jobs": [.init(body: #"{"jobs": []}"#)]
        ])
        let client = GitHubClient(token: "t", transport: transport)
        let store = ReleaseStore(release: try decoded(json()), repository: "octo/revue", client: client)

        await store.loadChecks()
        #expect(store.checks.value?.map(\.state) == [.pending])
        await store.refreshRunningChecks()
        #expect(store.checks.value?.map(\.state) == [.success])
        let asked = transport.requests.count
        await store.refreshRunningChecks()
        #expect(transport.requests.count == asked)
        await store.loadChecks()
        #expect(store.checks.error != nil)

        let draft = ReleaseStore(release: try decoded(json(draft: true)), repository: "octo/revue", client: client)
        await draft.loadChecks()
        #expect(draft.checks.value == nil && transport.requests.count == asked + 1)
    }
}
