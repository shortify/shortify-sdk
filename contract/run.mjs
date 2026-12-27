// node contract/run.mjs server|mobile|all <test command> [arguments...]
// Every SDK exercises its actual HTTP stack with synthetic credentials only.
import assert from "node:assert/strict"
import { spawn } from "node:child_process"
import { once } from "node:events"
import { createServer } from "node:http"
import { checkContract, operations } from "./spec.mjs"

checkContract()
const [suite, command, ...args] = process.argv.slice(2)
assert.ok(["server", "mobile", "all", "browser"].includes(suite) && command, "Specify suite and test command")
const expected = operations.filter(op => suite === "all" || (suite === "server" ? op.scope === "ServerApiKey" :
    suite === "browser" ? op.scope === "ShortLinkClientKey" : op.scope !== "ServerApiKey"))
const seen = new Set()
const failures = []
const credentials = { ServerApiKey: "sk_live_test", ShortLinkClientKey: "pk_live_test", AppApiKey: "pk_app_live_test" }
const cursor = "next+page/2=="
const now = "2026-09-14T12:00:00.000Z"
const domain = { id: "dom_1", domain: "go.example.com", verified: true, archived: false, primary: true,
    createdAt: now, updatedAt: now, routingProvider: "caddy", dnsStatus: "verified", tlsStatus: "active",
    certificateExpiresAt: null, lastCheckedAt: null, provisioningError: null, placeholder: null, expiredUrl: null, notFoundUrl: null }
const summary = { humanClicks: 8, uniqueVisitors: 6, botClicks: 1, totalClicks: 9, lastActivityAt: now,
    launchViewImpressions: 4, launchViewAutoOpenAttempts: 0, launchViewPrimaryClicks: 0, launchViewSecondaryClicks: 0 }
const analytics = { summary, timeseries: [], customerEvents: [], recentEvents: [], deviceBreakdown: [], browserBreakdown: [],
    osBreakdown: [], geoBreakdown: [], geoCountryBreakdown: [], geoRegionBreakdown: [], geoCityBreakdown: [],
    geoCountryCityBreakdown: [], referrerBreakdown: [], campaignBreakdown: [], destinationBreakdown: [],
    launchViewMetrics: { impressions: 4, autoOpenAttempts: 0, primaryClicks: 0, secondaryClicks: 0 } }

function responseFor(op, params, body, headers) {
    const deep = op.path.includes("deep-links")
    const id = deep ? "deep_1" : "link_1"
    const reference = { linkId: id, domain: domain.domain, shortLink: "https://go.example.com/offer", key: "offer",
        url: "https://example.com/item", deepLinkAppId: deep ? "app_1" : null, linkType: deep ? "DEEPLINK" : "SHORTLINK",
        objects: { sku: "A1", nested: [0, null, false, "東京"] } }
    const { linkId, ...fields } = reference
    const link = { ...fields, id: linkId, title: "Tea", createdAt: now, updatedAt: now, clicks: 8, botClicks: 1,
        tags: [], tracking: null, socialPreview: null, archived: false, passwordProtected: false, expiresAt: null,
        expiredUrl: null, desktopOverrideUrl: null, androidOverrideUrl: null, iosOverrideUrl: null, comments: null,
        lastClicked: now, lastBotClickedAt: null }
    switch (op.operationId) {
        case "listLinks":
            assert.equal(params.get("search"), "A + B/東京")
            assert.equal(params.get("archived"), "false")
            assert.equal(params.get("limit"), "2")
            if (params.has("cursor")) {
                assert.equal(params.get("cursor"), cursor)
                seen.add("cursor")
                return []
            }
            return [link, { ...link, id: "link_2", objects: null, lastClicked: null }]
        case "listDeepLinks": return [link]
        case "getLink":
        case "getDeepLink": return link
        case "createLink":
            assert.equal(headers["idempotency-key"], "create-1")
            assert.equal(body.url, link.url)
            assert.equal(body.domain, link.domain)
            return link
        case "createDeepLink":
            assert.equal(headers["idempotency-key"], "create-2")
            assert.equal(body.appId, "app_1")
            assert.equal(body.key, "offer")
            assert.equal(body.objects.sku, "A1")
            return link
        case "updateLink":
        case "updateDeepLink":
            assert.equal(body.comments, null, "Preserve explicit nulls on PATCH")
            return link
        case "deleteLink":
        case "deleteDeepLink": return { id, deleted: true, alreadyDeleted: false }
        case "listDomains": return [domain]
        case "getDomain": return domain
        case "getLinkAnalytics":
            assert.equal(params.get("range"), "30d")
            assert.equal(params.get("traffic"), "bots")
            return analytics
        case "getAppAnalytics": return { ...analytics, topLinks: [] }
        case "listAnalyticsEvents":
            assert.equal(params.get("eventType"), "customer_event")
            return [{ eventId: "evt_1", linkId: "link_1", eventType: "customer_event", occurredAt: now, isBot: false,
                linkType: "SHORTLINK", projectId: "ws_1", domain: domain.domain, linkKey: "offer", deepLinkAppId: "",
                country: "US", region: "unknown", city: "unknown", responseKind: "client_event", platform: "other",
                sdkEventName: "purchase", sdkEventId: "sale-1", sessionId: "", clickId: "", attributionId: "",
                installId: "", externalUserHash: "", customerEventProperties: { amount: "12.5" } }]
        case "publishEvents":
        case "publishShortLinkEvents":
        case "publishDeepLinkEvents": {
            const [event] = body.events
            assert.equal(event.name, "purchase")
            assert.ok(event.linkId === id || event.clickId === "click_1" || event.attributionId === "attr_1")
            assert.equal(event.eventId, "sale-1")
            assert.equal(event.properties.amount, 12.5)
            assert.equal(event.properties.trial, false)
            return { accepted: body.events.map(({ eventId }, i) => ({ eventId, status: i ? "duplicate" : "queued" })) }
        }
        case "resolveDeepLink":
        case "resolveShortLink": {
            assert.equal(body.shortLink, reference.shortLink)
            return { link: reference }
        }
        case "clickDeepLink":
        case "clickShortLink":
            assert.ok(body.linkId === id || body.shortLink === reference.shortLink)
            return { clickId: "click_1", attributionId: "attr_1", eligible: deep, sessionId: "session_1",
                expiresAt: now, installId: null, deferredDeepLink: deep ? reference : null }
        case "getDeferredDeepLink":
            assert.ok(body.attributionId || body.installReferrer || body.clickId)
            return { matched: false, deferredDeepLink: null }
        case "recordAppEvents": {
            assert.deepEqual(Object.keys(body).sort(), ["appId", "events", "installationId", "schemaVersion"])
            assert.equal(body.schemaVersion, 1)
            assert.equal(body.appId, "app_1")
            assert.match(body.installationId, /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i)
            assert.ok(body.events.length && body.events.length <= 50)
            for (const event of body.events) {
                assert.equal(event.type, "app_open")
                assert.ok(Number.isInteger(event.sequence) && event.sequence > 0)
                assert.equal(new Date(event.occurredAt).toISOString(), event.occurredAt)
                if (event.sequence === 1) assert.ok(["first_launch", "existing", "unknown"].includes(event.initialRun))
                else assert.ok(!("initialRun" in event))
                for (const field of Object.keys(event)) {
                    assert.ok(["type", "sequence", "occurredAt", "initialRun", "appVersion", "osMajor"].includes(field))
                    assert.notEqual(event[field], null)
                }
            }
            return { accepted: body.events.map(({ sequence }) => ({ sequence, status: "queued" })) }
        }
        case "recordFirstOpen":
            assert.equal(body.attributionId, "attr_1")
            return { openId: "open_1", matched: true, deferredDeepLink: reference }
        default: throw new Error("Add a fixture for " + op.operationId)
    }
}

const server = createServer(async (req, res) => {
    try {
        const { pathname, searchParams } = new URL(req.url, "http://localhost")
        const op = expected.find(item => item.method === req.method && item.pattern.test(pathname))
        assert.ok(op, "Unexpected request or followed redirect: " + req.method + " " + pathname)
        const headers = req.headers
        assert.ok(credentials[op.scope] === headers["api-key"], "Incorrect api-key scope")
        assert.ok(headers["x-shortify-sdk-name"])
        assert.equal(headers["x-shortify-sdk-version"], "0.1.0")
        if (op.scope !== "ServerApiKey") {
            const platforms = op.scope === "AppApiKey" ? ["ios", "android"] : ["ios", "android", "browser"]
            assert.ok(platforms.includes(headers["x-shortify-platform"]))
            assert.equal(headers["x-shortify-environment"], "test")
        }
        let raw = ""
        req.setEncoding("utf8")
        for await (const part of req) raw += part
        assert.equal(Boolean(raw), Boolean(op.requestBody))
        if (raw) assert.match(headers["content-type"], /^application\/json/i)
        const body = raw ? JSON.parse(raw) : {}
        const requestId = "req_1"
        res.setHeader("X-Request-Id", requestId)
        res.setHeader("Content-Type", "application/json")
        const testId = body.linkId || pathname.split("/").at(-1)
        if (["limited", "redirect", "broken", "slow"].includes(testId)) {
            if (testId === "slow") return setTimeout(() => res.end("{}"), 500)
            seen.add(testId)
            if (testId === "redirect") {
                res.writeHead(307, { Location: "/must-never-follow" })
                return res.end()
            }
            if (testId === "broken") return res.end("<html>Bad gateway</html>")
            res.writeHead(429, { "Retry-After": "7" })
            return res.end(JSON.stringify({ success: false, error: { code: "rate_limited", message: "Wait", details: { retry: true } }, requestId }))
        }
        const concrete = op.path.replace("{linkId}", op.path.includes("/deep-links/") ? "deep_1" : "link_1")
            .replace("{domainId}", "dom_1").replace("{appId}", "app_1")
        assert.equal(pathname, concrete)
        const data = responseFor(op, searchParams, body, headers)
        const nextCursor = op.operationId === "listLinks" && data.length ? cursor : null
        const pagination = Array.isArray(data) ?
            { limit: Number(searchParams.get("limit") || 25), hasMore: !!nextCursor, nextCursor } : undefined
        seen.add(op.operationId)
        res.writeHead(op.status)
        res.end(JSON.stringify({ success: true, data, pagination, requestId, futureField: true }))
    } catch (error) {
        failures.push(error)
        res.writeHead(500)
        res.end()
    }
})

server.listen(0, "127.0.0.1")
await once(server, "listening")
const url = "http://127.0.0.1:" + server.address().port
try {
    const child = spawn(command, args, { stdio: "inherit", env: { ...process.env, SHORTIFY_MOCK_URL: url } })
    const [code] = await once(child, "exit")
    if (failures.length) throw new AggregateError(failures, "SDK contract violations")
    assert.equal(code, 0, "SDK test process failed")
    const required = [...expected.map(op => op.operationId), "limited", "broken", "redirect"]
    if (expected.some(op => op.operationId === "listLinks")) required.push("cursor")
    assert.deepEqual(required.filter(id => !seen.has(id)), [], "Missing SDK contract coverage")
    console.log(suite + " passed (" + expected.length + " operations plus failure cases)")
} finally {
    server.close()
    server.closeAllConnections()
}
