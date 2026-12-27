import Flutter
import Foundation

public final class ShortifyFlutterPlugin: NSObject, FlutterPlugin {
    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "com.shortify/analytics", binaryMessenger: registrar.messenger())
        registrar.addMethodCallDelegate(ShortifyFlutterPlugin(), channel: channel)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "metadata":
            result(["appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                    "osMajor": ProcessInfo.processInfo.operatingSystemVersion.majorVersion])
        case "directory":
            do {
                let files = FileManager.default
                var dir = try files.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                        appropriateFor: nil, create: true).appendingPathComponent("ShortifyAnalytics")
                try files.createDirectory(at: dir, withIntermediateDirectories: true)
                var attributes = URLResourceValues()
                attributes.isExcludedFromBackup = true
                try dir.setResourceValues(attributes)
                result(dir.path)
            } catch {
                result(FlutterError(code: "storage", message: "Private storage unavailable", details: nil))
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }
}
