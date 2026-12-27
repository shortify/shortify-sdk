# Shortify for Flutter

Use this Android and iOS plugin for automatic, consent-aware app opens. It re-exports the Dart client for link handling. Keep the core Dart package alone for a custom lifecycle.

Install the plugin from the same Shortify SDK tag as the Dart package. Before the tag is available, use the local paths in [the sample](../examples/flutter/pubspec.yaml).

```yaml
dependencies:
  shortify_flutter:
    git:
      url: https://github.com/shortify/shortify-sdk.git
      ref: v0.2.0
      path: flutter
```

```dart
import 'package:shortify_flutter/shortify_flutter.dart';

final sdk = Shortify.initialize(
  appId: appId, appKey: appKey,
  config: const ShortifyConfig(environment: 'test'),
  analytics: const AnalyticsOptions(autoTrackOpens: true, consent: Consent.unknown),
);
```

Initialize once in your main isolate. Save permission in your app. On grant use `await sdk.setConsent(Consent.granted)`. On withdrawal use `await sdk.setConsent(Consent.denied)` and check for success before any future grant. See [launch evidence and troubleshooting](../docs/mobile-analytics.md#flutter).
