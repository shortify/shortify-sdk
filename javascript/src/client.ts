import { Transport } from "./http.js"
import type { Click, ClickContext, CustomerEvent, EventOptions, RequestOptions, ResolvedLink } from "./types.js"

export function client<Reference extends object>(http: Transport, path: string) {
  const reference = (input: Reference | string) => typeof input === "string" ? { shortLink: input } : input
  return {
    resolve: (input: Reference | string, options?: RequestOptions) =>
      http.send<{ link: ResolvedLink }>("POST", path + "/resolve", options, reference(input)),
    click: (input: Reference | string, context: ClickContext = {}, options?: RequestOptions) =>
      http.send<Click>("POST", path + "/click", options, { ...context, ...reference(input) }),
    publish: (events: readonly CustomerEvent[], options?: RequestOptions) => http.publish(path + "/events", events, options),
    track: (name: string, event: EventOptions, options?: RequestOptions) =>
      http.publish(path + "/events", [{ ...event, name }], options),
  }
}
