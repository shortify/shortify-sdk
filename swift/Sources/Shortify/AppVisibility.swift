#if canImport(UIKit) && os(iOS)
import UIKit

/// Optional UIKit adapter. Keep one observer for the life of the app.
/// SwiftUI hosts can instead forward their aggregate ScenePhase manually.
@available(iOSApplicationExtension, unavailable)
@MainActor
public final class AppVisibility: NSObject {
    private let analytics: AppAnalytics
    private var attached = false
    private var last: Task<Void, Never>?

    public init(_ analytics: AppAnalytics) {
        self.analytics = analytics
    }

    public func enable(initialRun: InitialRun = .unknown) {
        if !attached {
            for name in [UIScene.didActivateNotification, UIScene.didEnterBackgroundNotification,
                         UIScene.didDisconnectNotification, UIApplication.didBecomeActiveNotification,
                         UIApplication.didEnterBackgroundNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(changed(_:)), name: name, object: nil)
            }
            attached = true
        }
        let prior = last
        last = Task { [analytics] in
            await prior?.value
            await analytics.enable(initialRun: initialRun)
        }
        update()
    }

    @objc private func changed(_ event: Notification) {
        update(excluding: event.name == UIScene.didDisconnectNotification ? event.object as? UIScene : nil)
    }

    private func update(excluding scene: UIScene? = nil) {
        guard attached else { return }
        let app = UIApplication.shared
        let remaining = app.connectedScenes.filter { $0 !== scene }
        let foreground = remaining.isEmpty ? scene == nil && app.applicationState == .active :
            remaining.contains { $0.activationState == .foregroundActive }
        let inactive = remaining.isEmpty ? scene == nil && app.applicationState == .inactive :
            remaining.contains { $0.activationState == .foregroundInactive }
        if !foreground && inactive { return }
        let prior = last
        last = Task { [analytics] in
            await prior?.value
            if foreground { await analytics.foreground() }
            else { await analytics.background() }
        }
    }

    @discardableResult
    public func disableAndClear() async -> Bool {
        attached = false
        NotificationCenter.default.removeObserver(self)
        let prior = last
        let clear = Task { [analytics] in
            await prior?.value
            return await analytics.disableAndClear()
        }
        last = Task { _ = await clear.value }
        return await clear.value
    }

    public func stop() async {
        attached = false
        NotificationCenter.default.removeObserver(self)
        let prior = last
        last = Task { [analytics] in
            await prior?.value
            await analytics.stop()
        }
        await last?.value
    }
}
#endif
