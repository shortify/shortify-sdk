import { Transport } from "./http.js"
import { client } from "./client.js"
import { appController, type AppAnalyticsOptions, type AppEventsRequest, type AppEventsReceipt } from "./app-analytics.js"
export type { AppAnalytics, AppAnalyticsOptions, AppAnalyticsStorage, AppEventsRequest, AppEventsReceipt,
  AppOpen, InitialRun } from "./app-analytics.js"
import type {
  Attribution, ClientOptions, DeepReference, Deferred, FirstOpen, Open, RequestOptions, ShortReference,
} from "./types.js"

export { ShortifyError } from "./http.js"
export type { Attribution, Click, ClickContext, ClientOptions, CustomerEvent, DeepReference,
  Deferred, EventOptions, EventReceipt, FirstOpen, Open, RequestOptions, ResolvedLink, Result, ShortReference } from "./types.js"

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

export function deepLinks(appKey: string, options: NativeOptions) {
  const http = native("app", appKey, options)
  const path = "client/deep-links"
  const api = client<DeepReference>(http, path)
  const recordAppEvents = (batch: AppEventsRequest, opts?: RequestOptions) =>
    http.send<AppEventsReceipt>("POST", path + "/app-events", opts, batch, undefined, 202)
  const controllers = new Map<string, ReturnType<typeof appController>>()
  return {
    ...api,
    recordAppEvents,
    appAnalytics(options: AppAnalyticsOptions) {
      const scope = http.appNamespace(options.appId)
      const analytics = controllers.get(scope.key) ?? appController(options, scope, recordAppEvents)
      controllers.set(scope.key, analytics)
      return analytics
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
