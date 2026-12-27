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

    func testEquivalentClientsShareTheOwnerAndConflictsFailClosed() async throws {
        let config = ShortifyConfig(environment: "test", baseURL: "https://EXAMPLE.test:443")
        let a = try DeepLinks(appKey: "pk_app_live_test", config: config)
        let b = try DeepLinks(appKey: "pk_app_live_test", config: .init(environment: "test", baseURL: "https://example.test"))
        let app = a.appAnalytics(appId: "owner")
        XCTAssertTrue(app === b.appAnalytics(appId: "owner"))
        let conflict = try DeepLinks(appKey: "pk_app_live_other", config: config).appAnalytics(appId: "owner")
        await conflict.enable()
        await conflict.foreground()
        let state = await conflict.status.state
        XCTAssertEqual(state, .paused)
        XCTAssertThrowsError(try b.analytics(appId: "owner", automatic: true))
        let other = b.appAnalytics(appId: "separate")
        XCTAssertFalse(app === other)
        await app.close()
        await other.close()
    }

    @MainActor
    func testAutomaticStartupLateConsentVisibilityAndRecovery() async throws {
        let app = make()
        let links = try DeepLinks(appKey: "pk_app_live_fixture")
        var attached = 0
        var signal: @MainActor (Bool) -> Void = { _ in }
        let options = AnalyticsOptions(autoTrackOpens: true, initialRun: .firstLaunch)
        func startup() throws -> Shortify {
            try Shortify.initialize(links: links, app: app, options: options) { changed in
                attached += 1
                signal = changed
                changed(true)
                return { attached -= 1 }
            }
        }
        let sdk = try startup()
        let other = try startup()
        XCTAssertTrue(sdk === other)
        await sdk.flush()
        XCTAssertEqual(attached, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        let waiting = await sdk.status.state
        XCTAssertEqual(waiting, .awaitingConsent)
        await sdk.setConsent(.granted)
        await other.setConsent(.granted)
        signal(true)
        await sdk.flush()
        let first = await probe.calls
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first.first?.events.first?.initialRun, .firstLaunch)
        XCTAssertEqual(attached, 1)
        let receipt = await sdk.status
        XCTAssertEqual(receipt, .init(state: .accepted, lastAcceptedSequence: 1))
        let mismatch = await sdk.setConsent(.granted, initialRun: .existing)
        XCTAssertFalse(mismatch)
        await probe.respond([.disabled])
        signal(false)
        signal(true)
        await sdk.flush()
        let disabled = await sdk.status
        XCTAssertEqual(disabled, .init(state: .serverDisabled, lastAcceptedSequence: 1))
        await other.retry()
        let recovered = await sdk.status
        XCTAssertEqual(recovered, .init(state: .accepted, lastAcceptedSequence: 3))
        await other.setConsent(.denied)
        XCTAssertEqual(attached, 0)
        let stale = signal
        stale(true)
        _ = try startup()
        await sdk.flush()
        let cleared = await sdk.installationIdForErasure()
        XCTAssertNil(cleared)
        let calls = await probe.calls
        XCTAssertEqual(calls.count, 3)
        await sdk.setConsent(.granted)
        stale(false)
        stale(true)
        await sdk.flush()
        let fresh = await probe.calls
        XCTAssertEqual(fresh.count, 4)
        XCTAssertNotEqual(first.first?.installationId, fresh.last?.installationId)
        XCTAssertEqual(fresh.last?.events.first?.initialRun, .unknown)
        let denied = try Shortify.initialize(links: links, app: app, options: .init(consent: .denied)) { _ in
            XCTFail("denial must never attach")
            return {}
        }
        XCTAssertTrue(sdk === denied)
        await sdk.flush()
        let finalStatus = await sdk.status
        XCTAssertEqual(finalStatus.state, .denied)
        XCTAssertNil(finalStatus.lastAcceptedSequence)
        XCTAssertEqual(attached, 0)
        await sdk.close()
        XCTAssertEqual(attached, 0)
    }

    func testFailedClearRequiresAnExplicitRetry() async throws {
        let app = make()
        try Data().write(to: folder)
        let cleared = await app.disableAndClear()
        XCTAssertFalse(cleared)
        try FileManager.default.removeItem(at: folder)
        await app.enable()
        await app.foreground()
        await app.flush()
        let status = await app.status.state
        XCTAssertEqual(status, .clearFailed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        let retried = await app.disableAndClear()
        XCTAssertTrue(retried)
        await app.enable()
        await app.foreground()
        await app.flush()
        let received = await probe.calls
        XCTAssertEqual(received.count, 1)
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
