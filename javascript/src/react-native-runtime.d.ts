// Build the optional entry point without pulling React Native into web/server projects.
declare module "react-native" {
  export const Platform: { OS: string }
  export const NativeModules: {
    ShortifyOpens?: {
      appVersion?: string
      osMajor?: number
      randomUUID(): Promise<string>
      read(key: string): Promise<string | null | undefined>
      replace(key: string, value: string | null): Promise<void>
    }
  }
  export const AppState: {
    currentState: string | null
    addEventListener(type: "change", listener: (state: string) => void): { remove(): void }
  }
}
