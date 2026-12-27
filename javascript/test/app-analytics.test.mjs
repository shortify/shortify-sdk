import { test } from "node:test"
import assert from "node:assert/strict"
import { deepLinks, initialize } from "@shortify/sdk/native"

const id = "d184a1c1-44c6-4fa9-b780-27c9820cc28f"
const success = events => Response.json({success: true, requestId: "local",
  data: {accepted: events.map(({sequence}) => ({sequence, status: "queued"}))}}, {status: 202})
const failure = (status, code, indexes) => Response.json({success: false, requestId: "local",
  error: {code, message: "Synthetic", details: {indexes}}}, {status, headers: {"Retry-After": "60"}})

let serial = 0
function fixture() {
  const appId = "demo_" + ++serial
  const calls = [], issues = [], saved = new Map()
  let generated = 0, reads = 0, now = Date.now()
  const storage = {
    async read(key) { reads++; return saved.get(key) ?? null },
    async replace(key, value) { if (value == null) saved.delete(key); else saved.set(key, value) }
  }
  const f = {
    calls, issues, saved, storage, appId, advance(ms) { now += ms },
    state() { return JSON.parse([...saved.values()][0]) },
    counts: () => [reads, generated, calls.length],
    respond: body => success(body.events),
    async fetch(url, init) {
      assert.equal(new URL(url).pathname, "/v1/client/deep-links/app-events")
      const body = JSON.parse(init.body)
      calls.push(body)
      return f.respond(body, init.signal)
    },
    controller(options = {}, overrides = {}) {
      const links = deepLinks("pk_app_live_test", { platform: "ios", environment: "test", ...overrides, fetch: f.fetch })
      const config = { appId, storage, randomUUID() { generated++; return id }, now: () => now,
        appVersion: "1.2.3", osMajor: 18, onIssue: issue => issues.push(issue), ...options }
      const analytics = links.appAnalytics(config)
      assert.equal(analytics, links.appAnalytics(config))
      return analytics
    }
  }
  return f
}

test("dormant until enabled, visible attach, duplicate signals, returns, restoration, withdrawal", async () => {
  const f = fixture()
  const app = f.controller()
  await app.foreground()
  assert.equal(await app.installationIdForErasure(), null)
  await app.flush()
  assert.deepEqual(f.counts(), [0, 0, 0])
  await Promise.all([app.enable("existing"), app.enable("first_launch"), app.foreground()])
  await app.flush()
  assert.deepEqual(f.counts(), [1, 1, 1])
  assert.equal(f.calls[0].events[0].initialRun, "existing")
  await app.background()
  await Promise.all([app.foreground(), app.foreground(), app.foreground()])
  await app.flush()
  assert.equal(f.state().sequence, 2)
  assert.equal(f.calls[1].events[0].initialRun, undefined)
  await app.background()
  assert.deepEqual(f.issues, ["configuration"])
  await app.close()
  const next = f.controller()
  await next.enable()
  assert.deepEqual(f.counts(), [1, 1, 2])
  await next.foreground()
  await next.flush()
  assert.deepEqual(f.counts(), [2, 1, 3])
  assert.equal(f.calls[2].events[0].sequence, 3)
  assert.equal(f.state().events.length, 0)
  assert.ok(![...f.saved.keys()].join(",").includes("pk_app"))
  assert.equal(await next.installationIdForErasure(), id)
  await next.disableAndClear()
  assert.equal(await next.installationIdForErasure(), null)
  await next.foreground()
  assert.equal(f.saved.size, 0)
  assert.deepEqual(f.counts(), [2, 1, 3])
})

test("persistent retry, ambiguous success, indexed errors and split responses", async t => {
  const f = fixture()
  let step = 0
  f.respond = body => {
    switch (step++) {
      case 0: return failure(429, "rate_limited")
      case 1: return Response.json({success: true, requestId: "x", data: {accepted: []}}, {status: 202})
      case 2: return failure(409, "sequence_conflict", [1])
      case 3: return failure(413, "too_large")
      default: return success(body.events)
    }
  }
  const app = f.controller()
  await app.enable("first_launch")
  for (let i = 0; i < 3; i++) {
    await app.foreground()
    await app.flush()
    await app.background()
  }
  assert.equal(f.calls.length, 1)
  assert.equal(f.state().events.length, 3)
  await app.close()
  const next = f.controller()
  t.after(() => next.disableAndClear())
  await next.enable()
  await next.foreground()
  await next.flush()
  assert.equal(f.state().events.length, 4)
  assert.equal(f.calls.length, 1, "a restart must respect the previous Retry-After")
  f.advance(61000)
  await next.flush()
  assert.equal(f.calls.length, 2)
  assert.equal(f.state().events.length, 4, "a malformed receipt cannot delete a batch")
  f.advance(61000)
  await next.flush()
  assert.deepEqual(f.calls.map(b => b.events.map(e => e.sequence)), [[1], [1,2,3,4], [1,2,3,4], [1,3,4], [1], [3,4]])
  assert.deepEqual(f.calls[0].events[0], f.calls[1].events[0])
  assert.equal(f.state().events.length, 0)
})

test("cancel a pending upload, ignore stale replies, stop on storage failure", async () => {
  const f = fixture()
  const started = Promise.withResolvers(), reply = Promise.withResolvers()
  f.respond = (_, signal) => { started.resolve(signal); return reply.promise }
  const app = f.controller()
  await app.enable()
  await app.foreground()
  const signal = await started.promise
  await app.disableAndClear()
  assert.equal(signal.aborted, true)
  reply.resolve(success(f.calls[0].events))
  await app.flush()
  assert.equal(f.saved.size, 0)
  f.storage.read = async () => { throw Error("Private") }
  await app.enable()
  await app.foreground()
  assert.deepEqual(f.issues, ["storage"])
  assert.equal(f.calls.length, 1)
})

test("bounded queue protects first open, expiry never promotes a repeat, environments are isolated", async () => {
  const f = fixture()
  const app = f.controller()
  f.respond = () => failure(429, "rate_limited")
  await app.enable()
  for (let i = 0; i < 202; i++) {
    await app.foreground()
    await app.flush()
    await app.background()
  }
  assert.equal(f.state().events.length, 200)
  assert.deepEqual(f.state().events.slice(0, 2).map(e => e.sequence), [1, 4])
  f.advance(86400001)
  f.respond = body => success(body.events)
  await app.foreground()
  await app.flush()
  assert.equal(f.calls.at(-1).events[0].sequence, 203)
  const live = f.controller({}, {environment: "live"})
  await live.enable()
  await live.foreground()
  await live.flush()
  assert.equal(f.saved.size, 2)
  assert.equal(f.calls.at(-1).events[0].initialRun, "unknown")
  await app.disableAndClear()
  await live.disableAndClear()
})

test("unavailable routes and invalid credentials pause without timer retries or fallback calls", async () => {
  for (const reply of [
    () => new Response("Not found", {status: 404}),
    () => failure(401, "invalid_api_key"),
    () => failure(403, "app_mismatch"),
    () => failure(400, "invalid_app_events", []),
  ]) {
    const f = fixture()
    f.respond = reply
    const app = f.controller()
    await app.enable()
    await app.foreground()
    await app.flush()
    f.advance(3600000)
    await app.background()
    await app.foreground()
    await app.flush()
    assert.equal(f.calls.length, 1)
    assert.deepEqual(f.issues, ["paused"])
    assert.equal(f.state().events.length, 1)
    await app.disableAndClear()
    assert.equal(f.saved.size, 0)
  }
})

test("daily limit and disabled responses pause without damaging the sequence", async () => {
  const f = fixture()
  f.respond = () => failure(429, "app_analytics_limit")
  const app = f.controller()
  await app.enable()
  await app.foreground()
  await app.flush()
  await app.background()
  await app.foreground()
  await app.flush()
  assert.equal(f.calls.length, 1)
  assert.equal(f.state().sequence, 1)
  f.advance(61000)
  f.respond = () => failure(403, "app_analytics_disabled")
  await app.background()
  await app.foreground()
  await app.flush()
  assert.equal(f.state().sequence, 2)
  assert.equal(f.state().events.length, 0)
  await app.background()
  await app.foreground()
  assert.equal(f.calls.length, 2)
  await app.disableAndClear()
})

function mobile() {
  const f = fixture()
  let visible = true, observer, attached = 0, generated = 0
  const adapter = {
    storage: f.storage,
    randomUUID: () => (++generated === 1 ? id : "d184a1c1-44c6-4fa9-b780-27c9820cc28a"),
    observe(change) {
      observer = change
      attached++
      change(visible)
      return () => { attached-- }
    },
  }
  const options = { platform: "ios", environment: "test", appKey: "pk_app_live_test", appId: f.appId, fetch: f.fetch,
    analytics: { autoTrackOpens: true, consent: "unknown", initialRun: "first_launch" } }
  return { ...f, f, adapter, options, start: () => initialize(options, adapter), attached: () => attached,
    generated: () => generated, change: value => { visible = value; observer?.(value) } }
}

test("two clients share one authorization, queue, installation and writer", async () => {
  const f = fixture(), first = f.controller(), second = f.controller()
  assert.equal(first, second)
  assert.throws(() => f.controller({storage: { ...f.storage }}), /Conflicting/)
  const other = deepLinks("pk_app_live_other", {platform: "ios", environment: "test", fetch: f.fetch})
  assert.throws(() => other.appAnalytics({appId: f.appId, storage: f.storage}), /Conflicting/)
  await Promise.all([first.enable(), second.enable(), first.foreground(), second.foreground()])
  await first.flush()
  assert.deepEqual(f.counts(), [1, 1, 1])
  await first.disableAndClear()
  await second.background()
  await second.foreground()
  await second.flush()
  assert.equal(f.saved.size, 0)
  assert.equal(f.calls.length, 1)
  await second.close()
})

test("startup, late permission, visibility, stale callbacks, fresh grant, local receipt", async () => {
  const m = mobile(), sdk = m.start(), other = m.start()
  assert.equal(sdk, other)
  await sdk.ready
  assert.equal(sdk.status.state, "awaiting_consent")
  assert.equal(m.attached(), 0)
  assert.deepEqual(m.counts(), [0, 0, 0])
  assert.throws(() => m.f.controller(), /Conflicting/)
  const states = []
  sdk.subscribe(s => states.push(s.state))
  await Promise.all([sdk.setConsent("granted"), other.setConsent("granted")])
  await sdk.flush()
  assert.equal(m.attached(), 1)
  assert.equal(m.generated(), 1)
  assert.equal(m.calls[0].events[0].initialRun, "first_launch")
  assert.deepEqual(sdk.status, {state: "accepted", lastAcceptedSequence: 1})
  assert.ok(states.includes("queued"))
  m.change(true)
  m.change(false)
  m.change(true)
  await sdk.flush()
  assert.equal(m.calls.length, 2)
  assert.equal(m.calls.at(-1).events[0].sequence, 2)
  await other.setConsent("denied")
  assert.equal(m.attached(), 0)
  m.change(false)
  m.change(true)
  await m.start().ready
  await sdk.flush()
  assert.equal(await sdk.installationIdForErasure(), null)
  assert.equal(m.saved.size, 0)
  assert.equal(m.calls.length, 2)
  assert.equal(await sdk.retry(), false)
  await sdk.setConsent("granted")
  await sdk.flush()
  assert.equal(m.calls.at(-1).events[0].initialRun, "unknown")
  assert.notEqual(m.calls[0].installationId, m.calls.at(-1).installationId)
  await sdk.close()
})

test("delete failure blocks reactivation and an old grant after restart until deletion succeeds", async () => {
  const m = mobile(), sdk = m.start()
  await sdk.setConsent("granted")
  await sdk.flush()
  const replace = m.storage.replace
  m.storage.replace = async (key, value) => {
    if (value === null) throw Error("private")
    await replace(key, value)
  }
  assert.equal(await sdk.setConsent("denied"), false)
  assert.equal(sdk.status.state, "clear_failed")
  assert.equal(await sdk.setConsent("granted"), false)
  await assert.rejects(sdk.close())
  assert.deepEqual([...m.saved.values()], ["revoked"])
  m.change(true)
  await sdk.flush()
  assert.equal(m.calls.length, 1)
  m.storage.replace = replace
  assert.equal(await sdk.setConsent("denied"), true)
  assert.equal(m.saved.size, 0)
  await sdk.close()
  const resumed = m.start()
  await resumed.setConsent("granted")
  await resumed.flush()
  assert.equal(m.generated(), 2)
  await resumed.close()
})

test("disabled and credential failures are observable, explicit recovery does not replay a rejected open", async () => {
  const m = mobile()
  m.options.analytics.consent = "granted"
  m.f.respond = () => failure(403, "app_analytics_disabled")
  const sdk = m.start()
  await sdk.ready
  await sdk.flush()
  assert.equal(sdk.status.state, "server_disabled")
  assert.equal(m.state().events.length, 0)
  m.change(false)
  m.change(true)
  await sdk.flush()
  assert.equal(m.calls.length, 1)
  m.f.respond = b => success(b.events)
  await sdk.retry()
  await sdk.flush()
  assert.deepEqual(sdk.status, {state: "accepted", lastAcceptedSequence: 2})
  m.f.respond = () => failure(401, "invalid_api_key")
  m.change(false)
  m.change(true)
  await sdk.flush()
  assert.deepEqual(sdk.status, {state: "invalid_credentials", lastAcceptedSequence: 2})
  await sdk.close()
})

test("off is inert, unknown preserves queued events and an immediate revoke wins", async () => {
  const m = mobile()
  m.options.analytics.autoTrackOpens = false
  const off = m.start()
  assert.equal(await off.setConsent("granted"), false)
  assert.equal(off.status.state, "off")
  assert.equal(m.attached(), 0)
  await off.close()
  m.options.analytics.autoTrackOpens = true
  const sdk = m.start()
  await Promise.all([sdk.setConsent("granted"), sdk.setConsent("denied")])
  assert.equal(m.generated(), 0)
  await sdk.setConsent("granted")
  await sdk.flush()
  const saved = [...m.saved.entries()]
  await sdk.setConsent("unknown")
  m.change(true)
  await sdk.flush()
  assert.deepEqual([...m.saved.entries()], saved)
  assert.equal(m.attached(), 0)
  await sdk.close()
})

test("startup withdrawal wins over changed analytics options and a broken detach", async () => {
  const m = mobile()
  const observe = m.adapter.observe
  m.adapter.observe = notify => {
    const stop = observe(notify)
    return () => { stop(); throw Error("host teardown failed") }
  }
  const sdk = m.start()
  await sdk.setConsent("granted")
  await sdk.flush()
  assert.equal(m.saved.size, 1)
  m.options.analytics = { autoTrackOpens: false, consent: "denied" }
  const other = m.start()
  assert.equal(sdk, other)
  assert.equal(await other.ready, true)
  assert.equal(sdk.status.state, "denied")
  assert.equal(m.saved.size, 0)
  m.change(true)
  await sdk.flush()
  assert.equal(m.calls.length, 1)
  await sdk.close()
})

test("startup validation and close during a failed clear preserve the recovery path", async () => {
  const m = mobile()
  m.options.analytics.consent = "invalid"
  assert.throws(m.start, /Invalid consent/)
  m.options.analytics.consent = "granted"
  const sdk = m.start()
  await sdk.ready
  await sdk.flush()
  const replace = m.storage.replace
  m.storage.replace = async (key, value) => {
    if (value === null) throw Error()
    return replace(key, value)
  }
  const pending = sdk.setConsent("denied")
  await assert.rejects(sdk.close())
  assert.equal(await pending, false)
  assert.equal(sdk.status.state, "clear_failed")
  m.storage.replace = replace
  assert.equal(await sdk.setConsent("denied"), true)
  assert.equal(m.saved.size, 0)
  await sdk.close()
})
