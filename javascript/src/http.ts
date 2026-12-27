import type { ClientOptions, CreateOptions, CustomerEvent, EventReceipt, Page, RequestOptions, Result } from "./types.js"

export class ShortifyError extends Error {
  constructor(
    public readonly code: string,
    message: string,
    public readonly status = 0,
    public readonly requestId?: string,
    public readonly retryAfter?: number,
    public readonly details?: unknown,
  ) {
    super(message)
    this.name = "ShortifyError"
  }
}

export function resourceId(id: string) {
  if (!/^[A-Za-z0-9_-]+$/.test(id) || typeof id !== "string") throw new TypeError("Invalid resource ID")
  return id
}

type Scope = "server" | "short" | "app"
type Platform = "browser" | "android" | "ios"
const prefixes = {
  server: /^(?:sk_live_|sk_web_)[!-~]+$/,
  short: /^(?:pk_live_|sk_mobile_)[!-~]+$/,
  app: /^(?:pk_app_live_|sk_app_|sk_deep_)[!-~]+$/,
}

export class Transport {
  #key: string
  #origin: string
  #timeout: number
  #fetch: typeof globalThis.fetch
  #metadata: Record<string, string>

  constructor(scope: Scope, key: string, options: ClientOptions, platform?: Platform) {
    if (typeof key !== "string" || !prefixes[scope].test(key)) {
      throw new TypeError("Expected a Shortify " + scope + " key")
    }
    const url = new URL(options.baseUrl ?? "https://api.shortify.com")
    const local = ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname)
    if (!(url.protocol === "https:" || (local && url.protocol === "http:")) ||
        url.username || url.password || url.pathname !== "/" || url.search || url.hash) {
      throw new TypeError("baseUrl must be an HTTPS origin (HTTP is allowed for loopback tests)")
    }
    this.#origin = url.origin
    this.#key = key
    this.#timeout = options.timeoutMs ?? 10000
    if (!Number.isInteger(this.#timeout) || this.#timeout <= 0 || this.#timeout > 2147483647) {
      throw new TypeError("Invalid timeoutMs")
    }
    this.#fetch = options.fetch ?? globalThis.fetch.bind(globalThis)
    this.#metadata = { "x-shortify-sdk-name": "shortify-js", "x-shortify-sdk-version": "0.2.0" }
    if (platform) {
      if (options.environment != null && !/^[!-~]+$/.test(options.environment)) {
        throw new TypeError("Invalid environment")
      }
      this.#metadata["x-shortify-platform"] = platform
      this.#metadata["x-shortify-environment"] = options.environment ?? "live"
    }
  }

  appNamespace(appId: string) {
    const platform = this.#metadata["x-shortify-platform"]
    const environment = this.#metadata["x-shortify-environment"]
    if (resourceId(appId).length > 128 || !platform || (environment !== "test" && environment !== "live")) {
      throw new TypeError("Expected a mobile app ID and live or test environment")
    }
    return { key: "shortify.opens.v1:" + [this.#origin, appId, platform, environment].map(encodeURIComponent).join(":"),
      test: environment === "test" }
  }

  async send<T>(method: string, path: string, options: CreateOptions = {}, body?: object, query?: object, expectedStatus?: number): Promise<Result<T>> {
    const url = new URL(this.#origin + "/v1/" + path)
    for (const [name, value] of Object.entries(query ?? {})) {
      if (value != null) url.searchParams.set(name, String(value))
    }
    const headers: Record<string, string> = { ...this.#metadata, "api-key": this.#key, accept: "application/json" }
    if (options.requestId) headers["x-request-id"] = options.requestId
    if (options.idempotencyKey !== undefined) {
      const key = options.idempotencyKey
      if (!/^[!-~]{1,255}$/.test(key)) throw new TypeError("Invalid idempotency key")
      headers["idempotency-key"] = key
    }
    const controller = new AbortController()
    const init: RequestInit = { method, headers, redirect: "error", credentials: "omit", signal: controller.signal }
    if (body !== undefined) {
      headers["content-type"] = "application/json"
      init.body = JSON.stringify(body)
    }
    if (options.signal?.aborted) throw new ShortifyError("cancelled", "Request cancelled")
    const cancel = () => controller.abort()
    options.signal?.addEventListener("abort", cancel, { once: true })
    const timer = setTimeout(cancel, this.#timeout)
    try {
      const response = await this.#fetch(url.toString(), init)
      const id = response.headers.get("x-request-id") ?? undefined
      const delay = response.headers.get("retry-after")
      const retry = delay && /^\d+$/.test(delay) ? Number(delay) : undefined
      const malformed = () => new ShortifyError("invalid_response", "Invalid Shortify response", response.status, id, retry)
      const text = await response.text()
      let envelope
      try { envelope = JSON.parse(text) } catch { throw malformed() }
      if (typeof envelope?.success !== "boolean") throw malformed()
      const requestId = typeof envelope.requestId === "string" ? envelope.requestId : id
      if (!response.ok || !envelope.success) {
        const error = envelope.error
        if (typeof error?.code !== "string" || typeof error.message !== "string") throw malformed()
        throw new ShortifyError(error.code, error.message, response.status, requestId, retry, error.details)
      }
      if (!requestId || envelope.data == null || typeof envelope.data !== "object") throw malformed()
      if (expectedStatus && response.status !== expectedStatus) throw malformed()
      return { ...envelope, requestId }
    } catch (error) {
      if (error instanceof ShortifyError) throw error
      if (options.signal?.aborted) throw new ShortifyError("cancelled", "Request cancelled")
      if (controller.signal.aborted) throw new ShortifyError("timeout", "Shortify request timed out")
      throw new ShortifyError("transport_error", "Shortify request failed")
    } finally {
      clearTimeout(timer)
      options.signal?.removeEventListener("abort", cancel)
    }
  }

  async page<T>(path: string, query?: object, options?: RequestOptions): Promise<Page<T>> {
    const page = await this.send<T[]>("GET", path, options, undefined, query) as Page<T>
    if (!Array.isArray(page.data) || typeof page.pagination?.hasMore !== "boolean" ||
        (page.pagination.hasMore && !page.pagination.nextCursor)) {
      throw new ShortifyError("invalid_response", "Missing pagination", 200, page.requestId)
    }
    return page
  }

  publish(path: string, events: readonly CustomerEvent[], options?: RequestOptions) {
    if (!Array.isArray(events) || !events.length || events.length > 50) {
      throw new RangeError("Send 1 to 50 events at a time")
    }
    return this.send<EventReceipt>("POST", path, options, { events })
  }
}
