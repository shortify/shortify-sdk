# Mobile app analytics

This source build includes a private pilot for Android and iOS. Use a pilot SDK build and an approved app. The workspace owner must enable **Deep Links → your app → App analytics → Set up analytics**. Upgrading the SDK alone sends no app opens. Normal link resolution, attribution and custom events work independently.

## What an open means

An open is the first permitted foreground in the process or a return from the background. A background notification, a link while already visible, a rotation or a temporary interruption contributes zero. Aggregate visibility across windows. No session, timer for time spent, screen name, account ID or link is needed.

Keep one client and one controller per app, platform, API origin and environment. Use your **App API Key** and app ID from App settings. Choose `test` on a development build. Start each process dormant. After the host permits collection, enable once and supply the current visibility. On withdrawal call `disableAndClear()`, including on a new process if a previous decision was withdrawn. Leave the controller dormant while the decision is unknown. Preserve the queue on ordinary shutdown.

Only sequence 1 carries an initial run signal. Determine it from reliable app history **before** advancing a first-run marker.

| What the app knows | Wire value | What appears in the report |
| --- | --- | --- |
| First-ever launch on this installation | `first_launch` | First seen and one estimated install |
| Already launched, including an app upgrade | `existing` | First seen, existing |
| History missing or ambiguous, including delayed permission | `unknown` (default) | First seen, unknown |

A missing SDK identifier cannot prove a new install. An app update must never automatically report first launch. Downloads without an open cannot be measured. Distinct installations can include multiple devices per person, reinstalls or resets.

## Android and Java

Add `implementation("androidx.lifecycle:lifecycle-process:2.10.0")` to the host for automatic process visibility. On the main thread, keep the controller on the application, across activity recreation. The optional adapter ignores secondary processes.

```kotlin
import com.shortify.sdk.*

val links = DeepLinks(appKey, ShortifyConfig(environment = "test"))
val opens = links.appAnalytics(application, appId)
if (allowed) opens.enable(initialRun = InitialRun.UNKNOWN)
else opens.disableAndClear()
```

In Java, `ShortifyAndroid.deepLinks(appKey, config).appAnalytics(application, appId)` exposes `enable(InitialRun.UNKNOWN)` and `disableAndClear()`. The latter returns a future. For a custom KMP host use `links.manualAppAnalytics(appId, storage)` and suspend functions `enable`, `foreground` and `background`. KMP on iOS can use `links.appAnalytics(appId)` with its built-in file adapter. Use either automatic observation or manual callbacks. [Android example](../examples/android/README.md)

## Swift

For UIKit keep an `AppVisibility` on the main actor. It registers for visibility changes across all scenes and checks visibility when enabled.

```swift
import Shortify

let links = try DeepLinks(appKey: appKey, config: .init(environment: "test"))
let opens = links.appAnalytics(appId: appId)
let visibility = AppVisibility(opens)
if allowed { visibility.enable(initialRun: .unknown) }
else { await visibility.disableAndClear() }
```

For SwiftUI call `await opens.enable()` and then forward the current app-level `scenePhase` and changes in order. Use `await opens.foreground()` for active and `await opens.background()` for background. Ignore inactive. See the [SwiftUI example](../examples/ios/ShortifyExample.swift) for serialized callbacks.

## React Native

Use the native entry point with a secure UUID v4 generator and a private atomic storage adapter. Both can bridge to native code. In the host, after permission, attach a single listener and also check `AppState.currentState`.

```ts
import { deepLinks } from "@shortify/sdk/native"
import { AppState } from "react-native"

const links = deepLinks(appKey, { platform, environment: "test" })
const opens = links.appAnalytics({ appId, storage, randomUUID })
await opens.enable("unknown")
function changed(state: string | null) {
  if (state === "active") void opens.foreground()
  if (state === "background") void opens.background()
}
const listener = AppState.addEventListener("change", changed)
changed(AppState.currentState)
```

Ignore inactive, focus, blur and unresolved state. On withdrawal remove the listener and await `opens.disableAndClear()`. A storage `read(key)` returns the complete saved string or null only if absent. `replace(key, value)` atomically replaces or, for null, removes the file. Reject on any I/O failure. Use no-backup private files and a single writer. Do not put these values in synced storage or reuse another identifier.

## Flutter

Keep the Dart SDK independent of widgets. The host supplies a private no-backup directory and owns one listener after permission.

```dart
final links = DeepLinks(appKey, config: const ShortifyConfig(environment: 'test'));
final opens = links.appAnalytics(
  appId: appId, storage: AppAnalyticsFileStorage(privateDirectory),
);
await opens.enable(initialRun: InitialRun.unknown);
void changed(AppLifecycleState phase) {
  if (phase == AppLifecycleState.resumed) unawaited(opens.foreground());
  if (phase == AppLifecycleState.hidden || phase == AppLifecycleState.paused) {
    unawaited(opens.background());
  }
}
final listener = AppLifecycleListener(onStateChange: changed);
final phase = WidgetsBinding.instance.lifecycleState;
if (phase != null) changed(phase);
```

Use `dart:async` for `unawaited` and `package:flutter/widgets.dart` for lifecycle APIs. `privateDirectory` returns a `Future<Directory>`. Supply Android's `noBackupFilesDir` or an iOS Application Support subdirectory excluded from backups. Dispose the listener on teardown. On withdrawal also await `opens.disableAndClear()`.

## Delivery and privacy

- The SDK saves a random installation UUID, sequence, UTC occurrence time, first-run signal and optional app version and OS major in app-private storage. Platform and environment come from the client. A trusted edge may supply the upload country. Shortify stores a scoped pseudonymous hash of the ID. Keep keys, raw IDs, requests and queued data out of logs.
- The controller persists before upload, batches at most 50 opens, and retries transient failures while visible with backoff. Call `flush()` on connectivity recovery if desired. It respects backoff. The local queue holds at most 200 entries and 128 KiB. It prioritizes an unexpired first open over repeats. Live uploads expire after seven days, test uploads after 24 hours. The server reports up to 90 days live and the latest 24 hours in test.
- A disabled response clears pending opens and pauses until explicit enable. A daily cap drops the rejected batch and suppresses recording until reset. Storage failure pauses recording. Handle `storage`, `paused` and `dropped` diagnostics without logging event contents. Check clear failures and retry deletion before permitting further collection.
- For a user-requested erasure, `installationIdForErasure()` returns only the currently loaded ID while enabled. It creates nothing. Obtain it before clearing, then clear immediately. Send the request through the app owner's authenticated support process with app ID, environment and platform. Clearing local storage cannot retract an accepted upload. No public app credential can read or erase server data.
- The low-level `recordAppEvents` method is for hosts that own the entire queue. See the [API contract](api.md). Keep the ID, sequence and original event unchanged on retry. A 202 receipt means accepted for delivery. Avoid combining this path with automatic collection.

## Before distributing an app

Check the data flows in the build you intend to ship. The automatic open event sends an installation identifier and product interactions to Shortify for analytics. It also includes the app and environment, optional version information and the first-run signal. Country can be derived at upload. No advertising ID, precise location or signed-in user ID is part of an automatic open. Other calls, such as custom events with an external user ID or properties, need their own review.

The Swift package includes `PrivacyInfo.xcprivacy`. It covers the SDK's optional link and event APIs as well as app analytics and treats installation-associated data as linked. Review the [privacy report from the archive](https://developer.apple.com/documentation/bundleresources/describing-data-use-in-privacy-manifests) and the app's [App Store disclosures](https://developer.apple.com/app-store/app-privacy-details/). Hosts that use KMP, Flutter or React Native without the Swift package must account for their own native adapters and dependencies. Review the [Google Play Data safety guidance](https://developer.android.com/privacy-and-security/declare-data-use) for Android builds.

Test the permission flow, withdrawal and backup exclusion in the signed app. Persist the host's decision separately from the analytics queue. If clearing storage fails, keep collection disabled and retry clearing before allowing a later opt-in.

## Verify in Test

With link tracking off, allow collection and open the app. Check the first receipt, background the whole app and return. On a clean test app expect **2 opens, 1 active installation and 1 first seen**. An in-app link and rotation add zero. Retry offline, restore connectivity, then stop and clear. Reopening without a new grant must send nothing. Switch to Live and verify that no test opens appear there.
