# Backend and API reference

Every SDK uses `https://api.shortify.com` by default and adds `/v1` exactly once. Set a different origin only from trusted application configuration. HTTP is reserved for loopback testing. SDKs supply `api-key`, SDK name and version, and the platform and environment for client requests. The caller supplies a key once when constructing a client.

## Operations

Paths below are relative to `/v1`. The JavaScript names illustrate the mapping. Other packages use the naming conventions in their own README.

| Method | Path | Server operation |
| --- | --- | --- |
| GET | `/links` | `links.list(query)` |
| POST | `/links` | `links.create(input, options)` |
| GET | `/links/{linkId}` | `links.get(id)` |
| PATCH | `/links/{linkId}` | `links.update(id, fields)` |
| DELETE | `/links/{linkId}` | `links.delete(id)` |
| GET | `/deep-links` | `deepLinks.list(query)` |
| POST | `/deep-links` | `deepLinks.create(input, options)` |
| GET | `/deep-links/{linkId}` | `deepLinks.get(id)` |
| PATCH | `/deep-links/{linkId}` | `deepLinks.update(id, fields)` |
| DELETE | `/deep-links/{linkId}` | `deepLinks.delete(id)` |
| GET | `/domains` | `domains.list(query)` |
| GET | `/domains/{domainId}` | `domains.get(id)` |
| GET | `/analytics/links/{linkId}` | `analytics.link(linkId, query)` |
| GET | `/analytics/deep-link-apps/{appId}` | `analytics.app(appId, query)` |
| GET | `/analytics/events` | `analytics.events(query)` |
| POST | `/events` | `events.track(name, context)` or `events.publish(events)` |

| Method | Path | Scoped client operation |
| --- | --- | --- |
| POST | `/client/short-links/resolve` | `short.resolve(reference)` |
| POST | `/client/short-links/click` | `short.click(reference, context)` |
| POST | `/client/short-links/events` | `short.track(name, context)` or `short.publish(events)` |
| POST | `/client/deep-links/resolve` | `app.resolve(reference)` |
| POST | `/client/deep-links/click` | `app.click(reference, context)` |
| POST | `/client/deep-links/events` | `app.track(name, context)` or `app.publish(events)` |
| POST | `/client/deep-links/first-open` | `app.firstOpen(context)` |
| POST | `/client/deep-links/app-events` | `app.recordAppEvents(batch)` · opt-in mobile analytics |
| POST | `/client/deep-links/deferred` | `app.deferred(context)` |

A short-link reference is a full short URL, a `linkId` or a `domain` and `key` pair. An app client may also use its own link `key`. A client resolve returns `data.link.linkId` while a server create returns `data.id`. A link ID is distinct from its human-facing path key. Client operations do not grant management or analytics read access.

## Mobile analytics

The [automatic integration](mobile-analytics.md) handles app opens independently of deep-link attribution. The workspace owner must enable the app and the user must grant consent. Only supported native clients using the app's own App API Key can write them. Set `x-shortify-platform` to `android` or `ios` and `x-shortify-environment` to `test` or `live`. Use `application/json` with at most 32 KiB, a random installation UUID v4, schema version 1 and 1–50 opens.

```json
{
  "schemaVersion": 1,
  "appId": "your_app_id",
  "installationId": "ce7ffaed-ae72-44e6-aeb4-8cacecadd45d",
  "events": [
    {"type":"app_open","sequence":1,"occurredAt":"2026-12-26T11:33:00.000Z","initialRun":"unknown"}
  ]
}
```

Generate real occurrence times in UTC with three fractional digits. Live events may be up to seven days old. Test events must be younger than 24 hours. Both allow five minutes of future clock skew and reject opens from before the current collection period. Only sequence 1 takes `initialRun`, one of `first_launch`, `existing` or `unknown`. Increment the counter per open. Optional `appVersion` is a release label up to 32 ASCII letters, digits or `._+-` characters. Optional `osMajor` is an integer from 1 through 999.

HTTP 202 returns `data.accepted` in input order with `sequence` and status `queued` or `duplicate`. Retry identical data on ambiguous responses. A 400 or 409 rejects the batch and may identify bad items by zero-based `error.details.indexes`. A 413 requires smaller batches. Stop collection on `app_analytics_disabled`. The server app report for links remains separate.

On `429 rate_limited` or `503`, keep the events and honor `Retry-After` before trying again. On `429 app_analytics_limit`, drop the rejected batch, preserve the counter and suspend collection until the indicated reset. The mobile controller handles both cases and saves the deadline across app restarts.

## Create and edit

Use `url` and `domain` to create a short link. Set `key` for a fixed path or let the service generate one. For a deep link supply `appId` and `key`. Configure the app's default destination first, or include an appropriate destination. Create apps and verify domains in the dashboard. The domain APIs are read-only.

Common options include `title`, `comments`, `tags`, `expiresAt`, `expiredUrl`, `password`, `tracking`, `socialPreview`, `objects` and platform overrides. Use ISO 8601 UTC timestamps. Keep `objects` small, version the shape when necessary and assume it is public. Use strings for identifiers that exceed the safe integer range of JavaScript.

```ts
const created = await api.links.create({
  url: "https://example.com/products/tea",
  domain: "go.example.com",
  title: "Tea",
  tracking: { utmSource: "newsletter", utmCampaign: "spring" },
  objects: { screen: "product", sku: "tea" },
}, { idempotencyKey: job.id })

const id = created.data.id
await api.links.update(id, { comments: null })
const report = await api.analytics.link(id, { range: "30d", traffic: "human" })
```

PATCH sends the supplied fields. Omit a field to preserve its value. For nullable fields such as `comments`, send JSON `null` to clear it. Check the updated record before changing a URL or key already in circulation. **DELETE permanently removes a link.** Its receipt contains `id`, `deleted` and `alreadyDeleted`. A repeated delete may also return a missing-resource error. Keep a copy before deleting if you need a recovery path.

## Results and pages

A successful call returns `data` and `requestId`. Lists add `pagination`. An empty list is a normal success.

```json
{
  "success": true,
  "requestId": "req_123",
  "data": [],
  "pagination": { "limit": 25, "hasMore": false, "nextCursor": null }
}
```

- Pass `limit` from 1 to 100. The default is 25. Preserve filters and pass the opaque `nextCursor` unchanged while `hasMore` is true. Stop on a missing or repeated cursor. The API can return one final empty page.
- Links and domains accept `search`, `domain`, `archived` and `sort`. Archived defaults to false. Sort by `created_at_asc`, `created_at_desc`, `updated_at_asc` or `updated_at_desc`. Links also accept `tag` and click sorting with `clicks_asc` or `clicks_desc`.
- Link and app reports accept `range` of `24h`, `7d`, `30d` or `90d`, and `traffic` of `human`, `bots` or `all`. Defaults are `7d` and `human`.
- Raw exports use `range`, `limit`, `cursor` and `eventType`. Types are `all`, `click`, `launch_view_impression`, `launch_view_auto_open_attempt`, `launch_view_primary_click`, `launch_view_secondary_click`, `install`, `first_open` and `customer_event`. A product event's own name appears in `sdkEventName`.
- Analytics uses an outbox and can lag accepted writes. A failed analytics read does not undo a successful link or event write. Cursor results can move as records change. Deduplicate by stable ID when exporting.

## Errors and retries

SDK errors expose the API code, HTTP status when available, request ID, optional details and a retry delay in seconds when supplied. Local configuration and validation errors may be native language exceptions. Keep request IDs for support. Redact keys, full incoming URLs, raw bodies, install referrers and user identifiers from logs.

| Outcome | Application action |
| --- | --- |
| `400` invalid input | Correct the body, reference or properties before sending again. |
| `401` or `403` | Check the credential, workspace, app and platform. Browser-origin requests cannot use app keys. |
| `404` | A resource may be missing, private, expired or out of scope. Use a safe fallback in mobile UI. |
| `409` | Check whether the key or idempotency identifier is already in use. |
| `429` | Respect `Retry-After` and workspace limits. A plan limit may need intervention. |
| `503` | Inspect the code. Analytics may be disabled. Retry transient unavailability with a bounded delay. |
| Timeout, transport failure or invalid response | Check connectivity and the configured origin. Reconcile writes before retrying. |

Direct SDK calls use a 10-second default timeout and leave application-level retries to the caller. The optional [mobile analytics controller](mobile-analytics.md) manages its own queue and retries for app opens. For calls you manage, bound your total retry budget, add jitter and honor `Retry-After`. A transport can have its own behavior for safe reads. A timed-out write may have succeeded on the server.

For a create, generate one unique visible-ASCII `Idempotency-Key` of 1–255 characters and persist it with the operation. The service can replay a stored response for 24 hours. Reusing a key with different input can return `409`. The record is saved after the write, so concurrent requests or a crash before recording can still duplicate work. Serialize your own jobs when this matters. For events, use [stable event IDs](attribution.md#product-events). Avoid blind retries of clicks and one-time attribution calls.
