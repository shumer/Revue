import Foundation
import GitHubAPI
import Testing
@testable import RevueCore

struct PullRequestGroupsTests {
    private func item(_ repository: String, _ number: Int, updated: Double = 0) -> PullRequestSummary {
        PullRequestSummary(ref: PullRequestRef(repository: repository, number: number), title: "", status: .open, author: nil,
                           updatedAt: Date(timeIntervalSince1970: updated))
    }

    @Test func repositoriesStandByNameAndTheNewestNumberFirstWhateverWasUpdatedLast() {
        let items = [item("octo/web", 9, updated: 50), item("octo/Api", 2, updated: 40), item("octo/web", 100, updated: 1),
                     item("octo/Api", 30, updated: 3), item("octo/web", 10, updated: 90)]
        let groups = items.groupedByRepository
        #expect(groups.map(\.title) == ["octo/Api", "octo/web"])
        #expect(groups.map { $0.items.map(\.ref.number) } == [[30, 2], [100, 10, 9]])
        #expect(items.reversed().groupedByRepository == groups)
    }

    @Test func oneRepositoryIsOneGroupAndNothingIsNone() {
        #expect([item("octo/web", 1)].groupedByRepository == [ItemGroup(title: "octo/web", items: [item("octo/web", 1)])])
        #expect([PullRequestSummary]().groupedByRepository.isEmpty)
        // The same name under two owners is two repositories.
        #expect([item("octo/web", 1), item("ann/web", 1)].groupedByRepository.map(\.title) == ["ann/web", "octo/web"])
    }
}
