#if canImport(UIKit) && os(iOS)
import UIKit

/// Optional UIKit adapter. Keep one observer for the life of the app.
/// Shortify.initialize owns observation automatically in both SwiftUI and UIKit.
@available(iOSApplicationExtension, unavailable)
@MainActor
public final class AppVisibility: NSObject {
    private let analytics: AppAnalytics
    private var detach: (@MainActor () -> Void)?
    private var last: Task<Void, Never>?

    public init(_ analytics: AppAnalytics) { self.analytics = analytics }

    public func enable(initialRun: InitialRun = .unknown) {
        let prior = last
        last = Task { [analytics] in
            await prior?.value
            await analytics.enable(initialRun: initialRun)
        }
        if detach == nil {
            detach = Self.observe { [weak self] foreground in
                guard let self else { return }
                let prior = self.last
                self.last = Task { [analytics = self.analytics] in
                    await prior?.value
                    if foreground { await analytics.foreground() }
                    else { await analytics.background() }
                }
            }
        }
    }

    @discardableResult
    public func disableAndClear() async -> Bool {
        detach?()
        detach = nil
        let prior = last
        let clear = Task { [analytics] in
            await prior?.value
            return await analytics.disableAndClear()
        }
        last = Task { _ = await clear.value }
        return await clear.value
    }

    public func stop() async {
        detach?()
        detach = nil
        let prior = last
        last = Task { [analytics] in
            await prior?.value
            await analytics.stop()
        }
        await last?.value
    }

    static func observe(_ action: @escaping @MainActor (Bool) -> Void) -> (@MainActor () -> Void) {
        let observer = SceneObserver(action)
        observer.start()
        return { NotificationCenter.default.removeObserver(observer) }
    }
}

@available(iOSApplicationExtension, unavailable)
@MainActor
private final class SceneObserver: NSObject {
    private let action: @MainActor (Bool) -> Void
    init(_ action: @escaping @MainActor (Bool) -> Void) { self.action = action }

    func start() {
        for name in [UIScene.didActivateNotification, UIScene.didEnterBackgroundNotification,
                     UIScene.didDisconnectNotification, UIApplication.didBecomeActiveNotification,
                     UIApplication.didEnterBackgroundNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(changed(_:)), name: name, object: nil)
        }
        update()
    }

    @objc private func changed(_ event: Notification) {
        update(excluding: event.name == UIScene.didDisconnectNotification ? event.object as? UIScene : nil)
    }

    private func update(excluding scene: UIScene? = nil) {
        let app = UIApplication.shared
        let remaining = app.connectedScenes.filter { $0 !== scene }
        let foreground = remaining.isEmpty ? scene == nil && app.applicationState == .active :
            remaining.contains { $0.activationState == .foregroundActive }
        let inactive = remaining.isEmpty ? scene == nil && app.applicationState == .inactive :
            remaining.contains { $0.activationState == .foregroundInactive }
        if !foreground && inactive { return }
        action(foreground)
    }
}
#endif
