import XCTest
@testable import Shortify

final class ShortifyTests: XCTestCase {
    func testScope() {
        XCTAssertThrowsError(try ShortLinks(clientKey: "sk_live_test"))
        XCTAssertThrowsError(try DeepLinks(appKey: "pk_live_test"))
        XCTAssertThrowsError(try DeepLinks(appKey: "pk_app_live_"))
        XCTAssertThrowsError(try ShortLinks(clientKey: "pk_live_"))
        XCTAssertThrowsError(try DeepLinks(appKey: "pk_app_live_test", config: .init(baseURL: "http://example.com")))
        XCTAssertThrowsError(try ShortLinks(clientKey: "pk_live_test", config: .init(baseURL: "https://user@host.test")))
        XCTAssertNoThrow(try ShortLinks(clientKey: "sk_mobile_legacy"))
        XCTAssertNoThrow(try DeepLinks(appKey: "sk_app_legacy"))
    }

    func testIgnoreUntrustedLinks() async throws {
        let app = try DeepLinks(appKey: "pk_app_live_test", config: .init(baseURL: "http://127.0.0.1:1"))
        for value in ["http://go.example.com/", "https://go.example.com.evil.test/", "https://go.example.com:8443/",
                      "https://user@go.example.com/offer", "custom://go.example.com/offer"] {
            let link = try await app.handle(XCTUnwrap(URL(string: value)), host: "go.example.com")
            XCTAssertNil(link)
        }
        let activity = NSUserActivity(activityType: "com.example.share")
        let ignored = try await app.handle(activity, host: "go.example.com")
        XCTAssertNil(ignored)
        do {
            _ = try await app.publish([])
            XCTFail("Empty batch accepted")
        } catch let error as ShortifyError {
            XCTAssertEqual(error.code, "invalid_events")
        }
    }

    func testMetadataPreservesNestedTypes() throws {
        let json = Data(#"{"items":[null,false,9007199254740993,"東京",12.5]}"#.utf8)
        let value = try JSONDecoder().decode(JSONValue.self, from: json)
        XCTAssertEqual(value, .object(["items": .array([.null, .bool(false), .integer(9007199254740993), .string("東京"), .number(12.5)])]))
        let encoded = try JSONEncoder().encode(value)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: encoded), value)
    }

    private func verifyHandlers(_ base: String) async throws {
        guard base.hasPrefix("http://127.0.0.1:") else { return XCTFail("Expected a local test API") }
        let app = try DeepLinks(appKey: "pk_app_live_fixture", config: .init(baseURL: base))
        let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
        activity.webpageURL = URL(string: "https://go.example.com/offer?private=discard")
        let link = try await app.handle(activity, host: "go.example.com")
        XCTAssertEqual(link?.objects?["sku"], .string("tea"))
        let click = try await app.click(.id(XCTUnwrap(link).linkId))
        XCTAssertTrue(click.data.eligible)
        let token = Attribution.attributionId(click.data.attributionId)
        let analytics = app.appAnalytics(appId: "app_1")
        await analytics.enable(initialRun: .firstLaunch)
        await analytics.foreground()
        await analytics.flush()
        let cleared = await analytics.disableAndClear()
        XCTAssertTrue(cleared)
        let open = try await app.firstOpen(token)
        XCTAssertEqual(open.data.deferredDeepLink?.objects, link?.objects)
        let replay = try await app.deferred(token)
        XCTAssertFalse(replay.data.matched)
        let receipt = try await app.track("opened", context: .clickId(click.data.clickId), eventId: "ios-swift-open")
        XCTAssertEqual(receipt.data.accepted.first?.status, "queued")
    }

    func testContract() async throws {
        if let url = ProcessInfo.processInfo.environment["SHORTIFY_TEST_API"] {
            return try await verifyHandlers(url)
        }
        guard let url = ProcessInfo.processInfo.environment["SHORTIFY_MOCK_URL"] else {
            throw XCTSkip("Run through contract/run.mjs mobile for HTTP coverage")
        }
        let config = ShortifyConfig(environment: "test", baseURL: url)
        let short = try ShortLinks(clientKey: "pk_live_test", config: config)
        let app = try DeepLinks(appKey: "pk_app_live_test", config: config)
        let incoming = try XCTUnwrap(URL(string: "https://go.example.com/offer?secret=discard#private"))
        for client: LinkClient in [short, app] {
            let link = try await client.handle(incoming, host: "go.example.com")
            XCTAssertEqual(link?.objects?["sku"], .string("A1"))
            let click = try await client.click(.id(XCTUnwrap(link).linkId))
            XCTAssertEqual(click.requestId, "req_1")
            let receipt = try await client.track("purchase", context: .clickId(click.data.clickId),
                                                 eventId: "sale-1", properties: ["amount": .number(12.5), "trial": .bool(false)])
            XCTAssertEqual(receipt.data.accepted.first?.status, "queued")
        }
        let open = try await app.firstOpen(.attributionId("attr_1"))
        let batch = AppEventsRequest(appId: "app_1", installationId: UUID().uuidString,
                                     events: [AppOpen(sequence: 1, occurredAt: "2026-12-01T00:00:00.000Z", initialRun: .unknown)])
        let receipt = try await app.recordAppEvents(batch)
        XCTAssertEqual(receipt.data.accepted.first?.status, "queued")
        XCTAssertTrue(app.appAnalytics(appId: "app_1") === app.appAnalytics(appId: "app_1"))
        XCTAssertEqual(open.data.deferredDeepLink?.key, "offer")
        let replay = try await app.deferred(.attributionId("attr_1"))
        XCTAssertFalse(replay.data.matched)
        for (input, status) in [("broken", 200), ("redirect", 307), ("limited", 429)] {
            do {
                _ = try await app.resolve(.id(input))
                XCTFail("Expected failure")
            } catch let error as ShortifyError {
                XCTAssertEqual(error.status, status)
                XCTAssertEqual(error.requestId, "req_1")
                if status == 429 {
                    XCTAssertEqual(error.retryAfter, 7)
                    XCTAssertEqual(error.code, "rate_limited")
                }
            }
        }
    }
}
