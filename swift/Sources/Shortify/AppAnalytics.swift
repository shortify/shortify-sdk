import Foundation
import CryptoKit

public enum InitialRun: String, Codable, Sendable {
    case firstLaunch = "first_launch"
    case existing, unknown
}

public struct AppOpen: Codable, Sendable, Equatable {
    public let type: String
    public let sequence: Int
    public let occurredAt: String
    public let initialRun: InitialRun?
    public let appVersion: String?
    public let osMajor: Int?

    public init(sequence: Int, occurredAt: String, initialRun: InitialRun? = nil,
                appVersion: String? = nil, osMajor: Int? = nil) {
        type = "app_open"
        self.sequence = sequence
        self.occurredAt = occurredAt
        self.initialRun = initialRun
        self.appVersion = appVersion
        self.osMajor = osMajor
    }
}

public struct AppEventsRequest: Encodable, Sendable {
    public let schemaVersion = 1
    public let appId: String
    public let installationId: String
    public let events: [AppOpen]

    public init(appId: String, installationId: String, events: [AppOpen]) {
        self.appId = appId
        self.installationId = installationId
        self.events = events
    }
}

public struct AppEventsReceipt: Decodable, Sendable {
    public struct Accepted: Decodable, Sendable {
        public let sequence: Int
        public let status: String
    }
    public let accepted: [Accepted]
}

public enum AnalyticsIssue: Sendable { case storage, dropped, paused, configuration }
public enum Consent: Sendable { case unknown, granted, denied }
public struct AnalyticsOptions: Sendable, Equatable {
    public let autoTrackOpens: Bool
    public let consent: Consent
    public let initialRun: InitialRun
    public init(autoTrackOpens: Bool = false, consent: Consent = .unknown, initialRun: InitialRun = .unknown) {
        self.autoTrackOpens = autoTrackOpens
        self.consent = consent
        self.initialRun = initialRun
    }
}

public enum AnalyticsState: String, Sendable {
    case off, awaitingConsent, denied, waitingForForeground, queued, accepted, retrying, limited
    case serverDisabled, invalidCredentials, paused, storageError, clearFailed
}

public struct AnalyticsStatus: Sendable, Equatable {
    public let state: AnalyticsState
    public let lastAcceptedSequence: Int?
}

struct AnalyticsFile: Sendable {
    let name: String
    var root: URL?

    func location() throws -> URL {
        let manager = FileManager.default
        let base = try root ?? manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                           appropriateFor: nil, create: true)
        var directory = base.appendingPathComponent("ShortifyAnalytics", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory.appendingPathComponent(name)
    }

    func read() throws -> Data? {
        do { return try Data(contentsOf: location()) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func replace(_ value: Data?) throws {
        let url = try location()
        if let value {
            try value.write(to: url, options: .atomic)
        } else {
            do { try FileManager.default.removeItem(at: url) }
            catch CocoaError.fileNoSuchFile { }
        }
    }
}

/// Feed aggregate scene visibility from the app. A fresh process always starts disabled.
public actor AppAnalytics {
    private struct State: Codable {
        let id: String
        var sequence = 0
        var until: TimeInterval = 0
        var retryAt: TimeInterval?
        var events: [AppOpen] = []
    }
    private let file: AnalyticsFile
    private let appId: String
    private let environment: String
    private let version: String?
    private let os: Int?
    private let send: @Sendable (AppEventsRequest) async throws -> AppEventsReceipt
    private let issue: @Sendable (AnalyticsIssue) -> Void
    private let now: @Sendable () -> Date
    private let format: ISO8601DateFormatter
    private var state: State?
    private var enabled = false
    private var visible = false
    private var first: InitialRun = .unknown
    private var generation = 0
    private var upload: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var failures = 0
    private var batchSize = 50
    private var mustClear = false
    private var closed = false
    private let release: @Sendable () -> Void
    public private(set) var status = AnalyticsStatus(state: .off, lastAcceptedSequence: nil)
    private var observers: [UUID: AsyncStream<AnalyticsStatus>.Continuation] = [:]

    /// Status only. No request bodies, credentials or installation IDs.
    public func statuses() -> AsyncStream<AnalyticsStatus> {
        let token = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            continuation.yield(status)
            guard !closed else { continuation.finish(); return }
            observers[token] = continuation
            continuation.onTermination = { [weak self] _ in Task { await self?.remove(token) } }
        }
    }
    private func remove(_ token: UUID) { observers[token] = nil }
    private func report(_ phase: AnalyticsState, accepted: Int? = nil, reset: Bool = false) {
        status = AnalyticsStatus(state: phase, lastAcceptedSequence: reset ? nil : accepted ?? status.lastAcceptedSequence)
        for listener in observers.values { listener.yield(status) }
    }

    static func namespace(origin: URL, appId: String, environment: String) -> String {
        // A change in host casing or an explicit default port must not reset the installation.
        var parts = URLComponents(url: origin, resolvingAgainstBaseURL: false)
        let host = parts?.host?.lowercased()
        parts?.host = host
        if (parts?.scheme == "https" && parts?.port == 443) || (parts?.scheme == "http" && parts?.port == 80) {
            parts?.port = nil
        }
        return ["opens-v1", parts?.string ?? origin.absoluteString, appId, "ios", environment].joined(separator: "|")
    }

    init(appId: String, origin: URL, environment: String, appVersion: String?, osMajor: Int?,
         onIssue: @escaping @Sendable (AnalyticsIssue) -> Void = { _ in },
         root: URL? = nil, now: @escaping @Sendable () -> Date = { Date() },
         release: @escaping @Sendable () -> Void = {}, rejected: Bool = false,
         send: @escaping @Sendable (AppEventsRequest) async throws -> AppEventsReceipt) {
        self.release = release
        closed = rejected
        if rejected { status = AnalyticsStatus(state: .paused, lastAcceptedSequence: nil) }
        self.appId = appId
        self.environment = environment
        let key = Self.namespace(origin: origin, appId: appId, environment: environment)
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        file = AnalyticsFile(name: name + ".json", root: root)
        version = Self.validVersion(appVersion) ? appVersion : nil
        os = osMajor.flatMap { (1...999).contains($0) ? $0 : nil }
        self.send = send
        self.now = now
        issue = onIssue
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        format = formatter
    }

    deinit { timer?.cancel(); upload?.cancel() }

    public func enable(initialRun: InitialRun = .unknown) {
        guard !closed, !mustClear else { return }
        guard !enabled else {
            if initialRun != first { issue(.configuration) }
            return
        }
        guard ["live", "test"].contains(environment), !appId.isEmpty, appId.utf8.count <= 128,
              appId.range(of: "[^A-Za-z0-9_-]", options: .regularExpression) == nil else {
            report(.paused)
            issue(.paused)
            return
        }
        enabled = true
        report(.waitingForForeground)
        first = initialRun
        if visible { record() }
    }

    public func foreground() {
        guard !visible, !closed else { return }
        visible = true
        if enabled { record() }
    }

    public func background() {
        visible = false
        timer?.cancel()
        timer = nil
    }

    /// Stop without removing the offline queue. A later enable still needs explicit permission.
    public func stop() {
        guard !closed else { return }
        pause()
        background()
        if !mustClear { report(.awaitingConsent) }
    }

    @discardableResult
    public func close() -> Bool {
        guard !mustClear else { return false }
        guard !closed else { return true }
        stop()
        closed = true
        report(.off, reset: true)
        for listener in observers.values { listener.finish() }
        observers.removeAll()
        release()
        return true
    }

    private func pause() {
        generation += 1
        enabled = false
        timer?.cancel()
        timer = nil
        upload?.cancel()
        upload = nil
        state = nil
        failures = 0
        batchSize = 50
    }

    /// For a user-requested erasure before clearing. Never loads or creates an ID.
    public func installationIdForErasure() -> String? {
        enabled ? state?.id : nil
    }

    @discardableResult
    public func disableAndClear() -> Bool {
        guard !closed else { return false }
        pause()
        background()
        mustClear = true
        do {
            try file.replace(nil)
            mustClear = false
            report(.denied, reset: true)
            return true
        } catch {
            try? file.replace(Data("revoked".utf8))
            report(.clearFailed, reset: true)
            issue(.storage)
            return false
        }
    }

    private static func validVersion(_ value: String?) -> Bool {
        guard let value else { return true }
        return (1...32).contains(value.utf8.count) && value.range(of: "[^A-Za-z0-9._+-]", options: .regularExpression) == nil
    }

    private func load() throws -> State {
        guard let data = try file.read() else { return State(id: UUID().uuidString.lowercased()) }
        if data == Data("revoked".utf8) { mustClear = true; throw CocoaError(.fileReadCorruptFile) }
        guard data.count <= 131072 else { throw CocoaError(.fileReadCorruptFile) }
        let stored = try JSONDecoder().decode(State.self, from: data)
        guard let identifier = UUID(uuidString: stored.id), identifier.uuid.6 >> 4 == 4, identifier.uuid.8 >> 6 == 2,
              (1...2147483647).contains(stored.sequence), stored.events.count <= 200 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var last = 0
        for open in stored.events {
            guard open.type == "app_open", open.sequence > last, open.sequence <= stored.sequence,
                  (open.sequence == 1) == (open.initialRun != nil), Self.validVersion(open.appVersion),
                  (1...999).contains(open.osMajor ?? 1), format.date(from: open.occurredAt) != nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
            last = open.sequence
        }
        return stored
    }

    private func save(_ data: State) throws {
        let raw = try JSONEncoder().encode(data)
        guard raw.count <= 131072 else { throw CocoaError(.fileWriteOutOfSpace) }
        try file.replace(raw)
        state = data
    }

    @discardableResult
    private func expire(_ data: inout State) -> Bool {
        let oldest = now().addingTimeInterval(environment == "test" ? -86400 : -604800)
        let previous = data.events.count
        data.events.removeAll { (format.date(from: $0.occurredAt) ?? .distantPast) <= oldest }
        if previous != data.events.count { issue(.dropped); return true }
        return false
    }

    private func record() {
        do {
            var data = try state ?? load()
            let date = now()
            guard data.until <= date.timeIntervalSince1970 else { state = data; report(.limited); return }
            expire(&data)
            if data.events.count == 200 {
                data.events.remove(at: data.events.first?.sequence == 1 ? 1 : 0)
                issue(.dropped)
            }
            guard data.sequence < 2147483647 else { pause(); report(.paused); issue(.paused); return }
            data.sequence += 1
            data.events.append(AppOpen(sequence: data.sequence, occurredAt: format.string(from: date),
                                       initialRun: data.sequence == 1 ? first : nil, appVersion: version, osMajor: os))
            try save(data)
            report(.queued)
            start()
        } catch { pause(); report(mustClear ? .clearFailed : .storageError); issue(.storage) }
    }

    /// Retry after connectivity returns, respecting a pending Retry-After.
    public func flush() async {
        start()
        await upload?.value
    }

    private func start() {
        guard enabled, visible, upload == nil, state?.events.isEmpty == false else { return }
        timer?.cancel()
        timer = nil
        let token = generation
        upload = Task { [weak self] in await self?.drain(token) }
    }

    private func drain(_ token: Int) async {
        defer { if generation == token { upload = nil } }
        do {
            while token == generation, enabled, visible, var data = state {
                if expire(&data) { try save(data) }
                guard !data.events.isEmpty else { return }
                let wait = max(data.until, data.retryAt ?? 0) - now().timeIntervalSince1970
                if wait > 0 {
                    report(data.until > now().timeIntervalSince1970 ? .limited : .retrying)
                    timer = Task { [weak self] in
                        do { try await Task.sleep(nanoseconds: UInt64(min(wait, 604800) * 1e9)) }
                        catch { return }
                        await self?.start()
                    }
                    return
                }
                let sent = Array(data.events.prefix(batchSize))
                let batch = AppEventsRequest(appId: appId, installationId: data.id, events: sent)
                var failure: ShortifyError?
                do {
                    let receipt = try await send(batch)
                    if receipt.accepted.count != sent.count || !zip(receipt.accepted, sent).allSatisfy({
                        $0.sequence == $1.sequence && ["queued", "duplicate"].contains($0.status)
                    }) { failure = ShortifyError("invalid_response", "Unexpected app receipt.") }
                } catch let error as ShortifyError { failure = error }
                catch { failure = ShortifyError("transport_error", "Upload failed.") }
                // The actor may have recorded another foreground or wiped all state during the request.
                guard generation == token, var current = state else { return }
                var remove = sent
                if let error = failure {
                    let status = error.status
                    if status == 403 && error.code == "app_analytics_disabled" {
                        current.events.removeAll()
                        current.retryAt = nil
                        try save(current)
                        pause()
                        report(.serverDisabled)
                        issue(.paused)
                        return
                    } else if status == 429 && error.code == "app_analytics_limit" {
                        current.until = now().timeIntervalSince1970 + Double(min(604800, max(1, error.retryAfter ?? 3600)))
                    } else if status == 413 {
                        if sent.count > 1 { batchSize = sent.count / 2; continue }
                    } else if [400, 409].contains(status), let indexes = invalidIndexes(error.details, sent.count) {
                        remove = indexes.map { sent[$0] }
                    } else if status == 0 || status >= 500 || [408, 429].contains(status) || (200..<300).contains(status) {
                        let delay = min(900, 5 * pow(2, Double(min(failures, 8))) * Double.random(in: 1...1.5))
                        current.retryAt = now().timeIntervalSince1970 + max(delay, Double(min(604800, error.retryAfter ?? 0)))
                        try save(current)
                        failures += 1
                        continue
                    } else {
                        pause()
                        report(status == 401 || status == 403 ? .invalidCredentials : .paused)
                        issue(.paused)
                        return
                    }
                    issue(.dropped)
                }
                let ids = Set(remove.map(\.sequence))
                current.events.removeAll { ids.contains($0.sequence) }
                current.retryAt = nil
                failures = 0
                batchSize = 50
                try save(current)
                if current.until > now().timeIntervalSince1970 { report(.limited) }
                else if failure == nil {
                    report(current.events.isEmpty ? .accepted : .queued, accepted: sent.last?.sequence)
                } else if current.events.isEmpty { report(.paused) }
            }
        } catch { pause(); report(mustClear ? .clearFailed : .storageError); issue(.storage) }
    }

    private func invalidIndexes(_ details: JSONValue?, _ count: Int) -> [Int]? {
        guard case .object(let object) = details, case .array(let values) = object["indexes"], !values.isEmpty else { return nil }
        var indexes: [Int] = []
        for value in values {
            guard case .integer(let n) = value, n >= 0, n < count else { return nil }
            indexes.append(Int(n))
        }
        return indexes
    }
}
