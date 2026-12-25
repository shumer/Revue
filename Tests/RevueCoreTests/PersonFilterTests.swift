import Foundation
import GitHubAPI
import RevueCore
import Testing

@Suite struct PersonFilterTests {
    private let people = [Owner(login: "ann"), Owner(login: "Annika"), Owner(login: "bob")]

    @Test func nothingTypedListsEveryoneWhoIsNotExcluded() {
        let offer = PersonFilter.offer(from: people, excluded: ["bob"], typed: "  ")
        #expect(offer.listed.map(\.login) == ["ann", "Annika"])
        #expect(offer.typed == nil)
    }

    @Test func typingNarrowsTheListWithoutMindingCase() {
        let offer = PersonFilter.offer(from: people, excluded: [], typed: "ANN")
        #expect(offer.listed.map(\.login) == ["ann", "Annika"])
        // "ann" is listed exactly, so it is not offered a second time.
        #expect(offer.typed == nil)
    }

    @Test func aLoginNobodyListedHasCanStillBeNamed() {
        let offer = PersonFilter.offer(from: people, excluded: [], typed: " anni ")
        #expect(offer.listed.map(\.login) == ["Annika"])
        #expect(offer.typed == "anni")
        let nobody = PersonFilter.offer(from: [], excluded: [], typed: "zed")
        #expect(nobody.listed.isEmpty)
        #expect(nobody.typed == "zed")
    }

    @Test func anExcludedPersonCanBeNamedByHand() {
        // Excluding only hides the row; GitHub decides what naming the person does.
        let offer = PersonFilter.offer(from: people, excluded: ["bob"], typed: "bob")
        #expect(offer.listed.isEmpty)
        #expect(offer.typed == "bob")
    }
}

@Suite struct DurationTextTests {
    private let start = Date(timeIntervalSince1970: 1_000)

    @Test func aFinishedThingSaysHowLongItTook() {
        // The words for the units follow the language of the system, so only the numbers are checked.
        let text = DurationText.between(start, to: start.addingTimeInterval(72.4))
        #expect(text?.contains("1") == true)
        #expect(text?.contains("12") == true)
        #expect(DurationText.between(start, to: start) != nil)
    }

    @Test func aRunningOrUnstartedThingSaysNothing() {
        #expect(DurationText.between(start, to: nil) == nil)
        #expect(DurationText.between(nil, to: start) == nil)
        #expect(DurationText.between(start, to: start.addingTimeInterval(-5)) == nil)
    }
}

@Suite struct JobLogUnavailableTests {
    @Test func aLogGitHubNoLongerKeepsIsSaidSo() {
        #expect(JobLog.unavailable(GitHubError.http(status: 410, message: "Gone")).contains("no longer keeps"))
        #expect(JobLog.unavailable(GitHubError.http(status: 404, message: "Not Found")).contains("no longer keeps"))
    }

    @Test func anyOtherFailureIsDescribedAsUsual() {
        let error = GitHubError.http(status: 500, message: "boom")
        #expect(JobLog.unavailable(error) == ErrorText.describe(error))
    }
}
