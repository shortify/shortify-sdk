# Mobile app analytics

With Shortify 0.2.1 you can measure app opens even if your app has no links. Initialize once per process. When the workspace owner has enabled collection and the user has granted permission, Shortify handles foreground detection, a random installation ID, persistent offline delivery and retries. Upgrading alone sends nothing.

## What an open means

An open is the first permitted foreground or a return after the whole app was in the background. A background start, an interruption, a second window, rotation and a link tap while visible add zero. The SDK does not create sessions or track screens.

| Action | What happens |
| --- | --- |
| Initialize with automatic opens off | Deep links work. No automatic collection. |
| Initialize with automatic opens on and permission unknown | No listener, analytics ID, queue read or upload. An existing offline queue is preserved. |
| Grant while visible | The adapter checks current visibility and records one open. No manual foreground call is needed. |
| Grant in the background | Collection waits for the next foreground. |
| Deny or withdraw | Observation stops, retries and outstanding requests are cancelled, and the local queue and ID are cleared. |
| Grant again after a successful clear | A new installation ID starts with unknown history unless the host supplies reliable evidence. |

**First seen** is the first measured open for this ID. **Estimated installs** counts only measured first launches with reliable evidence. A download without an open is invisible to the SDK. Do not send a separate install event for the app analytics dashboard.

Link attribution is separate. Use `firstOpen` once with an explicit link or trusted handoff to record a linked conversion. `deferred` can redeem the same touch. Choose one. Purchases and other custom events still use `track`. Automatic opens never consume these touches or use a signed-in account ID.

## Before initializing

1. Ask the workspace owner to enable **Deep Links → your app → App analytics → Set up analytics** for an eligible app. Copy its App ID and App API Key. Keep server keys out of the app.
2. Store the user's choice in the host app, separately from analytics. In these examples `permission` is a nullable Boolean. True means granted, false means denied, and missing means unknown. Supply the current choice every process start. A previous denial must be applied even when the app is starting offline.
3. Read your existing launch marker before advancing it. In the examples `wasLaunchedBefore` is nullable. A missing marker in an upgraded app is ambiguous. Only pass false if your app can positively confirm this is its first launch. When there is no reliable history use unknown.

| Host evidence | Sequence 1 signal | Dashboard outcome |
| --- | --- | --- |
| Confirmed first launch on this installation | `first_launch` | First seen and one estimated install |
| Previously launched, including a known upgrade | `existing` | First seen and zero new installs |
| No trustworthy history, including ambiguous delayed consent | `unknown` | First seen. A dash for estimated installs when all histories are unknown. |

The installation ID alone never proves a new install. Only the first event carries this signal. Use the same signal for a repeated grant. Omit the optional history field if unsure.

## Android and Java

Add the Shortify Maven repository and the [Kotlin package](../kotlin/README.md). The Android artifact brings in process lifecycle support. Start from `Application.onCreate` on the main thread. The adapter ignores secondary processes.

```kotlin
import com.shortify.sdk.*

val consent = when (permission) {
    true -> Consent.GRANTED
    false -> Consent.DENIED
    null -> Consent.UNKNOWN
}
val history = when (wasLaunchedBefore) {
    true -> InitialRun.EXISTING
    false -> InitialRun.FIRST_LAUNCH
    null -> InitialRun.UNKNOWN
}
val sdk = Shortify.initialize(
    this, appId, appKey, ShortifyConfig(environment = "test"),
    AnalyticsOptions(autoTrackOpens = true, consent = consent, initialRun = history)
)
```

Java callers can use futures and `sdk.getAsyncLinks()` for link operations.

```java
import com.shortify.sdk.*;

Consent consent = permission == null ? Consent.UNKNOWN
    : permission ? Consent.GRANTED : Consent.DENIED;
AndroidAppAnalytics sdk = ShortifyAndroid.initialize(
    this, appId, appKey, new ShortifyConfig("https://api.shortify.com", "test", 10000),
    new AnalyticsOptions(true, consent, InitialRun.UNKNOWN)
);
```

After saving a decision, call `sdk.setConsent(Consent.GRANTED)` or `sdk.setConsent(Consent.DENIED)`. Check the returned future. Keep the app owner across activity recreation. Use `sdk.observeStatus { ... }` and close the returned observation when the view goes away. [Android example](../examples/android/README.md)

## KMP iOS

Initialize on the main thread in the iOS app. Use 0.2.1 or later when calling from a SwiftUI app initializer. A saved grant can arrive before UIKit has created the first scene. Shortify waits for foreground activity, combines visibility across scenes and ignores temporary inactivity.

```kotlin
import com.shortify.sdk.*

val sdk = Shortify.initialize(
    appId, appKey, ShortifyConfig(environment = "test"),
    AnalyticsOptions(autoTrackOpens = true, consent = Consent.UNKNOWN)
)
```

Call the suspend function `sdk.setConsent(Consent.GRANTED, history)` when permission resolves. On withdrawal await `sdk.setConsent(Consent.DENIED)`. Keep your links on `sdk.links`.

## Swift

Use the [Swift package](../swift/README.md) in your SwiftUI app or UIKit delegate. Initialize once on the main actor, outside individual views. Shortify observes all scenes.

```swift
import Shortify

let consent: Consent = permission.map { $0 ? .granted : .denied } ?? .unknown
let history: InitialRun = wasLaunchedBefore.map { $0 ? .existing : .firstLaunch } ?? .unknown
let sdk = try Shortify.initialize(
    appId: appId, appKey: appKey, config: .init(environment: "test"),
    analytics: .init(autoTrackOpens: true, consent: consent, initialRun: history)
)
```

Use `await sdk.setConsent(.granted)` or `await sdk.setConsent(.denied)`. Observe `for await status in await sdk.statuses()` from a cancellable task. [SwiftUI example](../examples/ios/ShortifyExample.swift)

## React Native

Install `@shortify/sdk` and `react-native-url-polyfill`. Install pods on iOS and rebuild both apps. Use the React Native entry point from the application bootstrap module. It includes Android and iOS private storage, a secure UUID generator, app and OS metadata, and an AppState listener. It requires a native build.

```ts
import "react-native-url-polyfill/auto"
import { initialize } from "@shortify/sdk/react-native"

const sdk = initialize({
  appId, appKey, environment: "test",
  analytics: {
    autoTrackOpens: true,
    consent: permission === true ? "granted" : permission === false ? "denied" : "unknown",
    initialRun: wasLaunchedBefore === true ? "existing"
      : wasLaunchedBefore === false ? "first_launch" : "unknown"
  }
})
```

Use `await sdk.setConsent("granted")` or `await sdk.setConsent("denied")`. The function returned by `sdk.subscribe(status => ...)` removes the status listener. Component unmounts should remove only their UI subscription.

## Flutter

Use the optional [`shortify_flutter` plugin](https://github.com/shortify/shortify-sdk/tree/v0.2.1/flutter) from this release. The plugin re-exports the Dart client from pub.dev. Add it to `pubspec.yaml`, run `flutter pub get` and rebuild your apps. Call once in the main UI isolate before `runApp`. Android uses the app's no-backup directory. iOS excludes the Application Support subdirectory from backups.

```yaml
dependencies:
  shortify_flutter:
    git:
      url: https://github.com/shortify/shortify-sdk.git
      ref: v0.2.1
      path: flutter
```

```dart
import 'package:shortify_flutter/shortify_flutter.dart';

final sdk = Shortify.initialize(
  appId: appId, appKey: appKey,
  config: const ShortifyConfig(environment: 'test'),
  analytics: AnalyticsOptions(
    autoTrackOpens: true,
    consent: switch (permission) {
      true => Consent.granted, false => Consent.denied, null => Consent.unknown,
    },
    initialRun: switch (wasLaunchedBefore) {
      true => InitialRun.existing, false => InitialRun.firstLaunch, null => InitialRun.unknown,
    },
  ),
);
```

Use `await sdk.setConsent(Consent.granted)` or `await sdk.setConsent(Consent.denied)`. Read `sdk.status` for the current snapshot and listen to `sdk.changes` for updates.

## Consent changes and recovery

Use a single app owner per API origin, app ID, platform and environment. Equivalent startup calls reuse it. Reinitialization cannot restore a withdrawn grant. A saved denial for the same owner overrides changed tracking options. Keep the same credential, timeout, launch evidence and adapter. Use `setConsent` for subsequent decisions. Save denial in the host even if clearing fails. A false result on withdrawal means you must retry denial until deletion succeeds, including on restart. Keep collection off meanwhile. Already accepted uploads cannot be retracted by local deletion.

| Delivery status | What to do |
| --- | --- |
| Off, awaiting consent or denied | Check host options and the saved choice. No opens are sent. |
| Waiting for foreground | Bring the app into view. |
| Queued or retrying | The open is stored. Check connectivity. Automatic retries respect server backoff. |
| Accepted | Check `lastAcceptedSequence` separately from the user's switch. A 202 receipt precedes dashboard processing. |
| Server disabled | Ask the owner to enable collection, then call `retry()` with permission still granted. The rejected batch is discarded and its sequence stays used. |
| Invalid credentials or paused | Check the App API Key, app ID, environment and endpoint. For key rotation close the app owner first and initialize with the corrected key. |
| Limited | Wait for the reset. The rejected batch is discarded. |
| Storage error or clear failed | Restore private storage. For a failed clear retry denial before permitting another grant. |

## Existing manual integrations

Keep `DeepLinks` and the existing `appAnalytics` or `manualAppAnalytics` controller if a custom host already owns visibility. Call `enable` only after permission, forward aggregate foreground and background transitions in order, and call `disableAndClear` on withdrawal. Ignore focus, inactive states and link callbacks. The JS native entry point, Dart core, Kotlin and Swift retain this path. Never use it in parallel with automatic initialization. Choose a single JS runtime or Dart main isolate. When migrating, remove old observers before starting automatic tracking. Reuse the same app ID and environment to retain the existing private queue.

## Delivery and privacy

- The SDK saves a random installation UUID, sequence, UTC occurrence time, first-run signal and optional app version and OS major in app-private storage. Platform and environment come from the client. A trusted edge may supply the upload country. Shortify stores a scoped pseudonymous hash of the ID. Keep keys, raw IDs, requests and queued data out of logs.
- The controller persists before upload, batches at most 50 opens, and retries transient failures while visible with backoff. Call `flush()` on connectivity recovery if desired. It respects backoff. The local queue holds at most 200 entries and 128 KiB. It prioritizes an unexpired first open over repeats. Live uploads expire after seven days, test uploads after 24 hours. The server reports up to 90 days live and the latest 24 hours in test.
- A disabled response clears pending opens and pauses until explicit enable. A daily cap drops the rejected batch and suppresses recording until reset. Storage failure pauses recording. Handle `storage`, `paused` and `dropped` diagnostics without logging event contents. Keep the stored permission denied until deletion succeeds.
- For a user-requested erasure, `installationIdForErasure()` returns only the currently loaded ID while enabled. It creates nothing. Obtain it before clearing, then clear immediately. Send the request through the app owner's authenticated support process with app ID, environment and platform. Clearing local storage cannot retract an accepted upload. No public app credential can read or erase server data.
- The low-level `recordAppEvents` method is for hosts that own the entire queue. See the [API contract](api.md). Keep the ID, sequence and original event unchanged on retry. A 202 receipt means accepted for delivery. Avoid combining this path with automatic collection.

## Before distributing an app

Check the data flows in the build you intend to ship. The automatic open event sends an installation identifier and product interactions to Shortify for analytics. It also includes the app and environment, optional version information and the first-run signal. Country can be derived at upload. No advertising ID, precise location or signed-in user ID is part of an automatic open. Other calls, such as custom events with an external user ID or properties, need their own review.

The Swift package includes `PrivacyInfo.xcprivacy`. It covers the SDK's optional link and event APIs as well as app analytics and treats installation-associated data as linked. Review the [privacy report from the archive](https://developer.apple.com/documentation/bundleresources/describing-data-use-in-privacy-manifests) and the app's [App Store disclosures](https://developer.apple.com/app-store/app-privacy-details/). The React Native and Flutter adapters include privacy manifests too. Account for the host and other dependencies in each final archive. Review the [Google Play Data safety guidance](https://developer.android.com/privacy-and-security/declare-data-use) for Android builds.

Test the permission flow, withdrawal and backup exclusion in the signed app. Persist the host's decision separately from the analytics queue. If clearing storage fails, keep collection disabled and retry clearing before allowing a later opt-in.

## Verify in Test

With link tracking off, allow collection and open the app. Check the first receipt, background the whole app and return. On a clean test app expect **2 opens, 1 active installation and 1 first seen**. An in-app link and rotation add zero. Retry offline, restore connectivity, then stop and clear. Reopening without a new grant must send nothing. Switch to Live and verify that no test opens appear there.
