import Foundation

/// A run of lines last changed by the same commit.
public struct BlameRange: Decodable, Equatable, Sendable {
    public struct Commit: Decodable, Equatable, Sendable {
        public struct Author: Decodable, Equatable, Sendable {
            public let name: String?
            /// The GitHub user, when the commit email is linked to an account.
            public let user: Owner?
        }

        public let oid: String
        public let messageHeadline: String
        public let committedDate: Date
        public let url: URL
        public let author: Author?

        public var authorName: String { author?.user?.login ?? author?.name ?? "Unknown" }
    }

    /// First and last line, starting at 1.
    public let startingLine: Int
    public let endingLine: Int
    public let commit: Commit
}

extension GitHubClient {
    /// Who last changed each line of a file. Only GraphQL has blame.
    public func blame(of repository: Repository, ref: String, path: String) async throws -> [BlameRange] {
        struct Variables: Encodable {
            let owner: String
            let name: String
            let expression: String
            let path: String
        }
        struct Result: Decodable {
            struct Repository: Decodable {
                struct Object: Decodable {
                    struct Blame: Decodable { let ranges: [BlameRange] }
                    /// Missing when the ref points at something that is not a commit.
                    let blame: Blame?
                }
                let object: Object?
            }
            let repository: Repository?
        }
        let (owner, name) = try Self.ownerAndName(repository.fullName)
        let query = """
            query($owner: String!, $name: String!, $expression: String!, $path: String!) {
              repository(owner: $owner, name: $name) { object(expression: $expression) { ... on Commit {
                blame(path: $path) { ranges { startingLine endingLine
                  commit { oid messageHeadline committedDate url author { name user { login avatarUrl } } } } }
              } } }
            }
            """
        let result: Result = try await graphQL(query, variables: Variables(owner: owner, name: name, expression: ref, path: path))
        // A repository or a ref the token cannot see comes back as null, not as an error.
        guard let blame = result.repository?.object?.blame else { throw GitHubError.http(status: 404, message: nil) }
        return blame.ranges
    }
}
