import Foundation
import GitHubAPI

/// Rows of a list under one heading.
public struct ItemGroup<Item> {
    public let title: String
    public let items: [Item]
}

extension ItemGroup: Equatable where Item: Equatable {}

extension Array where Element == PullRequestSummary {
    /// The pull requests of each repository, repositories by name and the newest number first. The time of the
    /// last update decides nothing here: one change of labels in bulk would shuffle the whole list.
    public var groupedByRepository: [ItemGroup<PullRequestSummary>] {
        Dictionary(grouping: self, by: \.ref.repository)
            .map { ItemGroup(title: $0.key, items: $0.value.sorted { $0.ref.number > $1.ref.number }) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}
