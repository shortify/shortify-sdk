import XCTest
@testable import Shortify

private actor Probe {
    enum Reply: Sendable { case accept, offline, malformed, conflict, oversized, capped, disabled, pending }
    var queue: [Reply] = []
    var calls: [AppEventsRequest] = []
    var cancelled = false

    func respond(_ values: [Reply]) { queue = values }

    func upload(_ request: AppEventsRequest) async throws -> AppEventsReceipt {
        calls.append(request)
        switch queue.isEmpty ? .accept : queue.removeFirst() {
        case .accept: break
        case .offline: throw ShortifyError("rate_limited", "Wait", status: 429, retryAfter: 60)
        case .malformed: return AppEventsReceipt(accepted: [])
        case .conflict:
            throw ShortifyError("sequence_conflict", "Conflict", status: 409,
                                details: .object(["indexes": .array([.integer(1)])]))
        case .oversized: throw ShortifyError("too_large", "Split", status: 413)
        case .capped: throw ShortifyError("app_analytics_limit", "Limit", status: 429, retryAfter: 60)
        case .disabled: throw ShortifyError("app_analytics_disabled", "Disabled", status: 403)
        case .pending:
            do { try await Task.sleep(nanoseconds: 30_000_000_000) }
            catch { cancelled = true; throw error }
        }
        return AppEventsReceipt(accepted: request.events.map { .init(sequence: $0.sequence, status: "queued") })
    }
}

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant = Date(timeIntervalSince1970: 1797000000)
    func date() -> Date { lock.lock(); defer { lock.unlock() }; return instant }
    func advance(_ seconds: TimeInterval) { lock.lock(); instant.addTimeInterval(seconds); lock.unlock() }
}

final class AppAnalyticsTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let clock = TestClock()
    private let probe = Probe()

    private func make(_ environment: String = "test", origin: String = "https://example.test") -> AppAnalytics {
        AppAnalytics(appId: "demo", origin: URL(string: origin)!, environment: environment,
                     appVersion: "2.4.5", osMajor: 18, root: folder,
                     now: { [clock] in clock.date() }, send: { [probe] batch in try await probe.upload(batch) })
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    func testPrivacyManifestInPackage() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let metadata = try XCTUnwrap(plist as? [String: Any])
        XCTAssertEqual(metadata["NSPrivacyTracking"] as? Bool, false)
        let declarations = try XCTUnwrap(metadata["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        let names = Set(declarations.compactMap { $0["NSPrivacyCollectedDataType"] as? String })
        for name in ["DeviceID", "ProductInteraction", "CoarseLocation", "OtherDataTypes", "UserID"] {
            XCTAssertTrue(names.contains("NSPrivacyCollectedDataType" + name))
        }
        for declaration in declarations {
            XCTAssertEqual(declaration["NSPrivacyCollectedDataTypeTracking"] as? Bool, false)
            let purposes = try XCTUnwrap(declaration["NSPrivacyCollectedDataTypePurposes"] as? [String])
            XCTAssertTrue(purposes.contains("NSPrivacyCollectedDataTypePurposeAnalytics"))
        }
    }

    func testDormantAttachRestartAndWithdrawal() async throws {
        let app = make()
        await app.foreground()
        await app.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        await app.enable(initialRun: .existing)
        await app.enable(initialRun: .firstLaunch)
        await app.foreground()
        await app.flush()
        await app.background()
        await app.foreground()
        await app.flush()
        await app.stop()
        let next = make()
        await next.enable()
        await next.foreground()
        await next.flush()
        let received = await probe.calls
        XCTAssertEqual(Set(received.map(\.installationId)).count, 1)
        XCTAssertEqual(received.map { $0.events.map(\.sequence) }, [[1], [2], [3]])
        XCTAssertEqual(received.first?.events.first?.initialRun, .existing)
        XCTAssertTrue(received[0].events[0].occurredAt.hasSuffix(".000Z"))
        XCTAssertNil(received[1].events[0].initialRun)
        let existingId = await next.installationIdForErasure()
        XCTAssertEqual(existingId, received[0].installationId)
        let cleared = await next.disableAndClear()
        let absentId = await next.installationIdForErasure()
        XCTAssertNil(absentId)
        XCTAssertTrue(cleared)
        let dir = folder.appendingPathComponent("ShortifyAnalytics")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
        await next.foreground()
        let count = await probe.calls.count
        XCTAssertEqual(count, 3)
    }

    func testInstallationScopeNormalizesEquivalentOrigins() async {
        for host in ["example.test", "EXAMPLE.TEST:443", "example.test:8443"] {
            let app = make(origin: "https://\(host)/v1/client/deep-links")
            await app.enable()
            await app.foreground()
            await app.flush()
            await app.stop()
        }
        let calls = await probe.calls
        XCTAssertEqual(calls.flatMap(\.events).map(\.sequence), [1, 2, 1])
        XCTAssertEqual(Set(calls.map(\.installationId)).count, 2)
    }

    func testOfflineRetrySplittingAndInvalidIndexes() async throws {
        let app = make()
        await probe.respond([.offline, .malformed, .conflict, .oversized])
        await app.enable(initialRun: .firstLaunch)
        for _ in 0..<4 {
            await app.foreground()
            await app.flush()
            await app.background()
        }
        let initial = await probe.calls
        XCTAssertEqual(initial.count, 1)
        await app.stop()
        let next = make()
        await next.enable()
        await next.foreground()
        await next.flush()
        let afterRestart = await probe.calls
        XCTAssertEqual(afterRestart.count, 1, "a restart must respect Retry-After")
        clock.advance(61)
        await next.flush()
        clock.advance(61)
        await next.flush()
        let calls = await probe.calls
        XCTAssertEqual(calls.map { $0.events.map(\.sequence) },
                       [[1], [1,2,3,4,5], [1,2,3,4,5], [1,3,4,5], [1,3], [4,5]])
        XCTAssertEqual(calls.first?.events.first, calls[2].events.first)
        await next.disableAndClear()
    }

    func testExpiryAndSuppression() async throws {
        let app = make()
        await probe.respond([.offline, .capped, .disabled])
        await app.enable()
        await app.foreground()
        await app.flush()
        clock.advance(86401)
        for _ in 0..<2 {
            await app.background()
            await app.foreground()
            await app.flush()
        }
        clock.advance(61)
        for _ in 0..<2 {
            await app.background()
            await app.foreground()
            await app.flush()
        }
        let calls = await probe.calls
        XCTAssertEqual(calls.map { $0.events.map(\.sequence) }, [[1], [2], [3]])
        XCTAssertEqual(calls[0].events[0].initialRun, .unknown)
        await app.disableAndClear()
    }

    func testSeparateEnvironmentsAndCancelInFlight() async throws {
        let test = make(), live = make("live")
        await probe.respond([.pending, .accept])
        await test.enable()
        await test.foreground()
        for _ in 0..<100 {
            if await !probe.calls.isEmpty { break }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        await test.disableAndClear()
        await live.enable()
        await live.foreground()
        await live.flush()
        let cancelled = await probe.cancelled
        XCTAssertTrue(cancelled)
        let calls = await probe.calls
        XCTAssertEqual(calls.count, 2)
        XCTAssertNotEqual(calls.first?.installationId, calls.last?.installationId)
        await live.disableAndClear()
    }
}
