# iOS example

Open [ShortifyExample.xcodeproj](ShortifyExample.xcodeproj) with Xcode, select the ShortifyExample scheme and an iOS 16+ simulator, then run. The project uses the [local Swift package](../../swift/README.md). The package supports iOS 15 and the sample uses iOS 16's NavigationStack.

Tap **Preview product**. A local object passes through the same allowlist as a real link and displays Green tea. The preview needs no account and sends no network requests to Shortify.

## Try a Universal Link

1. In [ShortifyExample.swift](ShortifyExample.swift) replace the host and the placeholder **App API Key**. Keep the Server API Key on the backend.
2. Change the Associated Domains entry in [the entitlements file](ShortifyExample.entitlements), choose your signing team and set the target bundle identifier to match the Shortify deep-link app.
3. Create a link under that app with key `tea` and public metadata `{"screen":"product","sku":"tea"}`.
4. Follow the [iOS verification checklist](../../docs/ios.md). Tap **Resolve link** to verify the API path, then open the HTTPS link from Messages on a signed device to verify the OS handoff.

The sample uses `onOpenURL` and cancels a pending resolution when a newer link arrives. It deliberately leaves click tracking and install attribution to the host application's consent and lifecycle flow.

## Test foreground opens

Configure the app key and `analyticsAppId` in [ShortifyExample.swift](ShortifyExample.swift) for an enabled [test app](../../docs/mobile-analytics.md). Leave the ID blank to hide the controls. Allow Test opens, background and return, then stop and clear. The app uses a separate Test client and reports unknown initial history.

Automatic tracking starts in the app's `TestOpens` owner with the saved consent choice. No manual foreground or install event is needed. The delivery state and last accepted sequence show server progress. Restart while permission is granted to confirm the sequence advances. After withdrawal, restart again and confirm there is no upload. Previous receipts remain on the server.
