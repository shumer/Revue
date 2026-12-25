import GitHubAPI
import RevueCore
import Testing

@Suite struct MergeTextTests {
    @Test func aDraftCannotBeMergedWhateverGitHubSaysAboutConflicts() {
        #expect(MergeText.obstacle(isDraft: true, mergeable: true)?.contains("draft") == true)
        #expect(MergeText.obstacle(isDraft: true, mergeable: false)?.contains("draft") == true)
    }

    @Test func conflictsStandInTheWay() {
        #expect(MergeText.obstacle(isDraft: false, mergeable: false)?.contains("conflicts") == true)
    }

    @Test func nothingStandsInTheWayOfAMergeableOrAnUncheckedPullRequest() {
        #expect(MergeText.obstacle(isDraft: false, mergeable: true) == nil)
        // GitHub has not worked it out yet: the button stays, and GitHub answers the press.
        #expect(MergeText.obstacle(isDraft: false, mergeable: nil) == nil)
    }

    @Test func theNoteOnABlockedMergeSaysWhoGetsItThrough() {
        #expect(MergeText.bypassNote.contains("bypass"))
    }

    @Test func everyMethodAndStandingHasItsOwnWords() {
        #expect(Set(MergeMethod.allCases.map(\.title)).count == MergeMethod.allCases.count)
        #expect(MergeMethod.allCases.allSatisfy { !$0.explanation.isEmpty })
        let standings: [MergeStanding] = [.checking, .conflicts, .ready, .blocked, .behind, .unstable, .noConflicts]
        #expect(Set(standings.map(\.title)).count == standings.count)
        #expect(standings.allSatisfy { !$0.detail.isEmpty })
    }
}
