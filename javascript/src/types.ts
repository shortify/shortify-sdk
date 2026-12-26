/** Object metadata is returned to anyone who can resolve the link. */
export type Json = string | number | boolean | null | Json[] | { [key: string]: Json }
export type Objects = Record<string, Json>
export type LinkType = "SHORTLINK" | "DEEPLINK"
export interface Pagination {
  limit: number
  nextCursor: string | null
  hasMore: boolean
}
export interface Result<T> {
  data: T
  requestId: string
}
export interface Page<T> extends Result<T[]> {
  pagination: Pagination
}
export interface RequestOptions {
  signal?: AbortSignal
  requestId?: string
}
export interface CreateOptions extends RequestOptions {
  /** Reuse with exactly the same payload for a retry of the same operation. */
  idempotencyKey?: string
}
export interface Options {
  /** Absolute origin, without /v1. Only local test servers may use HTTP. */
  baseUrl?: string
  timeoutMs?: number
  fetch?: typeof globalThis.fetch
}
export interface ClientOptions extends Options {
  environment?: string
}

export type EventContext = { linkId: string } | { clickId: string } | { attributionId: string }
export type EventOptions = EventContext & {
  eventId?: string
  sessionId?: string
  installId?: string
  externalUserId?: string
  properties?: Record<string, string | number | boolean>
}
export type CustomerEvent = EventOptions & { name: string }
export interface EventReceipt {
  accepted: { eventId: string; status: "queued" | "duplicate" }[]
}

type Sort = "created_at_asc" | "created_at_desc" | "updated_at_asc" | "updated_at_desc"
export interface PageQuery {
  limit?: number
  cursor?: string
}
export interface DomainQuery extends PageQuery {
  search?: string
  domain?: string
  archived?: boolean
  sort?: Sort
}
export interface LinkQuery extends Omit<DomainQuery, "sort"> {
  tag?: string
  sort?: Sort | "clicks_asc" | "clicks_desc"
}
export type Tracking = Partial<Record<
  "utmSource" | "utmMedium" | "utmCampaign" | "utmTerm" | "utmContent" | "ref" |
  "campaignId" | "campaignName" | "channel" | "adGroupId" | "adGroup" | "adId" |
  "creativeId" | "creative" | "keyword", string | null
>> & { customParams?: Record<string, string> | null }
type PreviewFields = { title?: string | null; description?: string | null; image?: string | null }
export type SocialPreview = PreviewFields & {
  overrides?: Partial<Record<"facebook" | "twitter" | "linkedin", PreviewFields | null>> | null
}
export interface LinkPatch {
  url?: string
  domain?: string
  key?: string
  slug?: string
  title?: string
  tags?: string[]
  objects?: Objects | null
  comments?: string | null
  expiresAt?: string | null
  expiredUrl?: string | null
  password?: string | null
  tracking?: Tracking | null
  socialPreview?: SocialPreview | null
  desktopOverrideUrl?: string | null
  androidOverrideUrl?: string | null
  iosOverrideUrl?: string | null
  platformOverrides?: Partial<Record<"desktop" | "android" | "ios" | "desktopOverrideUrl" |
    "androidOverrideUrl" | "iosOverrideUrl", string | null>>
}
export type CreateLink = LinkPatch & { url: string; domain: string }
export type CreateDeepLink = Omit<LinkPatch, "domain" | "slug"> & { appId: string; key: string }
export interface ResolvedLink {
  linkId: string
  linkType: LinkType
  deepLinkAppId: string | null
  shortLink: string
  domain: string
  key: string
  url: string
  objects: Objects | null
}
export interface Link extends Omit<ResolvedLink, "linkId"> {
  id: string
  title: string
  tags: { id: string; name: string; color: string }[]
  comments: string | null
  createdAt: string
  updatedAt: string
  expiresAt: string | null
  expiredUrl: string | null
  lastClicked: string | null
  lastBotClickedAt: string | null
  clicks: number
  botClicks: number
  archived: boolean
  passwordProtected: boolean
  tracking: Tracking | null
  socialPreview: SocialPreview | null
  desktopOverrideUrl: string | null
  androidOverrideUrl: string | null
  iosOverrideUrl: string | null
}
export interface DeleteResult {
  id: string
  deleted: boolean
  alreadyDeleted: boolean
}
export interface Domain {
  id: string
  domain: string
  verified: boolean
  primary: boolean
  archived: boolean
  createdAt: string
  updatedAt: string
  dnsStatus: string
  tlsStatus: string
  routingProvider: string
  certificateExpiresAt: string | null
  lastCheckedAt: string | null
  provisioningError: string | null
  placeholder: string | null
  notFoundUrl: string | null
  expiredUrl: string | null
}

export type Range = "24h" | "7d" | "30d" | "90d"
export interface AnalyticsQuery {
  range?: Range
  traffic?: "human" | "all" | "bots"
}
export type EventType = "click" | "install" | "first_open" | "customer_event" | "launch_view_impression" |
  "launch_view_auto_open_attempt" | "launch_view_primary_click" | "launch_view_secondary_click"
export interface ExportQuery extends PageQuery {
  eventType?: EventType | "all"
  range?: Range
}
export interface RawEvent {
  eventId: string
  projectId: string
  linkId: string
  domain: string
  linkKey: string
  linkType: LinkType
  deepLinkAppId: string
  occurredAt: string
  eventType: EventType
  responseKind: string
  isBot: boolean
  country: string
  region: string
  city: string
  platform: string
  sdkEventName: string
  sdkEventId: string
  sessionId: string
  clickId: string
  attributionId: string
  installId: string
  externalUserHash: string
  customerEventProperties: Record<string, string>
}
interface Metrics {
  humanClicks: number
  uniqueVisitors: number
  botClicks: number
  totalClicks: number
  launchViewImpressions: number
  launchViewPrimaryClicks: number
  launchViewSecondaryClicks: number
}
export interface Breakdown {
  key: string
  label: string
  count: number
  percentage: number
}
type Location = { country: string; region: string; city: string }
type TopLink = { linkId: string; domain: string; linkKey: string; shortLink: string }
type RecentEvent = Location & Pick<RawEvent, "eventId" | "eventType" | "occurredAt" | "isBot" | "platform" | "responseKind"> & {
  botReason: string; deviceType: string; browser: string; os: string; referrer: string; campaign: string
  resolvedDestinationUrl: string; sdkEventName?: string
}
export interface Analytics {
  summary: Metrics & { lastActivityAt: string | null; launchViewAutoOpenAttempts: number }
  timeseries: (Metrics & { bucketStart: string; label: string })[]
  recentEvents: RecentEvent[]
  launchViewMetrics: { impressions: number; autoOpenAttempts: number; primaryClicks: number; secondaryClicks: number }
  customerEvents: Breakdown[]
  deviceBreakdown: Breakdown[]
  browserBreakdown: Breakdown[]
  osBreakdown: Breakdown[]
  geoBreakdown: (Breakdown & Location)[]
  geoCountryBreakdown: (Breakdown & { country: string; cityCount: number; regionCount: number })[]
  geoRegionBreakdown: (Breakdown & Pick<Location, "country" | "region">)[]
  geoCityBreakdown: (Breakdown & Location)[]
  geoCountryCityBreakdown: (Breakdown & Location)[]
  referrerBreakdown: Breakdown[]
  campaignBreakdown: (Breakdown & { campaignId: string; source: string; medium: string; channel: string })[]
  destinationBreakdown: (Breakdown & { host: string; path: string })[]
}
export interface AppAnalytics extends Analytics {
  recentEvents: (RecentEvent & TopLink)[]
  topLinks: (TopLink & { humanClicks: number; uniqueVisitors: number; launchViewImpressions: number; lastActivityAt: string | null })[]
}

export type ShortReference = { linkId: string } | { shortLink: string } | { domain: string; key: string }
export type DeepReference = ShortReference | { key: string }
export type ClickContext = { sessionId?: string; installId?: string; deviceId?: string; anonymousDeviceId?: string }
export interface Click {
  clickId: string
  attributionId: string
  sessionId: string
  installId: string | null
  expiresAt: string
  eligible: boolean
  deferredDeepLink: ResolvedLink | null
}
export type Attribution = ClickContext & (
  { attributionId: string } | { installReferrer: string } | { clickId: string } |
  { installId: string } | { sessionId: string } | { deviceId: string } | { anonymousDeviceId: string }
)
export type FirstOpen = (Attribution | DeepReference) & ClickContext &
  { eventType?: "first_open" | "install"; externalUserId?: string }
export interface Deferred {
  matched: boolean
  deferredDeepLink: ResolvedLink | null
}
export interface Open extends Deferred { openId: string }
