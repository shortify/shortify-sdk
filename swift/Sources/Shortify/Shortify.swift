import Foundation

/// Process-wide analytics and a scoped deep-link client. Keep the host's
/// permission in app preferences and supply it at the start of every process.
@MainActor
public final class Shortify {
    typealias Observe = @MainActor (@escaping @MainActor (Bool) -> Void) -> (@MainActor () -> Void)
    private static var owners: [ObjectIdentifier: Shortify] = [:]

    public let links: DeepLinks
    private let app: AppAnalytics
    private let startup: AnalyticsOptions
    private let observe: Observe
    private var detach: (@MainActor () -> Void)?
    private var decision: Consent = .unknown
    private var history: InitialRun
    private var epoch = 0
    private var last: Task<Bool, Never>?
    private var closed = false

    #if canImport(UIKit) && os(iOS)
    /// Call once from your app, outside individual scenes or views.
    @available(iOSApplicationExtension, unavailable)
    public static func initialize(appId: String, appKey: String, config: ShortifyConfig = .init(),
                                  analytics: AnalyticsOptions = .init()) throws -> Shortify {
        let links = try DeepLinks(appKey: appKey, config: config)
        let app = try links.analytics(appId: appId, automatic: true)
        return try initialize(links: links, app: app, options: analytics, observe: AppVisibility.observe)
    }
    #endif

    static func initialize(links: DeepLinks, app: AppAnalytics, options: AnalyticsOptions,
                           observe: @escaping Observe) throws -> Shortify {
        let id = ObjectIdentifier(app)
        if let sdk = owners[id] {
            guard options.consent == .denied || options == sdk.startup else {
                throw ShortifyError("invalid_config", "Conflicting startup options. Use setConsent for changes.")
            }
            if options.consent == .denied { sdk.transition(.denied) }
            return sdk
        }
        let sdk = Shortify(links: links, app: app, options: options, observe: observe)
        owners[id] = sdk
        sdk.transition(options.consent)
        return sdk
    }

    private init(links: DeepLinks, app: AppAnalytics, options: AnalyticsOptions, observe: @escaping Observe) {
        self.links = links
        self.app = app
        self.startup = options
        self.history = options.initialRun
        self.observe = observe
    }

    public var status: AnalyticsStatus { get async { await app.status } }
    public func statuses() async -> AsyncStream<AnalyticsStatus> { await app.statuses() }
    public func installationIdForErasure() async -> String? { await app.installationIdForErasure() }
    public func flush() async {
        // Attaching can synchronously enqueue the current scene's visibility.
        while let task = last {
            _ = await task.value
            if task == last { break }
        }
        await app.flush()
    }

    @discardableResult
    public func setConsent(_ permission: Consent, initialRun: InitialRun? = nil) async -> Bool {
        await transition(permission, initialRun: initialRun).value
    }

    @discardableResult
    public func retry() async -> Bool {
        guard decision == .granted, await setConsent(.granted) else { return false }
        await flush()
        return true
    }

    @discardableResult
    private func transition(_ permission: Consent, initialRun: InitialRun? = nil) -> Task<Bool, Never> {
        if closed { return Task { false } }
        if permission == .granted {
            guard startup.autoTrackOpens else { return Task { false } }
            if let initialRun {
                guard decision != .granted || initialRun == history else { return Task { false } }
                history = initialRun
            }
        } else {
            epoch += 1
            detach?()
            detach = nil
            if permission == .denied { history = .unknown }
        }
        decision = permission
        let prior = last
        let token = epoch
        let run = history
        let task = Task { [self] in
            _ = await prior?.value
            // Always finish requested deletion, even when permission changes during the write.
            if permission == .denied { return await app.disableAndClear() }
            guard token == epoch, !closed else { return false }
            if permission == .unknown {
                if startup.autoTrackOpens { await app.stop() }
                return await app.status.state != .clearFailed
            }
            await app.enable(initialRun: run)
            guard await app.status.state != .clearFailed, token == epoch, !closed else { return false }
            if detach == nil {
                detach = observe { [weak self] visible in self?.visibility(visible, token: token) }
            }
            return true
        }
        last = task
        return task
    }

    private func visibility(_ visible: Bool, token: Int) {
        guard token == epoch, !closed else { return }
        let prior = last
        last = Task { [self] in
            _ = await prior?.value
            guard token == epoch, !closed else { return false }
            if visible { await app.foreground() } else { await app.background() }
            return true
        }
    }

    /// For app shutdown or deliberate key rotation. Preserves the authorized queue.
    @discardableResult
    public func close() async -> Bool {
        closed = true
        epoch += 1
        detach?()
        detach = nil
        _ = await last?.value
        guard await app.close() else { closed = false; return false }
        Self.owners[ObjectIdentifier(app)] = nil
        return true
    }
}
