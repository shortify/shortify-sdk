# Shortify for JavaScript and TypeScript

One dependency-free package, with separate entry points for servers, browsers and native apps. Type declarations ship with the ESM and CommonJS builds. Use Node 20+ or a current browser with Fetch, URL and AbortController. The repository's contract suite uses Node 24+.

## Install

```sh
npm install @shortify/sdk
```

Use `@shortify/sdk` in a trusted backend, `@shortify/sdk/browser` for short links on a website, or `@shortify/sdk/native` in React Native. Each entry point includes TypeScript declarations. For a local build, run `npm ci && npm pack` inside `javascript` and install the resulting tarball.

## Server

Keep `SHORTIFY_SERVER_KEY` in the server environment. In Next.js import the root package only from server-only code such as a route handler or worker. A runtime check cannot remove credentials already embedded by a bundler.

```ts
import { Shortify, ShortifyError } from "@shortify/sdk"

const key = process.env.SHORTIFY_SERVER_KEY
if (!key) throw new Error("Missing Shortify key")
const api = new Shortify(key, { timeoutMs: 10_000 })

export async function createProductLink(jobId: string) {
  try {
    const { data } = await api.links.create({
      domain: "go.example.com",
      url: "https://example.com/products/tea",
      objects: { sku: "tea" },
    }, { idempotencyKey: jobId })
    return data.shortLink
  } catch (error) {
    if (error instanceof ShortifyError) {
      console.warn(error.status, error.code, error.requestId, error.retryAfter)
    }
    throw error
  }
}
```

For CommonJS use `const { Shortify } = require("@shortify/sdk")`. The following plain JavaScript works inside an async function.

```js
const { data: offer } = await api.deepLinks.create({
  appId: process.env.SHORTIFY_APP_ID,
  key: "tea",
  objects: { screen: "product", sku: "tea" },
})
await api.deepLinks.update(offer.id, { comments: null })
const report = await api.analytics.link(offer.id, { range: "7d" })
console.log(report.data.summary.totalClicks)
for await (const domain of api.domains.all({ limit: 50 })) {
  console.log(domain.domain)
}
```

`links` and `deepLinks` have `create`, `get`, `list`, `all`, `update` and permanent `delete`. `domains` has `list`, `all` and `get`. Use `analytics.link`, `analytics.app`, `analytics.events` or `analytics.allEvents` for reports and exports. `events.track(name, context)` and `events.publish(events)` send product events.

Pass a request option such as `{ signal: controller.signal, requestId: traceId }` as the last argument. Use `list({}, options)` or `click(ref, {}, options)` when skipping optional arguments. A cancelled request has code `cancelled`. A deadline has code `timeout`. `ShortifyError` also exposes optional `details`. Supply `baseUrl` only from trusted configuration. A custom `fetch` receives the API key and must honor aborts and refuse redirects.

## Browser

Use the **Short-link Client Key**. This entry point exposes only `resolve`, `click`, `track` and `publish`. It does not set cookies, create identifiers or navigate the browser. It uses credential-free Fetch requests with the client key in a header.

```js
import { shortLinks } from "@shortify/sdk/browser"

const links = shortLinks("pk_live_replace_me")
const { data: { link } } = await links.resolve("https://go.example.com/tea")

// Call this only for a real, consented action the app handled.
async function onSelect(eventId) {
  const { data: click } = await links.click({ linkId: link.linkId })
  return links.track("item_selected", { clickId: click.clickId, eventId })
}
```

Allow the API origin in your site's `connect-src` policy. A reverse proxy must forward OPTIONS requests and the client headers. Use a backend when a visitor needs to create or manage a link.

## Native JavaScript

For a compatible Android or iOS JavaScript runtime use the native entry point. Supply the real platform, for example `Platform.OS` in a React Native mobile build after narrowing it to `"android" | "ios"`. Use the platform's initial URL and subsequent URL callback. Unsubscribe on cleanup.

```ts
import { deepLinks } from "@shortify/sdk/native"

export function mobile(appKey: string, platform: "android" | "ios") {
  const app = deepLinks(appKey, { platform })
  return async (url: string) => {
    const result = await app.handleLink(url, "go.example.com")
    const fields = result?.data.link.objects
    return fields?.screen === "product" && fields.sku === "tea" ? "tea" : null
  }
}
```

The helper filters HTTPS host, query and fragment before resolution. `app.firstOpen({ attributionId })` and `app.deferred({ attributionId })` redeem the same one-time match. Use one per installation. For ordinary links use `shortLinks(clientKey, { platform })` from the native entry point.

Native runtimes need standards-compatible URL, Fetch, AbortController and redirect handling. Verify the target runtime with your networking adapter. If it cannot reject redirects, use the native Kotlin or Swift client. A browser or WebView must use the browser entry point. The separate React Native analytics bridge handles storage. Continue forwarding incoming URLs explicitly.

See [HTTP and error behavior](https://github.com/shortify/shortify-sdk/blob/main/docs/api.md) and [event and attribution guidelines](https://github.com/shortify/shortify-sdk/blob/main/docs/attribution.md) in the source checkout.

## App opens

In React Native, use `initialize` from `@shortify/sdk/react-native` with `react-native-url-polyfill/auto`. Install pods and rebuild the apps. The Android and iOS storage bridge ships with the package. Other native JS hosts can pass their own adapter to `initialize` from `@shortify/sdk/native`.

With [automatic app opens](https://github.com/shortify/shortify-sdk/blob/main/docs/mobile-analytics.md), provide the App ID, App API Key, `autoTrackOpens` and saved consent. Only a grant starts collection. Save later changes and apply them through `setConsent`. Denial stops uploads and clears local analytics. Leave launch history unknown unless you have reliable evidence. Linked first opens and custom events remain explicit.
