import Foundation

public struct ShortifyError: LocalizedError, Sendable {
    public let code: String
    public let message: String
    public let status: Int
    public let requestId: String?
    public let retryAfter: Int?
    public let details: JSONValue?

    public var errorDescription: String? { message }

    init(_ code: String, _ message: String, status: Int = 0, requestId: String? = nil,
         retryAfter: Int? = nil, details: JSONValue? = nil) {
        self.code = code
        self.message = message
        self.status = status
        self.requestId = requestId
        self.retryAfter = retryAfter
        self.details = details
    }
}

public struct ShortifyConfig: Sendable {
    public let environment: String
    public let baseURL: String
    public let timeout: TimeInterval

    public init(environment: String = "live", baseURL: String = "https://api.shortify.com", timeout: TimeInterval = 10) {
        self.environment = environment
        self.baseURL = baseURL
        self.timeout = timeout
    }
}

private struct Envelope: Decodable {
    struct Failure: Decodable {
        let code: String
        let message: String
        let details: JSONValue?
    }
    let success: Bool
    let requestId: String?
    let error: Failure?
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum Scope: String {
    case short = "short-links"
    case app = "deep-links"

    var prefixes: [String] {
        switch self {
        case .short: return ["pk_live_", "sk_mobile_"]
        case .app: return ["pk_app_live_", "sk_app_", "sk_deep_"]
        }
    }
}

final class Transport: Sendable {
    let origin: URL
    private let session: URLSession
    private let key: String
    let environment: String

    func compatible(with other: Transport) -> Bool {
        key == other.key && session.configuration.timeoutIntervalForRequest == other.session.configuration.timeoutIntervalForRequest
    }

    init(scope: Scope, key: String, config: ShortifyConfig) throws {
        guard scope.prefixes.contains(where: { key.count > $0.count && key.hasPrefix($0) }),
              key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw ShortifyError("invalid_key", "Use a scoped Shortify client key for this client.")
        }
        guard let parts = URLComponents(string: config.baseURL), let host = parts.host, !host.isEmpty,
              parts.scheme == "https" || (parts.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host)),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              (parts.path.isEmpty || parts.path == "/"), let base = parts.url,
              config.timeout.isFinite, config.timeout > 0, !config.environment.isEmpty,
              config.environment.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw ShortifyError("invalid_config", "Check the HTTPS origin, timeout and environment.")
        }
        origin = base.appendingPathComponent("v1/client/" + scope.rawValue)
        self.key = key
        environment = config.environment
        let settings = URLSessionConfiguration.ephemeral
        settings.httpCookieStorage = nil
        settings.urlCache = nil
        settings.urlCredentialStorage = nil
        settings.timeoutIntervalForRequest = config.timeout
        settings.timeoutIntervalForResource = config.timeout
        session = URLSession(configuration: settings)
    }

    deinit { session.invalidateAndCancel() }

    func send<Body: Encodable, Value: Decodable & Sendable>(_ endpoint: String, _ body: Body,
                                                          expectedStatus: Int? = nil) async throws -> Response<Value> {
        var request = URLRequest(url: origin.appendingPathComponent(endpoint))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(key, forHTTPHeaderField: "api-key")
        request.setValue("ios", forHTTPHeaderField: "x-shortify-platform")
        request.setValue(environment, forHTTPHeaderField: "x-shortify-environment")
        request.setValue("shortify-swift", forHTTPHeaderField: "x-shortify-sdk-name")
        request.setValue("0.2.0", forHTTPHeaderField: "x-shortify-sdk-version")
        request.httpBody = try JSONEncoder().encode(body)

        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request, delegate: NoRedirect())
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            if (error as? URLError)?.code == .timedOut {
                throw ShortifyError("timeout", "Shortify request timed out.")
            }
            throw ShortifyError("transport_error", "Shortify request failed.")
        }
        let (data, raw) = result
        let response = raw as? HTTPURLResponse
        let status = response?.statusCode ?? 0
        let decoder = JSONDecoder()
        let envelope = try? decoder.decode(Envelope.self, from: data)
        let id = envelope?.requestId ?? response?.value(forHTTPHeaderField: "X-Request-Id")
        let retry = response?.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
        if let error = envelope?.error, envelope?.success == false {
            throw ShortifyError(error.code, error.message, status: status, requestId: id, retryAfter: retry, details: error.details)
        }
        guard (200..<300).contains(status), expectedStatus == nil || expectedStatus == status, envelope?.success == true,
              let decoded = try? decoder.decode(Response<Value>.self, from: data) else {
            throw ShortifyError("invalid_response", "Invalid Shortify response.", status: status, requestId: id, retryAfter: retry)
        }
        return decoded
    }
}
