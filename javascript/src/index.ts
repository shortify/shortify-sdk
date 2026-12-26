import { Transport, resourceId, ShortifyError } from "./http.js"
import type {
  Analytics, AnalyticsQuery, AppAnalytics, CreateDeepLink, CreateLink, CreateOptions, CustomerEvent,
  DeleteResult, Domain, DomainQuery, EventOptions, ExportQuery, Link, LinkPatch, LinkQuery, Options,
  Page, PageQuery, RawEvent, RequestOptions,
} from "./types.js"

export * from "./types.js"
export { ShortifyError }

async function* iterate<T, Q extends PageQuery>(list: (query: Q) => Promise<Page<T>>, query: Q) {
  const seen = new Set<string>()
  if (query.cursor) seen.add(query.cursor)
  for (;;) {
    const { data, pagination, requestId } = await list(query)
    yield* data
    if (!pagination.hasMore) return
    const next = pagination.nextCursor
    if (!next || seen.has(next)) throw new ShortifyError("invalid_response", "Invalid next cursor", 200, requestId)
    seen.add(next)
    query = { ...query, cursor: next }
  }
}

function links<T>(http: Transport, path: string) {
  return {
    create: (input: T & object, options?: CreateOptions) => http.send<Link>("POST", path, options, input),
    get: (id: string, options?: RequestOptions) => http.send<Link>("GET", path + "/" + resourceId(id), options),
    list: (query?: LinkQuery, options?: RequestOptions) => http.page<Link>(path, query, options),
    all: (query: LinkQuery = {}, options?: RequestOptions) => iterate(q => http.page<Link>(path, q, options), query),
    update: (id: string, patch: LinkPatch, options?: RequestOptions) =>
      http.send<Link>("PATCH", path + "/" + resourceId(id), options, patch),
    /** Permanently deletes the link. */
    delete: (id: string, options?: RequestOptions) => http.send<DeleteResult>("DELETE", path + "/" + resourceId(id), options),
  }
}

/** Trusted backend only. Use @shortify/sdk/browser or @shortify/sdk/native on clients. */
export class Shortify {
  readonly links
  readonly deepLinks
  readonly domains
  readonly analytics
  readonly events

  constructor(serverKey: string, options: Options = {}) {
    if (typeof window !== "undefined" || (typeof navigator !== "undefined" && navigator.product === "ReactNative")) {
      throw new Error("Server API keys cannot be used in client apps")
    }
    const http = new Transport("server", serverKey, options)
    this.links = links<CreateLink>(http, "links")
    this.deepLinks = links<CreateDeepLink>(http, "deep-links")
    this.domains = {
      list: (query?: DomainQuery, opts?: RequestOptions) => http.page<Domain>("domains", query, opts),
      all: (query: DomainQuery = {}, opts?: RequestOptions) => iterate(q => http.page<Domain>("domains", q, opts), query),
      get: (id: string, opts?: RequestOptions) => http.send<Domain>("GET", "domains/" + resourceId(id), opts),
    }
    this.analytics = {
      link: (id: string, query?: AnalyticsQuery, opts?: RequestOptions) =>
        http.send<Analytics>("GET", "analytics/links/" + resourceId(id), opts, undefined, query),
      app: (id: string, query?: AnalyticsQuery, opts?: RequestOptions) =>
        http.send<AppAnalytics>("GET", "analytics/deep-link-apps/" + resourceId(id), opts, undefined, query),
      events: (query?: ExportQuery, opts?: RequestOptions) => http.page<RawEvent>("analytics/events", query, opts),
      allEvents: (query: ExportQuery = {}, opts?: RequestOptions) =>
        iterate(q => http.page<RawEvent>("analytics/events", q, opts), query),
    }
    this.events = {
      publish: (events: readonly CustomerEvent[], opts?: RequestOptions) => http.publish("events", events, opts),
      track: (name: string, event: EventOptions, opts?: RequestOptions) => http.publish("events", [{ ...event, name }], opts),
    }
  }
}
