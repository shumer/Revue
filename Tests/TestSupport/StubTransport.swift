import Foundation
import Synchronization
import GitHubAPI

/// Answers requests from a table keyed by URL path and records what was asked.
public final class StubTransport: HTTPTransport {
    public struct Reply: Sendable {
        public var status: Int
        public var headers: [String: String]
        public var body: String

        public init(status: Int = 200, headers: [String: String] = [:], body: String = "{}") {
            self.status = status
            self.headers = headers
            self.body = body
        }
    }

    public struct MissingReply: Error {
        public let path: String
    }

    private let replies: Mutex<[String: [Reply]]>
    private let recorded = Mutex<[URLRequest]>([])

    /// Every request for a path gets the same reply.
    public init(replies: [String: Reply]) {
        self.replies = Mutex(replies.mapValues { [$0] })
    }

    /// Requests for a path get the replies in order; the last one repeats.
    public init(sequences: [String: [Reply]]) {
        replies = Mutex(sequences)
    }

    public var requests: [URLRequest] { recorded.withLock { $0 } }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        recorded.withLock { $0.append(request) }
        guard let url = request.url else { throw MissingReply(path: "") }
        let reply = replies.withLock { table -> Reply? in
            guard let queue = table[url.path], let first = queue.first else { return nil }
            if queue.count > 1 { table[url.path] = Array(queue.dropFirst()) }
            return first
        }
        guard let reply, let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers) else {
            throw MissingReply(path: url.path)
        }
        return (Data(reply.body.utf8), response)
    }
}
