# Shortify SDKs

Create a short URL on your server, resolve it in a browser or open a product directly in an Android or iOS app. The libraries in this directory cover 25 Shortify v1 operations, including [opt-in mobile analytics](docs/mobile-analytics.md). Each package includes its own install instructions and tests.

**Start here** · Choose a package below, then choose a key. Use the [release list](https://github.com/shortify/shortify-sdk/releases) to confirm availability. Until your package appears on its registry, [build from source](docs/testing.md). A commit on `main` does not publish any packages.

**[Install Kotlin Multiplatform, Android or Java](docs/maven.md)** · Add `https://maven.shortify.com` once to your dependency repositories. Use `com.shortify:shortify:0.2.1` for KMP, Android and Kotlin/JVM or `com.shortify:shortify-java:0.2.1` for a Java backend.

**[Automatic app opens](docs/mobile-analytics.md)** · Initialize once at startup with `autoTrackOpens` and the user's saved choice. The SDK measures foreground opens after a grant, even without a link. The first measured open counts as first seen. Only confirmed first launches contribute to estimated installs. Use `setConsent` when permission changes. Keep `firstOpen` for explicit link attribution.

## Choose your integration

| Runtime | Start here | What you can do |
| --- | --- | --- |
| Node.js, JavaScript, TypeScript | [@shortify/sdk](javascript/README.md) | Server operations, ESM and CommonJS |
| Web | [Browser entry point](javascript/README.md#browser) | Resolve short links, report a click or event |
| Shared Android and iOS code | [Kotlin Multiplatform](kotlin/README.md) | All mobile operations, with an Android Play referrer helper |
| Android in Kotlin or Java | [Android guide](docs/android.md) · [sample app](examples/android/README.md) | App Links, Java futures, install attribution |
| iOS in Swift | [Swift Package](swift/README.md) · [iOS guide](docs/ios.md) · [sample app](examples/ios/README.md) | Universal Links, async/await, first opens |
| React Native | [React Native entry point](docs/mobile-analytics.md#react-native) · [sample app](examples/react-native/README.md) | Android and iOS links, first opens and events |
| Flutter | [Flutter plugin](flutter/README.md) · [Dart](dart/README.md) · [sample app](examples/flutter/README.md) | Android and iOS links, first opens and events |
| Kotlin/JVM | [ShortifyServer](kotlin/README.md#kotlin-server) | Server operations with suspending calls |
| Java 17+ | [Java](java/README.md) | Server operations with typed responses |
| Python 3.11+ | [Python](python/README.md) | Server operations with typed dictionaries and iterators |
| Go 1.22+ | [Go](go/README.md) | Server operations with context cancellation |
| Rust | [Rust](rust/README.md) | Async server operations and Serde models |
| .NET 8+ | [.NET](dotnet/README.md) | Async server operations with cancellation tokens |
| PHP 8.2+ | [PHP](php/README.md) | Server operations with cURL |
| Ruby 2.6+ | [Ruby](ruby/README.md) | Server operations with Net::HTTP |

The five [campaign operations](https://shortify.com/docs/reference/campaigns) use a dedicated campaign key through the HTTP API.

## Pick the right key

| Key in Shortify | Use it in | Allowed operations |
| --- | --- | --- |
| **Server API Key** `sk_live_…` | A trusted backend or worker | 16 operations for links, deep links, domains, analytics and events |
| **Short-link Client Key** `pk_live_…` | Websites, Android and iOS | 3 operations for public short links in the workspace |
| **App API Key** `pk_app_live_…` | One Android or iOS deep-link app | 6 operations including links, attribution and opt-in app opens |

Store the Server API Key in your backend secret manager. Never put it in public environment variables, application bundles, logs or build artifacts. Client keys can be read from an app. Enforce user authorization in your own service before showing private content, issuing credits or recording purchases.

## First link

Install the [JavaScript package](javascript/README.md#install). Set `SHORTIFY_SERVER_KEY` in the backend and use a domain that is ready in your workspace.

```js
import { Shortify } from "@shortify/sdk"

const api = new Shortify(process.env.SHORTIFY_SERVER_KEY)
const { data: link } = await api.links.create({
  domain: "go.example.com",
  url: "https://example.com/products/tea",
})
console.log(link.shortLink)
```

The server returns both `id` and `shortLink`. Store the ID for updates and analytics. Share the URL with customers.

## Open a product in a mobile app

1. Configure a deep-link app, a verified domain, a default web destination and the platform association settings in Shortify. Save its app ID on your server. Give the mobile app the corresponding **App API Key**.
2. Create a deep link from the server. The `key` becomes the path on the app's domain. Choose a unique key for each link.
3. Follow the [Android](docs/android.md) or [iOS](docs/ios.md) setup. Pass the incoming HTTPS URL and a host from trusted configuration to the SDK.
4. Read the public `objects` field and route to a known screen. Handle missing or stale metadata by showing the normal home screen.

```js
const { data: offer } = await api.deepLinks.create({
  appId: process.env.SHORTIFY_APP_ID,
  key: "tea",
  objects: { screen: "product", sku: "tea" },
})
console.log(offer.shortLink)
```

For someone who installs the app after clicking, use the [attribution guide](docs/attribution.md). A successful first open can return the same routing metadata. An ordinary install needs no API request.

## Reference and development

- [Backend and API reference](docs/api.md) maps the 25 SDK operations to paths, parameters, response envelopes, errors and retry rules.
- [Mobile attribution and event guidelines](docs/attribution.md) explain consent, deduplication, explicit identifiers and one-time redemption.
- [Testing and packaging](docs/testing.md) covers local builds, the contract suite and mobile examples.
- [Contributing](CONTRIBUTING.md) and [release instructions](docs/releases.md) describe validation and distribution.
- [Changes in 0.2.1](CHANGELOG.md) include the migration note for previous attribution behavior.

The base URL is `https://api.shortify.com`. The SDK adds `/v1`. [OpenAPI 3.1](openapi.json) describes every operation.

## License

The SDKs are distributed under the [Apache License 2.0](LICENSE).
