import Foundation

/// Scoped, stateless client. Only explicit calls send data. The app decides when to record a click or event.
public class LinkClient: @unchecked Sendable {
    fileprivate let transport: Transport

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
