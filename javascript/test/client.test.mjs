import assert from "node:assert/strict"
import { createRequire } from "node:module"
import test from "node:test"
import "./app-analytics.test.mjs"
import { Shortify, ShortifyError } from "@shortify/sdk"
import { shortLinks } from "@shortify/sdk/browser"
import { deepLinks, shortLinks as nativeShort } from "@shortify/sdk/native"

const baseUrl = process.env.SHORTIFY_MOCK_URL
assert.ok(baseUrl)
const key = "sk_live_test"
const options = { baseUrl, environment: "test" }
const api = new Shortify(key, options)
const url = "https://go.example.com/offer"
const event = { eventId: "sale-1", properties: { amount: 12.5, trial: false } }

test("package exports and credential boundaries", () => {
  const require = createRequire(import.meta.url)
  assert.equal(typeof require("@shortify/sdk").Shortify, "function")
  assert.equal(require("@shortify/sdk/browser").Shortify, undefined)
  assert.equal(require("@shortify/sdk/native").Shortify, undefined)
  assert.throws(() => new Shortify("pk_live_test"))
  assert.throws(() => new Shortify("sk_live_"))
  assert.throws(() => shortLinks("pk_live_"))
  assert.throws(() => shortLinks("pk_live_test", { environment: "" }))
  assert.throws(() => deepLinks("pk_app_live_", { platform: "ios" }))
  assert.throws(() => shortLinks(key))
  assert.throws(() => shortLinks("pk_app_live_test"))
  assert.throws(() => deepLinks("pk_app_live_test", { platform: "browser" }))
  assert.throws(() => deepLinks("pk_live_test", { platform: "ios" }))
  assert.throws(() => new Shortify(key, { baseUrl: "http://example.com" }))
  assert.throws(() => new Shortify(key, { baseUrl: "https://user@example.com" }))
  assert.throws(() => api.links.get("../deep-links"))
  assert.throws(() => api.events.publish([]))
  assert.throws(() => api.events.publish(Array(51).fill(event)))
  assert.ok(!JSON.stringify(api).includes(key))
})

test("server management, clear-on-null, idempotency and cursor iteration", async () => {
  const query = { search: "A + B/東京", archived: false, limit: 2 }
  const found = []
  for await (const link of api.links.all(query)) found.push(link.id)
  assert.deepEqual(found, ["link_1", "link_2"])
  assert.equal(query.cursor, undefined)
  const result = await api.links.create({ domain: "go.example.com", url: "https://example.com/item" }, { idempotencyKey: "create-1" })
  assert.equal(result.requestId, "req_1")
  assert.equal(result.data.shortLink, url)
  assert.equal((await api.deepLinks.list()).data[0].linkType, "DEEPLINK")
  await api.deepLinks.create({ appId: "app_1", key: "offer", objects: { sku: "A1" } }, { idempotencyKey: "create-2" })
  for (const [group, id] of [[api.links, "link_1"], [api.deepLinks, "deep_1"]]) {
    assert.equal((await group.get(id)).data.id, id)
    assert.equal((await group.update(id, { comments: null })).data.comments, null)
    assert.equal((await group.delete(id)).data.deleted, true)
  }
  assert.equal((await api.domains.list()).pagination.hasMore, false)
  assert.equal((await api.domains.get("dom_1")).data.verified, true)
  assert.equal((await api.analytics.link("link_1", { range: "30d", traffic: "bots" })).data.summary.totalClicks, 9)
  assert.deepEqual((await api.analytics.app("app_1")).data.topLinks, [])
  assert.equal((await api.analytics.events({ eventType: "customer_event" })).data[0].sdkEventName, "purchase")
  const purchase = { name: "purchase", linkId: "link_1", ...event }
  const receipt = await api.events.publish([purchase, purchase])
  assert.deepEqual(receipt.data.accepted.map(row => row.status), ["queued", "duplicate"])
})

test("browser and both mobile platforms, no background calls", async () => {
  const browser = shortLinks("pk_live_test", options)
  assert.equal(browser.deferred, undefined)
  for (const platform of ["android", "ios"]) {
    const app = deepLinks("pk_app_live_test", { ...options, platform })
    for (const client of [browser, app, nativeShort("pk_live_test", { ...options, platform })]) {
      const { data: { link } } = await client.resolve(url)
      assert.equal(link.objects.nested.at(-1), "東京")
      const { data: { clickId } } = await client.click({ linkId: link.linkId })
      await client.track("purchase", { clickId, ...event })
    }
    assert.equal(app.handleLink("https://go.example.com.evil.test/offer", "go.example.com"), null)
    assert.equal(app.handleLink("https://secret@go.example.com/offer", "go.example.com"), null)
    await app.handleLink(url + "?private=value#private", "go.example.com")
    assert.equal((await app.firstOpen({ attributionId: "attr_1" })).data.deferredDeepLink.key, "offer")
    assert.equal((await app.deferred({ attributionId: "attr_1" })).data.matched, false)
    const batch = { schemaVersion: 1, appId: "app_1", installationId: "d184a1c1-44c6-4fa9-b780-27c9820cc28f",
      events: [{ type: "app_open", sequence: 1, occurredAt: new Date().toISOString(), initialRun: "unknown" }] }
    assert.deepEqual((await app.recordAppEvents(batch)).data.accepted, [{ sequence: 1, status: "queued" }])
    assert.equal(browser.appAnalytics, undefined)
    assert.equal(nativeShort("pk_live_test", { ...options, platform }).recordAppEvents, undefined)
  }
})

test("HTTP failure, malformed success, redirect and cancellation", async () => {
  await assert.rejects(api.links.get("limited"), error => error instanceof ShortifyError &&
    error.status === 429 && error.code === "rate_limited" && error.requestId === "req_1" &&
    error.retryAfter === 7 && error.details.retry && !JSON.stringify(error).includes(key))
  await assert.rejects(api.links.get("broken"), { code: "invalid_response" })
  await assert.rejects(api.links.get("redirect"), { code: "transport_error" })
  await assert.rejects(api.links.get("slow", { signal: AbortSignal.abort() }), { code: "cancelled" })
  await assert.rejects(new Shortify(key, { baseUrl, timeoutMs: 50 }).links.get("slow"), { code: "timeout" })
})

test("pagination terminates on repeated cursors", async () => {
  const looping = new Shortify(key, { baseUrl, fetch: async () => Response.json({
    requestId: "rid", success: true, data: [], pagination: { hasMore: true, nextCursor: "again" },
  }) })
  await assert.rejects(looping.links.all().next(), { code: "invalid_response" })
})
