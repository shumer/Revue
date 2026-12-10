import Foundation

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

/// The single entry point for GitHub REST calls. Screens never build requests themselves.
public struct GitHubClient: Sendable {
    public static let defaultBaseURL = URL(string: "https://api.github.com")!

    public let baseURL: URL
    private let token: String
    private let transport: any HTTPTransport

    public init(baseURL: URL = GitHubClient.defaultBaseURL, token: String, transport: any HTTPTransport = URLSessionTransport()) {
        self.baseURL = baseURL
        self.token = token
        self.transport = transport
    }

    public func get<Value: Decodable & Sendable>(
        _ path: String,
        query: [URLQueryItem] = [],
        as type: Value.Type = Value.self
    ) async throws -> GitHubResponse<Value> {
        var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw GitHubError.invalidResponse }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Revue", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await transport.send(request)
        let headers = ResponseHeaders(response)
        guard (200..<300).contains(response.statusCode) else {
            throw Self.error(status: response.statusCode, headers: headers, body: data)
        }
        return GitHubResponse(value: try Self.decoder.decode(Value.self, from: data), headers: headers)
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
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
