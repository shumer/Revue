import Foundation
import Testing
@testable import GitHubAPI

/// Answers requests from a table keyed by URL path.
struct StubTransport: HTTPTransport {
    struct Reply {
        var status = 200
        var headers: [String: String] = [:]
        var body = "{}"
    }

    let replies: [String: Reply]

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let reply = try #require(replies[url.path])
        let response = try #require(HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers))
        return (Data(reply.body.utf8), response)
    }
}
