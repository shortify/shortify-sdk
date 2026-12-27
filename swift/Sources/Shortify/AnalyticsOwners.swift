import Foundation

/// Serializes claims from different clients, including simultaneous app startup.
final class AnalyticsOwners: @unchecked Sendable {
    private let lock = NSLock()
    private var owners: [String: (controller: AppAnalytics, http: Transport, automatic: Bool)] = [:]

    func claim(appId: String, http: Transport, automatic: Bool,
               create: (@escaping @Sendable () -> Void) -> AppAnalytics) throws -> AppAnalytics {
        let key = AppAnalytics.namespace(origin: http.origin, appId: appId, environment: http.environment)
        lock.lock()
        defer { lock.unlock() }
        if let previous = owners[key] {
            guard previous.automatic == automatic, previous.http.compatible(with: http) else {
                throw ShortifyError("invalid_config", "Use one app key, lifecycle mode and timeout per app.")
            }
            return previous.controller
        }
        let controller = create { [weak self] in self?.release(key) }
        owners[key] = (controller, http, automatic)
        return controller
    }

    private func release(_ key: String) {
        lock.lock()
        defer { lock.unlock() }
        owners[key] = nil
    }
}
