import { AppState, NativeModules, Platform } from "react-native"
import { initialize as start, type InitializeOptions, type NativeAdapter, type MobileSDK } from "./native.js"

export type { AnalyticsOptions, AnalyticsStatus, AnalyticsState, Consent, InitialRun, MobileSDK } from "./native.js"
export type Options = Omit<InitializeOptions, "platform">

function bridge() {
  const module = NativeModules.ShortifyOpens
  if (!module) throw Error("Link ShortifyOpens and rebuild your React Native app")
  return module
}
const storage = {
  async read(key: string) { return (await bridge().read(key)) ?? null },
  replace(key: string, value: string | null) { return bridge().replace(key, value) },
}
function observe(changed: (visible: boolean) => void) {
  const update = (phase: string | null) => {
    if (phase === "active") changed(true)
    if (phase === "background") changed(false)
  }
  const sub = AppState.addEventListener("change", update)
  update(AppState.currentState)
  return () => sub.remove()
}

/** Call once at application startup, outside React rendering and effects. */
export function initialize(options: Options): MobileSDK {
  const platform = Platform.OS
  if (platform !== "ios" && platform !== "android") throw Error("Expected Android or iOS")
  const adapter: NativeAdapter = { storage, randomUUID: () => bridge().randomUUID(), observe }
  if (options.analytics?.autoTrackOpens) {
    const { appVersion, osMajor } = bridge()
    if (appVersion) adapter.appVersion = appVersion
    if (osMajor) adapter.osMajor = osMajor
  }
  return start({ ...options, platform }, adapter)
}
