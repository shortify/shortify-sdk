# Attribution and product events

Use the shortest path that answers your question. A link can open a product without sending analytics. Every SDK call is explicit. The libraries do not start background sessions, read advertising IDs, inspect the clipboard or store attribution by default.

| Goal | Call | Result |
| --- | --- | --- |
| Find the destination or route metadata | `resolve` or the platform URL handler | Public link fields, no new click |
| Count a real interaction your app handled | `click` | Click, session and attribution IDs, expiry and eligibility |
| Record the first launch and retrieve a pending route | `firstOpen` | `openId`, `matched` and optional `deferredDeepLink` |
| Retrieve a pending route without a first-open event | `deferred` | `matched` and optional `deferredDeepLink` |
| Record a separate install milestone | `firstOpen` with `eventType: "install"` | A conversion without consuming the pending route |
| Report a business event | `track` or `publish` | One receipt per event, marked `queued` or `duplicate` |

## Already installed

1. Let the OS deliver an [Android App Link](android.md) or [iOS Universal Link](ios.md). Pass the URL and an exact ASCII hostname from your trusted configuration to the platform helper. It accepts HTTPS, removes the query and fragment and resolves the public route. Never derive the allowed host from the incoming URL.
2. Validate `objects` against your app's schema. Allow only known screens and IDs. Check access using the signed-in account. A link, promotion code or event is never sufficient authorization.
3. If your app handled the tap directly and needs click analytics, call `click` once after any required consent. The regular Shortify redirect may already have counted a browser click. Avoid recording the same interaction twice. Never count preview rendering or activity recreation as a new click.
4. Keep only the opaque identifiers needed to connect later actions, and only for as long as needed. Separate sessions and accounts. Clear pending state when the user signs out or revokes consent.

## Install after a click

An eligible, non-bot deep-link click creates a short-lived attribution record, also called a touch. The current window is seven days. Use the returned `expiresAt` when available. Short-link client clicks are ineligible for deferred deep links.

**Android.** A qualifying Shortify redirect to a Google Play app listing adds `shortify_attribution_id` to the Play referrer. Read it on the first eligible launch with [the Android helper](android.md#google-play-installs). The helper returns only the validated ID. The app and environment must match the original click. Browser-to-Play redirects use `android` and `live`.

**iOS.** A Universal Link opens an installed app. This SDK does not recover a token from an App Store installation. Use a fresh Universal Link after installation, or an explicit identifier that your service legitimately delivered to the same user for an eligible iOS touch. With no handoff, show normal onboarding. A randomly generated installation ID cannot recover a previous click on its own.

**Choose one redemption method.** Call `firstOpen` once if you want both a conversion and the route. Use `deferred` if you only need the route. Both consume a match atomically. The install variant records a separate milestone and leaves the touch available. Calling both redemption methods in sequence cannot retrieve the same touch twice.

- A missing match from `deferred` returns `matched: false` and no route.
- A first open with a valid explicit link may be recorded as unmatched with no deferred route. With neither an accessible link nor a match, expect `404 link_not_found`.
- A timeout after sending a claim may mean that it was already consumed. Avoid an unbounded retry loop. Store a successful route privately before navigating if your app needs crash recovery. Use a per-install guard to avoid recording first opens on each launch.
- Check `matched` and the returned metadata. Prefer an explicit incoming link over an older deferred route on the same launch. Offer normal navigation on failures.

## Matching rules in this API revision

The API checks workspace, app, platform and environment, excludes expired or consumed records and requires the current link to be accessible. It uses the first supplied identity in the following order.

1. An explicit `attributionId`.
2. A valid Google Play `installReferrer` on Android.
3. A `clickId`.
4. An `installId` that was also present at click time.
5. A shared `sessionId`.
6. An explicitly supplied opaque `deviceId` or `anonymousDeviceId`, hashed by the service.

Use a unique attribution or click ID whenever possible. A stale or malformed higher-priority identifier will not silently choose a different click. The API does not infer a match from browser headers. Avoid hardware identifiers and fingerprinting. The environment label selects a matching scope. It does not create an isolated workspace or separate analytics database. Use a test workspace for QA.

## Product events

Supply exactly one of `linkId`, `clickId` or `attributionId`. A link ID takes precedence when multiple references are supplied. For a click-associated conversion prefer its click ID alone. Use an opaque, unique `eventId` per logical action and keep it unchanged when retrying. Reusing one ID for two event names in a workspace can drop the second event. Deduplication depends on retained outbox records. Maintain your own system of record for payments and other critical transactions.

```ts
await api.events.publish([
  { name: "cart_add", eventId: "evt_m93ad", linkId: link.id, properties: { sku: "tea", units: 2 } },
  { name: "purchase", eventId: "evt_m93ae", linkId: link.id, properties: { currency: "USD", amount: 12.5 } },
])
```

Each request contains 1–50 events. Start the name with an ASCII letter, then use letters, digits, `_`, `.`, `:` or `-` for up to 64 characters total. A properties object can hold at most 50 fields. Keys are 1–64 characters. Values must be strings, finite numbers or booleans. The service stores string representations and truncates values to 500 characters. Nested objects and arrays belong in link metadata, outside event properties.

The API rejects some likely personal information. Do your own data minimization before transmission. Never include email addresses, phone numbers, names, credentials, raw referrers or sensitive details in event names, IDs or properties. Optional `externalUserId` should be an opaque application identifier. Do not depend on hashing to make personal data safe. IDs and metadata can appear in analytics exports.
