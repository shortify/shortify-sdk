import { Transport } from "./http.js"
import { client } from "./client.js"
import type { ClientOptions, ShortReference } from "./types.js"

export { ShortifyError } from "./http.js"
export type { Click, ClickContext, ClientOptions, CustomerEvent, EventOptions, EventReceipt,
  RequestOptions, ResolvedLink, Result, ShortReference } from "./types.js"

/** Explicit calls only. Does not use storage, cookies, or automatic tracking. */
export function shortLinks(clientKey: string, options: ClientOptions = {}) {
  return client<ShortReference>(new Transport("short", clientKey, options, "browser"), "client/short-links")
}
