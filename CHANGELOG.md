# Changelog

## 0.2.1

- Fixed an iOS startup crash in Kotlin Multiplatform when a SwiftUI app initializes Shortify with saved consent before UIKit is ready. The SDK now waits for a visible app without counting a background launch.
- Initialize once with automatic opens enabled and the host's saved consent. Link attribution and custom events remain explicit. See the [mobile integration guide](docs/mobile-analytics.md).
- Updated the React Native iOS sample lockfile for the matching SDK version.

## 0.2.0

- Initialize once to track foreground opens after consent on Android, KMP iOS, Swift, React Native and Flutter. Collection defaults to off. Link conversions and custom events stay explicit.
- Share a single app-scoped writer. Withdrawal cancels pending delivery for every handle, erases local state and blocks collection if deletion fails. Unknown permission preserves the offline queue.
- Inspect delivery status and the last accepted sequence. Supply trusted launch history to distinguish estimated installs, returning installations and uncertain first opens.
- React Native includes autolinked private storage. Flutter apps can use the optional adapter in the `flutter` directory. Existing manual APIs remain available.

## 0.1.0

- Added server clients for JavaScript and TypeScript, Kotlin/JVM, Java, Python, Rust, Go, .NET, PHP and Ruby.
- Added Android and iOS clients for Kotlin Multiplatform, native Swift for iOS, Java interoperability for Android, Dart for mobile Flutter and a native JavaScript entry point. The browser entry point exposes only short-link operations.
- Added Android and iOS sample apps and synthetic HTTP contract tests for all SDKs.
- Included the OpenAPI 3.1 definition, error handling guidance and examples for all 24 operations.

### Migrating attribution

The accompanying API change removes implicit matching by user agent and language. Pass a unique ID from a known click, or the Shortify identifier supplied by Google Play. A match must belong to the same workspace, app, platform and environment. Supplying a stale or invalid high-priority identifier no longer falls back to another touch. If a link is supplied with the identifier, it must match the touched link for attribution.

Applications relying on implicit matching should implement [explicit handoff](docs/attribution.md) before the API change rolls out. Existing ordinary links and API key scopes are unchanged.
