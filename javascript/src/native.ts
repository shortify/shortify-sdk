import { Transport } from "./http.js"
import { client } from "./client.js"
import { appController, type AppAnalyticsOptions, type AppEventsRequest, type AppEventsReceipt } from "./app-analytics.js"
export type { AppAnalytics, AppAnalyticsOptions, AppAnalyticsStorage, AppEventsRequest, AppEventsReceipt,
  AppOpen, InitialRun, Consent, AnalyticsState, AnalyticsStatus } from "./app-analytics.js"
import type {
  Attribution, ClientOptions, DeepReference, Deferred, FirstOpen, Open, RequestOptions, ShortReference,
} from "./types.js"

export { ShortifyError } from "./http.js"
export type { Attribution, Click, ClickContext, ClientOptions, CustomerEvent, DeepReference,
  Deferred, EventOptions, EventReceipt, FirstOpen, Open, RequestOptions, ResolvedLink, Result, ShortReference } from "./types.js"

import type { AppAnalytics, AnalyticsStatus, Consent, InitialRun } from "./app-analytics.js"

type NativeOptions = ClientOptions & { platform: "android" | "ios" }

function native(scope: "short" | "app", key: string, options: NativeOptions) {
  if (typeof document !== "undefined" || !["android", "ios"].includes(options.platform)) {
    throw new TypeError("Native clients require an Android or iOS runtime")
  }
  return new Transport(scope, key, options, options.platform)
}

export function shortLinks(clientKey: string, options: NativeOptions) {
  return client<ShortReference>(native("short", clientKey, options), "client/short-links")
}

// Share ownership across consumers of both the ESM and CJS entry points.
interface Owner {
  compatible(key: string, options: NativeOptions, storage: AppAnalyticsOptions["storage"]): boolean
  analytics: AppAnalytics
  automatic?: MobileSDK
  startup?: AnalyticsOptions
  observe?: NativeAdapter["observe"]
  deny?: () => void
}
const ownersKey = Symbol.for("com.shortify.mobile.owners.v1")
const runtime = globalThis as typeof globalThis & { [ownersKey]?: Map<string, Owner> }
const owners = runtime[ownersKey] ??= new Map<string, Owner>()

function claim(appKey: string, client: NativeOptions, config: AppAnalyticsOptions, http: Transport,
  send: Parameters<typeof appController>[2], automatic: boolean) {
  const scope = http.appNamespace(config.appId)
  const previous = owners.get(scope.key)
  if (previous) {
    if (!!previous.automatic !== automatic || !previous.compatible(appKey, client, config.storage)) {
      throw Error("Conflicting app analytics configuration. Use one key, storage and lifecycle mode per app.")
    }
    return previous
  }
  const storage = config.storage
  const owner: Owner = {
    compatible: (key, other, store) => key === appKey && store === storage &&
      (other.timeoutMs ?? 10000) === (client.timeoutMs ?? 10000) && other.fetch === client.fetch,
    analytics: appController(config, scope, send, () => owners.delete(scope.key)),
  }
  owners.set(scope.key, owner)
  return owner
}

export function deepLinks(appKey: string, options: NativeOptions) {
  const http = native("app", appKey, options)
  const path = "client/deep-links"
  const api = client<DeepReference>(http, path)
  const recordAppEvents = (batch: AppEventsRequest, opts?: RequestOptions) =>
    http.send<AppEventsReceipt>("POST", path + "/app-events", opts, batch, undefined, 202)
  return {
    ...api,
    recordAppEvents,
    appAnalytics(config: AppAnalyticsOptions) {
      return claim(appKey, options, config, http, recordAppEvents, false).analytics
    },
    /** Resolve only HTTPS links on an exact trusted host. Discard query and fragment. */
    handleLink: (incoming: string, host: string, opts?: RequestOptions) => {
      let url: URL
      try { url = new URL(incoming) } catch { return null }
      if (url.protocol !== "https:" || url.host !== host.toLowerCase() || url.username || url.password ||
          url.port || incoming.includes("\\")) return null
      return api.resolve("https://" + url.host + url.pathname, opts)
    },
    deferred: (context: Attribution, opts?: RequestOptions) => http.send<Deferred>("POST", path + "/deferred", opts, context),
    firstOpen: (context: FirstOpen, opts?: RequestOptions) => http.send<Open>("POST", path + "/first-open", opts, context),
  }
}

export interface AnalyticsOptions {
  autoTrackOpens: boolean
  consent?: Consent
  initialRun?: InitialRun
}
export interface MobileSDK {
  readonly links: ReturnType<typeof deepLinks>
  readonly ready: Promise<boolean>
  readonly status: AnalyticsStatus
  subscribe(listener: (status: AnalyticsStatus) => void): () => void
  setConsent(consent: Consent, initialRun?: InitialRun): Promise<boolean>
  retry(): Promise<boolean>
  flush(): Promise<void>
  installationIdForErasure(): Promise<string | null>
  close(): Promise<void>
}

/** Framework adapters supply private storage and aggregate visibility. */
export interface NativeAdapter extends Omit<AppAnalyticsOptions, "appId"> {
  observe(changed: (visible: boolean) => void): () => void
}
export type InitializeOptions = NativeOptions & {
  appId: string
  appKey: string
  analytics?: AnalyticsOptions
}

/** App-scoped startup. Do not also call foreground/background in automatic mode. */
export function initialize(options: InitializeOptions, adapter: NativeAdapter): MobileSDK {
  const { appKey, appId, analytics = { autoTrackOpens: false } } = options
  const enabled = analytics.autoTrackOpens === true
  const initialRun = analytics.initialRun ?? "unknown"
  const consent = analytics.consent ?? "unknown"
  if (consent !== "unknown" && consent !== "denied" && consent !== "granted") throw TypeError("Invalid consent")
  if (consent !== "denied" && !["first_launch", "existing", "unknown"].includes(initialRun)) {
    throw TypeError("Invalid initialRun")
  }
  const links = deepLinks(appKey, options)
  const owner = claim(appKey, options, { ...adapter, appId }, native("app", appKey, options),
    links.recordAppEvents, true)
  if (owner.automatic) {
    const startup = owner.startup!
    // A saved withdrawal takes precedence over stale tracking options.
    if (consent === "denied") {
      owner.deny!()
      return owner.automatic
    }
    if (startup.autoTrackOpens !== enabled || startup.initialRun !== initialRun ||
        startup.consent !== consent || owner.observe !== adapter.observe) {
      throw Error("Conflicting analytics startup. Change permission with setConsent().")
    }
    return owner.automatic
  }
  const app = owner.analytics
  let run = initialRun
  let decision: Consent = "unknown"
  let detach: (() => void) | undefined
  let epoch = 0, closed = false
  function stopObserving() {
    const stop = detach
    detach = undefined
    // A faulty host observer must never prevent deletion. Stale callbacks
    // are already invalidated by the epoch check.
    try { stop?.() } catch { /* invalidated */ }
  }
  async function setConsent(next: Consent, history = run): Promise<boolean> {
    if (closed) return false
    if (next !== "granted" && next !== "unknown" && next !== "denied") throw TypeError("Invalid consent")
    if (next !== "granted") {
      decision = next
      epoch++
      stopObserving()
      if (next === "denied") {
        run = "unknown"
        try { await app.disableAndClear() } catch { return false }
      } else if (enabled) await app.suspend()
      return app.status.state !== "clear_failed"
    }
    if (!enabled || app.status.state === "clear_failed") return false
    if (!["first_launch", "existing", "unknown"].includes(history)) throw TypeError("Invalid initialRun")
    if (decision === "granted" && run !== history) throw Error("Conflicting initialRun for this grant")
    decision = next
    run = history
    const token = epoch
    await app.enable(run)
    if (token !== epoch || closed || (app.status as AnalyticsStatus).state === "clear_failed") return false
    if (!detach) {
      try {
        detach = adapter.observe(visible => {
          if (token === epoch && !closed) void (visible ? app.foreground() : app.background())
        })
      } catch {
        epoch++
        await app.suspend()
        try { adapter.onIssue?.("configuration") } catch { /* host callback */ }
        return false
      }
    }
    return true
  }
  let ready: Promise<boolean>
  const sdk: MobileSDK = {
    links,
    get status() { return app.status },
    get ready() { return ready },
    subscribe: app.subscribe,
    setConsent,
    async retry() {
      if (decision !== "granted" || !await setConsent("granted")) return false
      await app.flush()
      return true
    },
    flush: app.flush,
    installationIdForErasure: app.installationIdForErasure,
    async close() {
      if (app.status.state === "clear_failed") throw Error("Retry clearing before closing app analytics")
      closed = true
      epoch++
      stopObserving()
      try { await app.close() } catch (error) {
        // The queue may still be clearing. Keep the owner usable for a retry.
        closed = false
        throw error
      }
    },
  }
  owner.automatic = sdk
  owner.observe = adapter.observe
  owner.deny = () => { ready = setConsent("denied") }
  owner.startup = { autoTrackOpens: enabled, initialRun, consent }
  ready = setConsent(consent)
  return sdk
}
