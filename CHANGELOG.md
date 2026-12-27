# Changelog

## Unreleased

- Added an opt-in mobile analytics pilot for Android, KMP, Swift, React Native and Flutter. It records foreground opens independently of links, with local persistence, replay protection and consent controls. Collection remains off on upgrade.
- Added a native app-key operation for open batches, an initial-run signal and sample integrations. Existing link attribution and browser and server clients are unchanged.

## 0.1.0

- Added server clients for JavaScript and TypeScript, Kotlin/JVM, Java, Python, Rust, Go, .NET, PHP and Ruby.
- Added Android and iOS clients for Kotlin Multiplatform, native Swift for iOS, Java interoperability for Android, Dart for mobile Flutter and a native JavaScript entry point. The browser entry point exposes only short-link operations.
- Added Android and iOS sample apps and synthetic HTTP contract tests for all SDKs.
- Included the OpenAPI 3.1 definition, error handling guidance and examples for all 24 operations.

### Migrating attribution

The accompanying API change removes implicit matching by user agent and language. Pass a unique ID from a known click, or the Shortify identifier supplied by Google Play. A match must belong to the same workspace, app, platform and environment. Supplying a stale or invalid high-priority identifier no longer falls back to another touch. If a link is supplied with the identifier, it must match the touched link for attribution.

Applications relying on implicit matching should implement [explicit handoff](docs/attribution.md) before the API change rolls out. Existing ordinary links and API key scopes are unchanged.
