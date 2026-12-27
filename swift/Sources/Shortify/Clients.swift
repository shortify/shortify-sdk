import Foundation

/// Scoped link client. The app decides when to record a click or event.
public class LinkClient: @unchecked Sendable {
    let transport: Transport

    fileprivate init(_ transport: Transport) { self.transport = transport }

    public func resolve(_ link: LinkReference) async throws -> Response<Resolution> {
        try await transport.send("resolve", link.fields)
    }

    public func click(_ link: LinkReference, sessionId: String? = nil, installId: String? = nil,
                      deviceId: String? = nil) async throws -> Response<Click> {
        var fields = link.fields
        fields["sessionId"] = sessionId
        fields["installId"] = installId
        fields["deviceId"] = deviceId
        return try await transport.send("click", fields)
    }

    /// Accept only an exact HTTPS host. Discard query and fragment before resolving.
    public func handle(_ url: URL, host: String) async throws -> ResolvedLink? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.host?.lowercased() == host.lowercased(),
              parts.user == nil, parts.password == nil, parts.port == nil || parts.port == 443,
              !parts.path.contains("\\") else { return nil }
        parts.query = nil
        parts.fragment = nil
        parts.port = nil
        guard let clean = parts.url else { return nil }
        return try await resolve(.shortLink(clean)).data.link
    }

    public func handle(_ activity: NSUserActivity, host: String) async throws -> ResolvedLink? {
        guard activity.activityType == NSUserActivityTypeBrowsingWeb, let url = activity.webpageURL else { return nil }
        return try await handle(url, host: host)
    }

    public func publish(_ events: [CustomerEvent]) async throws -> Response<EventReceipt> {
        guard (1...50).contains(events.count) else {
            throw ShortifyError("invalid_events", "Send 1 to 50 events at a time.")
        }
        for event in events {
            guard let properties = event.properties else { continue }
            guard properties.count <= 50, properties.values.allSatisfy({ value in
                switch value {
                case .bool, .integer, .number, .string: return true
                default: return false
                }
            }) else {
                throw ShortifyError("invalid_properties", "Use at most 50 string, number or boolean properties.")
            }
        }
        return try await transport.send("events", ["events": events])
    }

    @discardableResult
    public func track(_ name: String, context: EventContext, eventId: String? = nil,
                      properties: [String: JSONValue]? = nil) async throws -> Response<EventReceipt> {
        try await publish([CustomerEvent(name, context: context, eventId: eventId, properties: properties)])
    }
}

/// Workspace short links only. Pass the Short-link Client Key.
public final class ShortLinks: LinkClient, @unchecked Sendable {
    public init(clientKey: String, config: ShortifyConfig = .init()) throws {
        try super.init(Transport(scope: .short, key: clientKey, config: config))
    }
}

/// App-bound deep links only. Pass the App API Key for this iOS app.
public final class DeepLinks: LinkClient, @unchecked Sendable {
    private static let analyticsOwners = AnalyticsOwners()

    public func recordAppEvents(_ batch: AppEventsRequest) async throws -> Response<AppEventsReceipt> {
        guard (1...50).contains(batch.events.count) else {
            throw ShortifyError("invalid_app_events", "Send 1 to 50 app opens.")
        }
        return try await transport.send("app-events", batch, expectedStatus: 202)
    }

    /// Returns the same dormant controller on repeated calls for this app.
    public func appAnalytics(appId: String,
                             appVersion: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                             osMajor: Int? = ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                             onIssue: @escaping @Sendable (AnalyticsIssue) -> Void = { _ in }) -> AppAnalytics {
        do {
            return try analytics(appId: appId, appVersion: appVersion, osMajor: osMajor,
                                 onIssue: onIssue, automatic: false)
        } catch {
            // Preserve the nonthrowing legacy signature without permitting a second writer.
            onIssue(.configuration)
            return AppAnalytics(appId: appId, origin: transport.origin, environment: transport.environment,
                                appVersion: nil, osMajor: nil, rejected: true) { _ in
                throw ShortifyError("invalid_config", "Conflicting analytics configuration.")
            }
        }
    }

    func analytics(appId: String,
                   appVersion: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                   osMajor: Int? = ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                   onIssue: @escaping @Sendable (AnalyticsIssue) -> Void = { _ in },
                   automatic: Bool) throws -> AppAnalytics {
        let http = transport
        guard ["live", "test"].contains(http.environment), (1...128).contains(appId.utf8.count),
              appId.range(of: "[^A-Za-z0-9_-]", options: .regularExpression) == nil else {
            throw ShortifyError("invalid_config", "Expected a mobile app ID and live or test environment.")
        }
        return try Self.analyticsOwners.claim(appId: appId, http: http, automatic: automatic) { release in
            AppAnalytics(appId: appId, origin: http.origin, environment: http.environment,
                         appVersion: appVersion, osMajor: osMajor, onIssue: onIssue, release: release) { batch in
                let receipt: Response<AppEventsReceipt> = try await http.send("app-events", batch, expectedStatus: 202)
                return receipt.data
            }
        }
    }

    public init(appKey: String, config: ShortifyConfig = .init()) throws {
        try super.init(Transport(scope: .app, key: appKey, config: config))
    }

    public func resolve(key: String) async throws -> Response<Resolution> {
        try await transport.send("resolve", ["key": key])
    }

    public func click(key: String, sessionId: String? = nil, installId: String? = nil,
                      deviceId: String? = nil) async throws -> Response<Click> {
        var fields = ["key": key]
        fields["sessionId"] = sessionId
        fields["installId"] = installId
        fields["deviceId"] = deviceId
        return try await transport.send("click", fields)
    }

    /// Consumes a match. Choose firstOpen instead if a conversion must also be recorded.
    public func deferred(_ attribution: Attribution) async throws -> Response<DeferredLink> {
        try await transport.send("deferred", attribution.fields)
    }

    /// An install leaves the touch available. A matched first open consumes it.
    public func firstOpen(_ attribution: Attribution? = nil, link: LinkReference? = nil,
                          eventType: OpenType = .firstOpen, sessionId: String? = nil,
                          installId: String? = nil, externalUserId: String? = nil) async throws -> Response<FirstOpen> {
        guard attribution != nil || link != nil else {
            throw ShortifyError("link_required", "Provide attribution or an explicit link.")
        }
        var fields = link?.fields ?? [:]
        fields["eventType"] = eventType.rawValue
        fields["externalUserId"] = externalUserId
        fields["sessionId"] = sessionId
        fields["installId"] = installId
        fields.merge(attribution?.fields ?? [:]) { _, explicit in explicit }
        return try await transport.send("first-open", fields)
    }
}
