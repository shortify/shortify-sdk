# iOS Universal Links

Use the [Swift package](../swift/README.md) in a native app or the [KMP library](../kotlin/README.md) for shared Kotlin code. Both support public short links and app-scoped deep links. The [SwiftUI example](../examples/ios/README.md) opens in Xcode with the local package already linked.

## Associate your domain

1. In Shortify set the iOS bundle ID, team ID, default fallback and App Store URL for the deep-link app. Enable Universal Links on the intended domain. Confirm the app identifier matches the signed build.
2. In the Xcode target add **Signing & Capabilities → Associated Domains** and an entry such as `applinks:go.example.com`. Add each host you support. Use the hostname without a path, scheme or port.
3. Fetch `https://go.example.com/.well-known/apple-app-site-association`. Verify a direct HTTPS response with JSON content, the correct application identifier and a rule matching your route. Check that a proxy does not redirect the association file.
4. Install a signed build with the entitlement. Test a link from Notes or Messages. Domain association updates can be cached. A successful URL parser test alone cannot prove that iOS will hand a link to the app.

## SwiftUI

Keep one `DeepLinks` instance per app configuration. Pass it to the view that owns navigation. The sample below takes a client created with `try DeepLinks(appKey: appKey)`. `onOpenURL` handles new links and `task(id:)` cancels obsolete lookups. A request ID lets the same URL be opened twice.

```swift
import SwiftUI
import Shortify

struct Shop: View {
    let links: DeepLinks
    @State private var request: Request?
    @State private var screen = "Home"

    private struct Request: Equatable {
        let url: URL
        let id = UUID()
    }

    var body: some View {
        Text(screen)
            .onOpenURL { request = Request(url: $0) }
            .task(id: request) {
                guard let request else { return }
                do {
                    let route = try await links.handle(request.url, host: "go.example.com")
                    guard !Task.isCancelled else { return }
                    if route?.objects?["screen"] == .string("product"),
                       route?.objects?["sku"] == .string("tea") {
                        screen = "Green tea"
                    } else {
                        screen = "Home"
                    }
                } catch {
                    if !Task.isCancelled { screen = "Home" }
                }
            }
    }
}
```

## UIKit and shared Kotlin

For a cold start, consult `connectionOptions.userActivities` in `scene(_:willConnectTo:options:)`. For a running scene, handle `scene(_:continue:)`. Pass each browsing activity through the same handler. In an app without scenes use the corresponding application delegate continuation method. Avoid registering a second consumer for the same handoff.

```swift
func receive(_ activity: NSUserActivity, using links: DeepLinks) async throws -> ResolvedLink? {
    try await links.handle(activity, host: "go.example.com")
}
```

For a shared Kotlin flow, forward the incoming URL string to `DeepLinks.handleLink(url, host)` from your iOS bridge. Keep the exact expected host in the app, validate the returned public metadata, and handle access control before displaying private content. Keep the Swift and Kotlin SDKs from both reporting the same click.

## First launch and testing

The installed app receives Universal Links through iOS. The App Store path supplies no automatic Shortify install token in this integration. When your app already has an eligible iOS attribution ID through a trusted handoff, use `try await links.firstOpen(.attributionId(id))` once. With no such ID, show ordinary onboarding and support opening the link again. Avoid clipboard inspection and fingerprinting. Read [attribution and event behavior](attribution.md) before collecting identifiers.

Verify the cold and warm paths, offline startup, mismatched domains, disabled or expired links, stale IDs, a repeated redemption and dismissal of any consent prompt. A signed-device check is still required for your domain.

See Apple's [Associated Domains guide](https://developer.apple.com/documentation/xcode/supporting-associated-domains), [Universal Links guide](https://developer.apple.com/documentation/xcode/supporting-universal-links-in-your-app) and [SwiftUI URL handler](https://developer.apple.com/documentation/swiftui/view/onopenurl(perform:)).

## App traffic

For [automatic app opens](mobile-analytics.md#swift), call `try Shortify.initialize` on the main actor in the app delegate or SwiftUI app. Set `autoTrackOpens` and pass saved consent. No manual lifecycle calls are required. Apply later decisions with `setConsent`. App opens are independent of first-open attribution. Pass existing or unknown on upgrade unless you can establish a genuine first launch.
