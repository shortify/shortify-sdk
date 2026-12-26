import Foundation

/// Public metadata attached to a link. Integers are read before floating point values.
public enum JSONValue: Codable, Sendable, Equatable {
    case string(String), integer(Int64), number(Double), bool(Bool), object([String: JSONValue]), array([JSONValue]), null

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let bool = try? value.decode(Bool.self) { self = .bool(bool) }
        else if let integer = try? value.decode(Int64.self) { self = .integer(integer) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let string = try? value.decode(String.self) { self = .string(string) }
        else if let array = try? value.decode([JSONValue].self) { self = .array(array) }
        else { self = .object(try value.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        switch self {
        case .string(let value): try box.encode(value)
        case .integer(let value): try box.encode(value)
        case .number(let value): try box.encode(value)
        case .bool(let value): try box.encode(value)
        case .object(let value): try box.encode(value)
        case .array(let value): try box.encode(value)
        case .null: try box.encodeNil()
        }
    }
}

public struct Response<Value: Decodable & Sendable>: Decodable, Sendable {
    public let requestId: String
    public let data: Value
}

public struct ResolvedLink: Decodable, Sendable {
    public let linkId: String
    public let linkType: String
    public let deepLinkAppId: String?
    public let domain: String
    public let key: String
    public let url: String
    public let shortLink: String
    public let objects: [String: JSONValue]?
}

public struct Resolution: Decodable, Sendable {
    public let link: ResolvedLink
}

public struct Click: Decodable, Sendable {
    public let clickId: String
    public let attributionId: String
    public let sessionId: String
    public let installId: String?
    public let expiresAt: String
    public let eligible: Bool
    public let deferredDeepLink: ResolvedLink?
}

public struct FirstOpen: Decodable, Sendable {
    public let openId: String
    public let matched: Bool
    public let deferredDeepLink: ResolvedLink?
}

public struct DeferredLink: Decodable, Sendable {
    public let matched: Bool
    public let deferredDeepLink: ResolvedLink?
}

public struct EventReceipt: Decodable, Sendable {
    public struct Accepted: Decodable, Sendable {
        public let eventId: String
        public let status: String
    }
    public let accepted: [Accepted]
}

public enum LinkReference: Sendable {
    case id(String), shortLink(URL), path(domain: String, key: String)
    var fields: [String: String] {
        switch self {
        case .id(let id): return ["linkId": id]
        case .shortLink(let url): return ["shortLink": url.absoluteString]
        case .path(let domain, let key): return ["domain": domain, "key": key]
        }
    }
}

public enum Attribution: Sendable {
    case attributionId(String), clickId(String), installId(String), sessionId(String), deviceId(String)
    var fields: [String: String] {
        switch self {
        case .attributionId(let id): return ["attributionId": id]
        case .clickId(let id): return ["clickId": id]
        case .installId(let id): return ["installId": id]
        case .sessionId(let id): return ["sessionId": id]
        case .deviceId(let id): return ["deviceId": id]
        }
    }
}

public enum EventContext: Sendable {
    case linkId(String), clickId(String), attributionId(String)
}

public enum OpenType: String, Sendable {
    case firstOpen = "first_open"
    case install
}

public struct CustomerEvent: Encodable, Sendable {
    public let name: String
    public let linkId: String?
    public let clickId: String?
    public let attributionId: String?
    public let eventId: String?
    public let properties: [String: JSONValue]?
    public let sessionId: String?
    public let installId: String?
    public let externalUserId: String?

    public init(_ name: String, context: EventContext, eventId: String? = nil,
                properties: [String: JSONValue]? = nil, sessionId: String? = nil,
                installId: String? = nil, externalUserId: String? = nil) {
        self.name = name
        switch context {
        case .linkId(let id): (linkId, clickId, attributionId) = (id, nil, nil)
        case .clickId(let id): (linkId, clickId, attributionId) = (nil, id, nil)
        case .attributionId(let id): (linkId, clickId, attributionId) = (nil, nil, id)
        }
        self.eventId = eventId
        self.properties = properties
        self.sessionId = sessionId
        self.installId = installId
        self.externalUserId = externalUserId
    }
}
