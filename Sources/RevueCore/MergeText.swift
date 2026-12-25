import GitHubAPI

/// The words about merging that the Mac and the iPhone both show.
public enum MergeText {
    /// Said next to "Merge anyway...": the rules block the merge, and only someone who may bypass them gets it through.
    public static let bypassNote = "GitHub will refuse unless you may bypass the branch rules."

    /// Why a pull request cannot be merged from here, or nil when the merge button can be pressed.
    public static func obstacle(isDraft: Bool, mergeable: Bool?) -> String? {
        if isDraft { return "A draft cannot be merged. Mark it ready for review first." }
        if mergeable == false { return "The branch has conflicts with the base branch. Resolve them first." }
        return nil
    }
}

extension MergeMethod {
    public var title: String {
        switch self {
        case .merge: "Create a merge commit"
        case .squash: "Squash and merge"
        case .rebase: "Rebase and merge"
        }
    }

    public var explanation: String {
        switch self {
        case .merge: "All commits are kept and joined to the base branch with a merge commit."
        case .squash: "All commits become one commit on the base branch."
        case .rebase: "All commits are replayed onto the base branch, without a merge commit."
        }
    }
}

extension MergeStanding {
    public var title: String {
        switch self {
        case .checking: "Checking whether this can be merged"
        case .conflicts: "This branch has conflicts"
        case .ready: "Ready to merge"
        case .blocked: "Merging is blocked"
        case .behind: "The branch is behind"
        case .unstable: "Checks are not green"
        case .noConflicts: "No conflicts"
        }
    }

    public var detail: String {
        switch self {
        case .checking: "GitHub is still working it out. Reload in a moment."
        case .conflicts: "Resolve them with the base branch before merging."
        case .ready: "No conflicts with the base branch."
        case .blocked: "A required review or check is missing. There are no conflicts."
        case .behind: "No conflicts, but the base branch has moved on."
        case .unstable: "No conflicts, but some checks are failing or still running."
        case .noConflicts: "No conflicts with the base branch."
        }
    }
}
