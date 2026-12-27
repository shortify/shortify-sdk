# Shortify for Swift

Use this Swift 5.9+ package for an iOS 15+ app. It uses Foundation and async/await with no external dependencies. The package also builds on macOS for development and tests. The mobile client identifies as iOS. Keep backend credentials in a separate trusted service.

## Install

In Xcode, choose **File → Add Package Dependencies**, enter `https://github.com/shortify/shortify-sdk.git` and select the `Shortify` product. From a local checkout, choose **Add Local** and select the repository root.

For an offline build, download the Swift source ZIP and its checksum from the [release page](https://github.com/shortify/shortify-sdk/releases). Extract it and select the folder containing `Package.swift` using **Add Local**.

In Package.swift, add the dependency to the package and then link the product to the target.

```swift
.package(url: "https://github.com/shortify/shortify-sdk.git", from: "0.2.0")
```

```swift
.product(name: "Shortify", package: "shortify-sdk")
```

Open the [example project](../examples/ios/README.md) to try the SDK without credentials.

## Resolve a Universal Link

```swift
import Foundation
import Shortify

func product(url: URL, links: DeepLinks) async throws -> String? {
    guard let link = try await links.handle(url, host: "go.example.com"),
          link.objects?["screen"] == .string("product"),
          case .string(let sku)? = link.objects?["sku"] else { return nil }
    return sku
}

let links = try DeepLinks(appKey: "pk_app_live_replace_me")
```

Reuse `links`. Treat the returned SKU as untrusted. Only navigate to valid products that the user may view. The [iOS guide](../docs/ios.md) covers Associated Domains, SwiftUI and UIKit. For a browsing activity, call `try await links.handle(activity, host: "go.example.com")`. A rejected host or non-browsing activity returns nil.

## Record an explicit interaction

```swift
let click = try await links.click(.id(linkId))
let receipt = try await links.track(
    "item_selected", context: .clickId(click.data.clickId),
    eventId: actionId, properties: ["sku": .string("tea")]
)
```

- Both `ShortLinks(clientKey:)` and `DeepLinks(appKey:)` support `resolve`, `click`, `handle`, `track` and `publish`. Link references can use `.id`, `.shortLink(URL)` or `.path(domain:key:)`. App clients also have `resolve(key:)` and `click(key:)`.
- `try await links.firstOpen(.attributionId(id))` records an open and returns a matched route under `data.deferredDeepLink`. `try await links.deferred(.attributionId(id))` consumes a route without a first-open event. Use one. iOS requires an explicit handoff. No App Store token is inferred.
- `ShortifyConfig(environment: "live", baseURL: "https://api.shortify.com", timeout: 10)` sets a trusted origin and timeout in seconds. The URL session is ephemeral and refuses redirects.
- Catch `ShortifyError` for `code`, `status`, `requestId`, `retryAfter` and `details`. Ignore cancelled work when a new link arrives. `JSONValue` preserves nested objects, arrays, booleans, integers, numbers and nulls.

See [attribution and consent](../docs/attribution.md) and [test instructions](../docs/testing.md) in the source checkout.

## App opens

Call `try Shortify.initialize` once on the main actor at startup. The built-in adapter observes iOS scene visibility and handles private storage.

With [automatic app opens](https://github.com/shortify/shortify-sdk/blob/main/docs/mobile-analytics.md), provide the App ID, App API Key, `autoTrackOpens` and saved consent. Only a grant starts collection. Save later changes and apply them through `setConsent`. Denial stops uploads and clears local analytics. Leave launch history unknown unless you have reliable evidence. Linked first opens and custom events remain explicit.
