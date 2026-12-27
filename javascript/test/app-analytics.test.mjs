import { test } from "node:test"
import assert from "node:assert/strict"
import { deepLinks } from "@shortify/sdk/native"

const id = "d184a1c1-44c6-4fa9-b780-27c9820cc28f"
const success = events => Response.json({success: true, requestId: "local",
  data: {accepted: events.map(({sequence}) => ({sequence, status: "queued"}))}}, {status: 202})
const failure = (status, code, indexes) => Response.json({success: false, requestId: "local",
  error: {code, message: "Synthetic", details: {indexes}}}, {status, headers: {"Retry-After": "60"}})

function fixture() {
  const calls = [], issues = [], saved = new Map()
  let generated = 0, reads = 0, now = Date.now()
  const storage = {
    async read(key) { reads++; return saved.get(key) ?? null },
    async replace(key, value) { if (value == null) saved.delete(key); else saved.set(key, value) }
  }
  const f = {
    calls, issues, saved, storage, advance(ms) { now += ms },
    state() { return JSON.parse([...saved.values()][0]) },
    counts: () => [reads, generated, calls.length],
    respond: body => success(body.events),
    controller(options = {}, overrides = {}) {
      const links = deepLinks("pk_app_live_test", { platform: "ios", environment: "test", ...overrides,
        fetch: async (url, init) => {
          const body = JSON.parse(init.body)
          calls.push(body)
          return f.respond(body, init.signal)
        } })
      const config = { appId: "demo", storage, randomUUID() { generated++; return id }, now: () => now,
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
