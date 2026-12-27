import { ShortifyError } from "./http.js"
import type { RequestOptions, Result } from "./types.js"

export type InitialRun = "first_launch" | "existing" | "unknown"
export interface AppOpen {
  type: "app_open"
  sequence: number
  occurredAt: string
  initialRun?: InitialRun
  appVersion?: string
  osMajor?: number
}
export interface AppEventsRequest {
  schemaVersion: 1
  appId: string
  installationId: string
  events: readonly AppOpen[]
}
export interface AppEventsReceipt {
  accepted: { sequence: number; status: "queued" | "duplicate" }[]
}
/** Use app-private, non-backed-up storage. Reject failed reads. Null means absent. */
export interface AppAnalyticsStorage {
  read(key: string): Promise<string | null>
  /** Atomically replace the entire value. Null removes it. */
  replace(key: string, value: string | null): Promise<void>
}
export interface AppAnalyticsOptions {
  appId: string
  storage: AppAnalyticsStorage
  /** A cryptographically secure UUID v4 generator provided by the native host. */
  randomUUID: () => string | Promise<string>
  appVersion?: string
  osMajor?: number
  now?: () => number
  onIssue?: (issue: "storage" | "dropped" | "paused" | "configuration") => void
}
export type Consent = "unknown" | "granted" | "denied"
export type AnalyticsState = "off" | "awaiting_consent" | "denied" | "waiting_for_foreground" |
  "queued" | "accepted" | "retrying" | "limited" | "server_disabled" | "invalid_credentials" |
  "paused" | "storage_error" | "clear_failed"

export interface AnalyticsStatus {
  readonly state: AnalyticsState
  /** Last validated receipt this process. Never an installation ID. */
  readonly lastAcceptedSequence: number | null
}
export interface AppAnalytics {
  readonly status: AnalyticsStatus
  subscribe(listener: (status: AnalyticsStatus) => void): () => void
  /** Pause without deleting a pending authorized queue. */
  suspend(): Promise<void>
  /** End the owner after all app users have finished. Preserves the queue. */
  close(): Promise<void>
  enable(initialRun?: InitialRun): Promise<void>
  foreground(): Promise<void>
  background(): Promise<void>
  /** On connectivity recovery. Respects server backoff, with at most one request in flight. */
  flush(): Promise<void>
  /** For a user-requested erasure before clearing. Never loads or creates an ID. */
  installationIdForErasure(): Promise<string | null>
  disableAndClear(): Promise<void>
}

interface State {
  id: string
  sequence: number
  until: number
  // Upload backoff survives process death. Unlike the daily cap, it never suppresses recording.
  retryAt?: number
  events: AppOpen[]
}
const uuid = /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i
const version = /^[A-Za-z0-9._+-]{1,32}$/
const validOS = (n: number) => Number.isInteger(n) && n > 0 && n <= 999
const validSequence = (n: number) => Number.isInteger(n) && n > 0 && n <= 2147483647
const initial = ["first_launch", "existing", "unknown"]
function decode(raw: string): State {
  if (raw.length > 131072) throw Error()
  const data = JSON.parse(raw) as State
  if (typeof data.id !== "string" || !uuid.test(data.id) || !validSequence(data.sequence) ||
      !Number.isSafeInteger(data.until) || !Number.isSafeInteger(data.retryAt ?? 0) ||
      !Array.isArray(data.events) || data.events.length > 200) throw Error()
  let previous = 0
  for (const event of data.events) {
    if (!validSequence(event.sequence) || event.sequence <= previous || event.sequence > data.sequence ||
        event.type !== "app_open" || new Date(event.occurredAt).toISOString() !== event.occurredAt ||
        (event.sequence === 1 ? !initial.includes(event.initialRun ?? "") : event.initialRun !== undefined) ||
        (event.appVersion !== undefined && (typeof event.appVersion !== "string" || !version.test(event.appVersion))) ||
        (event.osMajor !== undefined && !validOS(event.osMajor)) ||
        Object.keys(event).some(k => !["type", "sequence", "occurredAt", "initialRun", "appVersion", "osMajor"].includes(k))) throw Error()
    previous = event.sequence
  }
  return data
}

export function appController(
  options: AppAnalyticsOptions,
  { key, test }: { key: string; test: boolean },
  send: (body: AppEventsRequest, opts?: RequestOptions) => Promise<Result<AppEventsReceipt>>,
  release: () => void = () => {},
): AppAnalytics {
  const { appId, appVersion, osMajor, storage, randomUUID, now = Date.now } = options
  const ttl = (test ? 1 : 7) * 86400000
  let state: State | undefined
  let enabled = false, visible = false, generation = 0
  let closed = false, mustClear = false
  let status: AnalyticsStatus = Object.freeze({ state: "off", lastAcceptedSequence: null })
  const listeners = new Set<(status: AnalyticsStatus) => void>()
  function notify(listener: (status: AnalyticsStatus) => void) {
    try { listener(status) } catch { /* a diagnostic must never disrupt collection */ }
  }
  function report(state: AnalyticsState, lastAcceptedSequence = status.lastAcceptedSequence) {
    status = Object.freeze({ state, lastAcceptedSequence })
    listeners.forEach(notify)
  }
  let launch: InitialRun = "unknown"
  let max = 50, failures = 0
  let timer: ReturnType<typeof setTimeout> | undefined
  let request: AbortController | undefined
  let writes = Promise.resolve()
  let draining: Promise<void> | undefined

  function issue(kind: "storage" | "dropped" | "paused" | "configuration") {
    try { options.onIssue?.(kind) } catch { /* never disrupt the host */ }
  }
  function pause() {
    enabled = false
    clearTimeout(timer)
    request?.abort()
    request = undefined
    draining = undefined
    failures = 0
    max = 50
    state = undefined
    generation++
  }
  function serial(action: () => Promise<void>) {
    const token = generation
    writes = writes.then(async () => {
      if (closed || token !== generation) return
      try { await action() } catch {
        if (token === generation) { pause(); report(mustClear ? "clear_failed" : "storage_error"); issue("storage") }
      }
    })
    return writes
  }
  async function save(data: State) {
    const raw = JSON.stringify(data)
    if (raw.length > 131072) throw Error()
    await storage.replace(key, raw)
  }
  function prune(data: State) {
    const oldest = now() - ttl
    const count = data.events.length
    data.events = data.events.filter(e => Date.parse(e.occurredAt) > oldest)
    if (data.events.length !== count) issue("dropped")
    return data.events.length !== count
  }
  async function record() {
    const token = generation
    if (!state) {
      const raw = await storage.read(key)
      if (token !== generation) return
      if (raw === "revoked") { mustClear = true; throw Error() }
      const id = raw === null ? await randomUUID() : undefined
      if (token !== generation) return
      if (raw === null && (typeof id !== "string" || !uuid.test(id))) throw Error()
      state = raw === null ? { id: id!, sequence: 0, until: 0, events: [] } : decode(raw)
    }
    if (now() < state.until) { report("limited"); return }
    prune(state)
    const sequence = ++state.sequence
    if (!validSequence(sequence)) throw Error()
    const event: AppOpen = { type: "app_open", sequence, occurredAt: new Date(now()).toISOString() }
    if (sequence === 1) event.initialRun = launch
    if (appVersion && version.test(appVersion)) event.appVersion = appVersion
    if (osMajor && validOS(osMajor)) event.osMajor = osMajor
    if (state.events.length === 200) {
      state.events.splice(state.events[0]?.sequence === 1 ? 1 : 0, 1)
      issue("dropped")
    }
    state.events.push(event)
    await save(state)
    if (token === generation) { report("queued"); void flush() }
  }

  function retryDeadline(seconds = 0) {
    const delay = Math.min(900000, 5000 * 2 ** Math.min(failures++, 8) * (1 + Math.random() / 2))
    return now() + Math.max(Math.min(seconds, 604800) * 1000, Math.ceil(delay))
  }
  async function drain(token: number) {
    while (token === generation) {
      let batch: AppEventsRequest | undefined
      await serial(async () => {
        const data = state
        if (!data || !enabled || !visible) return
        if (prune(data)) await save(data)
        if (!data.events.length || token !== generation) return
        clearTimeout(timer)
        const wait = Math.max(data.retryAt ?? 0, data.until) - now()
        if (wait > 0) {
          report(data.until > now() ? "limited" : "retrying")
          timer = setTimeout(() => void flush(), Math.min(wait, 2147483647))
          return
        }
        batch = { schemaVersion: 1, appId, installationId: data.id, events: data.events.slice(0, max) }
      })
      if (!batch || token !== generation) return
      const body: AppEventsRequest = batch
      request = new AbortController()
      let error: ShortifyError | undefined
      try {
        const { data } = await send(body, { signal: request.signal })
        if (!Array.isArray(data.accepted) || data.accepted.length !== body.events.length ||
            !data.accepted.every((row, i) => row.sequence === body.events[i]?.sequence &&
              (row.status === "queued" || row.status === "duplicate"))) throw Error()
      } catch (cause) {
        error = cause instanceof ShortifyError ? cause : new ShortifyError("invalid_response", "Invalid receipt")
      }
      if (token !== generation) return
      request = undefined
      await serial(async () => {
        const data = state
        if (!data) return
        let remove = body.events
        if (error) {
          const { status, code, details, retryAfter } = error
          const indexes = (details as { indexes?: number[] } | undefined)?.indexes
          if (status === 403 && code === "app_analytics_disabled") {
            data.events = []
            delete data.retryAt
            await save(data)
            if (token === generation) { pause(); report("server_disabled"); issue("paused") }
            return
          } else if (status === 429 && code === "app_analytics_limit") {
            data.until = now() + Math.min(604800, Math.max(1, retryAfter ?? 3600)) * 1000
          } else if (status === 413) {
            if (body.events.length > 1) { max = Math.floor(body.events.length / 2); return }
          } else if ((status === 400 || status === 409) && Array.isArray(indexes) && indexes.length &&
              indexes.every(i => Number.isInteger(i) && i >= 0 && i < body.events.length)) {
            remove = body.events.filter((_, i) => indexes.includes(i))
          } else if (status === 0 || status >= 500 || status === 429 || status === 408 || (status >= 200 && status < 300)) {
            data.retryAt = retryDeadline(retryAfter)
            await save(data)
            return
          } else {
            pause()
            report(status === 401 || status === 403 ? "invalid_credentials" : "paused")
            issue("paused")
            return
          }
          issue("dropped")
        }
        const ids = new Set(remove.map(row => row.sequence))
        data.events = data.events.filter(row => !ids.has(row.sequence))
        failures = 0
        delete data.retryAt
        max = 50
        await save(data)
        if (token !== generation) return
        if (error) report(data.until > now() ? "limited" : data.events.length ? "queued" : "paused")
        else report(data.events.length ? "queued" : "accepted", body.events[body.events.length - 1]!.sequence)
      })
    }
  }
  function flush(): Promise<void> {
    if (!draining) {
      const token = generation
      draining = drain(token).finally(() => { if (token === generation) draining = undefined })
    }
    return draining
  }
  return {
    get status() { return status },
    subscribe(listener) {
      if (!closed) listeners.add(listener)
      notify(listener)
      return () => { listeners.delete(listener) }
    },
    suspend() {
      if (closed || mustClear) return writes
      pause()
      visible = false
      if (!mustClear) report("awaiting_consent")
      return writes
    },
    enable(initialRun = "unknown") {
      return serial(async () => {
        if (mustClear) { report("clear_failed"); return }
        if (enabled) {
          if (launch !== initialRun) issue("configuration")
          return
        }
        enabled = true
        report("waiting_for_foreground")
        launch = initial.includes(initialRun) ? initialRun : "unknown"
        if (visible) await record()
      })
    },
    foreground() {
      return serial(async () => {
        if (visible) return
        visible = true
        if (enabled) await record()
      })
    },
    background() {
      return serial(async () => { visible = false; clearTimeout(timer) })
    },
    flush,
    async installationIdForErasure() {
      await writes
      return enabled ? state?.id ?? null : null
    },
    disableAndClear() {
      if (closed) return Promise.reject(Error("App analytics owner is closed"))
      pause()
      visible = false
      mustClear = true
      const token = generation
      // If deletion fails, leave a non-identifying marker when possible. A new
      // process must fail closed even if an old grant is supplied by mistake.
      const clear = writes.then(async () => {
        try { await storage.replace(key, null) }
        catch {
          try { await storage.replace(key, "revoked") } catch { /* host must persist denial */ }
          throw Error("Could not clear app analytics")
        }
        if (token === generation) { mustClear = false; report("denied", null) }
      })
      writes = clear.catch(() => {
        if (token === generation) { pause(); report("clear_failed", null); issue("storage") }
      })
      return clear
    },
    async close() {
      if (closed) return
      if (mustClear) throw Error("Retry clearing before closing app analytics")
      closed = true
      pause()
      await writes
      listeners.clear()
      report("off", null)
      release()
    },
  }
}
