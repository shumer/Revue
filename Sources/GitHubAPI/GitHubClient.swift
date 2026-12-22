import Foundation
import Synchronization

/// Sends a prepared request and returns the raw body with the HTTP response.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init() {
        // Tokens travel in headers, so nothing from the session may be written to disk.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.invalidResponse }
        return (data, http)
    }
}

public enum GitHubError: Error, Equatable, Sendable {
    case invalidResponse
    case unauthorized
    case ssoRequired(authorizationURL: URL?)
    case rateLimited(resetAt: Date?)
    case http(status: Int, message: String?)
    /// GraphQL answers 200 and reports the failure in the body.
    case graphQL(message: String)
}

/// Response headers with case-insensitive lookup.
public struct ResponseHeaders: Sendable, Equatable {
    private let fields: [String: String]

    public init(_ fields: [String: String]) {
        self.fields = Dictionary(fields.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    init(_ response: HTTPURLResponse) {
        var fields: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            if let key = key as? String, let value = value as? String { fields[key] = value }
        }
        self.init(fields)
    }

    public subscript(name: String) -> String? { fields[name.lowercased()] }
}

public struct GitHubResponse<Value: Sendable>: Sendable {
    public let value: Value
    public let headers: ResponseHeaders
}

public struct Page<Item: Sendable>: Sendable {
    public let items: [Item]
    public let hasNext: Bool
    /// The number of pages, when GitHub reported it.
    public let pageCount: Int?

    public init(items: [Item], hasNext: Bool, pageCount: Int? = nil) {
        self.items = items
        self.hasNext = hasNext
        self.pageCount = pageCount
    }
}

/// Bodies kept in memory for conditional requests. One cache belongs to one client, so to one account.
final class ResponseCache: Sendable {
    struct Key: Hashable { let url: URL; let accept: String }
    struct Entry { let etag: String; let data: Data; let headers: ResponseHeaders }

    private static let entryLimit = 300
    private static let bodyLimit = 2_000_000
    private let entries = Mutex<[Key: Entry]>([:])

    func entry(for key: Key) -> Entry? {
        entries.withLock { $0[key] }
    }

    func store(_ entry: Entry, for key: Key) {
        guard entry.data.count <= Self.bodyLimit else { return }
        entries.withLock {
            // The cache only saves requests, so dropping everything at the limit is safe.
            if $0.count >= Self.entryLimit { $0.removeAll() }
            $0[key] = entry
        }
    }
}

public enum HTTPMethod: String, Sendable {
    case get = "GET", post = "POST", patch = "PATCH", put = "PUT", delete = "DELETE"
}

/// The single entry point for GitHub REST calls. Screens never build requests themselves.
public struct GitHubClient: Sendable {
    public static let defaultBaseURL = URL(string: "https://api.github.com")!

    public let baseURL: URL
    /// Nil for calls that need no account, such as the check for a newer release of this app.
    private let token: String?
    private let transport: any HTTPTransport
    private let cache = ResponseCache()

    public init(baseURL: URL = GitHubClient.defaultBaseURL, token: String?, transport: any HTTPTransport = URLSessionTransport()) {
        self.baseURL = baseURL
        self.token = token
        self.transport = transport
    }

    public func get<Value: Decodable & Sendable>(
        _ path: String,
        query: [URLQueryItem] = [],
        as type: Value.Type = Value.self
    ) async throws -> GitHubResponse<Value> {
        let (data, headers) = try await perform(path, query: query, accept: "application/vnd.github+json")
        return GitHubResponse(value: try Self.decoder.decode(Value.self, from: data), headers: headers)
    }

    /// One page of a list endpoint. Pages start at 1.
    public func list<Item: Decodable & Sendable>(
        _ path: String,
        query: [URLQueryItem] = [],
        page: Int = 1,
        perPage: Int = 100,
        of type: Item.Type = Item.self
    ) async throws -> Page<Item> {
        let paging = [URLQueryItem(name: "per_page", value: String(perPage)), URLQueryItem(name: "page", value: String(page))]
        let response: GitHubResponse<[Item]> = try await get(path, query: query + paging)
        let link = response.headers["Link"]
        // The last page carries no "last" link, so there the current page is the count.
        return Page(items: response.value, hasNext: Self.hasNextPage(link), pageCount: Self.lastPage(link) ?? page)
    }

    /// Every page of a list, in order, up to `maxPages` of them. `hasNext` then says that GitHub has more.
    public func listAll<Item: Decodable & Sendable>(
        _ path: String,
        query: [URLQueryItem] = [],
        maxPages: Int = 5,
        of type: Item.Type = Item.self
    ) async throws -> Page<Item> {
        var items: [Item] = []
        var page = 1
        while true {
            let next: Page<Item> = try await list(path, query: query, page: page)
            items += next.items
            guard next.hasNext, page < maxPages else {
                return Page(items: items, hasNext: next.hasNext, pageCount: next.pageCount)
            }
            page += 1
        }
    }

    /// Sends a change that takes no body, such as starting a job again.
    public func post(_ path: String) async throws {
        _ = try await perform(path, query: [], accept: "application/vnd.github+json", method: .post)
    }

    /// The body as sent, for endpoints that return a file instead of JSON.
    public func getData(_ path: String, query: [URLQueryItem] = [], accept: String) async throws -> Data {
        try await perform(path, query: query, accept: accept).0
    }

    /// Sends a change to GitHub and decodes the answer. Never cached, never repeated.
    public func send<Body: Encodable & Sendable, Value: Decodable & Sendable>(
        _ method: HTTPMethod,
        _ path: String,
        body: Body,
        as type: Value.Type = Value.self
    ) async throws -> Value {
        let (data, _) = try await perform(path, query: [], accept: "application/vnd.github+json", method: method,
                                          body: try Self.encoder.encode(body))
        return try Self.decoder.decode(Value.self, from: data)
    }

    /// Sends a change whose answer carries nothing we use, or no body at all (204).
    public func send<Body: Encodable & Sendable>(_ method: HTTPMethod, _ path: String, body: Body) async throws {
        _ = try await perform(path, query: [], accept: "application/vnd.github+json", method: method, body: try Self.encoder.encode(body))
    }

    /// Deletes something that takes no body.
    public func delete(_ path: String) async throws {
        _ = try await perform(path, query: [], accept: "application/vnd.github+json", method: .delete)
    }

    /// Runs a GraphQL query or mutation. Used only where REST has no equivalent (review threads).
    public func graphQL<Variables: Encodable & Sendable, Value: Decodable & Sendable>(
        _ query: String,
        variables: Variables,
        as type: Value.Type = Value.self
    ) async throws -> Value {
        // Variable names are part of the query, so they are sent as written, not in snake case.
        let body = try JSONEncoder().encode(GraphQLRequest(query: query, variables: variables))
        let (data, _) = try await perform("graphql", query: [], accept: "application/json", method: .post, body: body, from: graphQLBaseURL)
        let response = try Self.decoder.decode(GraphQLResponse<Value>.self, from: data)
        if let failure = response.errors?.first { throw GitHubError.graphQL(message: failure.message) }
        guard let value = response.data else { throw GitHubError.invalidResponse }
        return value
    }

    /// GitHub Enterprise Server keeps REST under "/api/v3" and GraphQL under "/api/graphql".
    var graphQLBaseURL: URL {
        baseURL.lastPathComponent == "v3" ? baseURL.deletingLastPathComponent() : baseURL
    }

    /// Sends a file as the body of a request, to a host that takes uploads. The host is checked first:
    /// the token goes only to the API host of this client or to GitHub's own upload host.
    public func upload<Value: Decodable & Sendable>(_ data: Data, contentType: String, to url: URL, query: [URLQueryItem],
                                                    as type: Value.Type = Value.self) async throws -> Value {
        let isOwnHost = url.host() == baseURL.host()
        let isGitHubUploads = baseURL.host() == "api.github.com" && url.host() == "uploads.github.com"
        guard url.scheme == "https", isOwnHost || isGitHubUploads else { throw GitHubError.invalidResponse }
        let (answer, _) = try await perform(url.lastPathComponent, query: query, accept: "application/vnd.github+json", method: .post,
                                            body: data, contentType: contentType, from: url.deletingLastPathComponent())
        return try Self.decoder.decode(Value.self, from: answer)
    }

    private func perform(_ path: String, query: [URLQueryItem], accept: String, method: HTTPMethod = .get, body: Data? = nil,
                         contentType: String = "application/json", from base: URL? = nil) async throws -> (Data, ResponseHeaders) {
        var components = URLComponents(url: (base ?? baseURL).appending(path: path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw GitHubError.invalidResponse }

        let cacheKey = ResponseCache.Key(url: url, accept: accept)
        // Only reads are conditional; a change must always reach GitHub.
        let cached = method == .get ? cache.entry(for: cacheKey) : nil
        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        if let body {
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Revue", forHTTPHeaderField: "User-Agent")
        if let cached { request.setValue(cached.etag, forHTTPHeaderField: "If-None-Match") }

        let (data, response) = try await transport.send(request)
        let headers = ResponseHeaders(response)
        // A 304 does not count against the rate limit, so the stored body is reused.
        if response.statusCode == 304, let cached { return (cached.data, cached.headers) }
        guard (200..<300).contains(response.statusCode) else {
            throw Self.error(status: response.statusCode, headers: headers, body: data)
        }
        if method == .get, let etag = headers["ETag"] {
            cache.store(.init(etag: etag, data: data, headers: headers), for: cacheKey)
        }
        return (data, headers)
    }

    static func hasNextPage(_ linkHeader: String?) -> Bool {
        linkHeader?.split(separator: ",").contains { $0.contains("rel=\"next\"") } ?? false
    }

    /// The page number of the rel="last" link.
    static func lastPage(_ linkHeader: String?) -> Int? {
        guard let last = linkHeader?.split(separator: ",").first(where: { $0.contains("rel=\"last\"") }),
              let match = last.firstMatch(of: /[?&]page=(\d+)/) else { return nil }
        return Int(match.1)
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()

    static func error(status: Int, headers: ResponseHeaders, body: Data) -> GitHubError {
        if status == 401 { return .unauthorized }
        if status == 403, let sso = SSOHeader(headers["X-GitHub-SSO"]), case .required(let url) = sso {
            return .ssoRequired(authorizationURL: url)
        }
        if status == 403 || status == 429, headers["X-RateLimit-Remaining"] == "0" {
            let reset = headers["X-RateLimit-Reset"].flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:))
            return .rateLimited(resetAt: reset)
        }
        struct Payload: Decodable { let message: String? }
        let message = (try? JSONDecoder().decode(Payload.self, from: body))?.message
        return .http(status: status, message: message)
    }
}

/// Parsed `X-GitHub-SSO` header, sent when a token lacks SAML authorization for an organization.
enum SSOHeader: Equatable {
    case required(URL?)
    case partialResults(organizationCount: Int)

    init?(_ raw: String?) {
        guard let raw else { return nil }
        let parts = raw.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        func value(_ key: String) -> String? {
            parts.first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) }
        }
        switch parts.first {
        case "required":
            self = .required(value("url").flatMap(URL.init(string:)))
        case "partial-results":
            self = .partialResults(organizationCount: value("organizations")?.split(separator: ",").count ?? 0)
        default:
            return nil
        }
    }
}

private struct GraphQLRequest<Variables: Encodable>: Encodable {
    let query: String
    let variables: Variables
}

private struct GraphQLResponse<Value: Decodable>: Decodable {
    struct Failure: Decodable { let message: String }
    let data: Value?
    let errors: [Failure]?
}
