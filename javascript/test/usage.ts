import { Shortify, type Link } from "@shortify/sdk"
import { shortLinks } from "@shortify/sdk/browser"
import { deepLinks } from "@shortify/sdk/native"

async function usage(serverKey: string, shortKey: string, appKey: string) {
  const api = new Shortify(serverKey)
  const { data }: { data: Link } = await api.links.create({ domain: "go.example.com", url: "https://example.com" })
  for await (const link of api.links.all()) link.shortLink.toLowerCase()
  const browser = shortLinks(shortKey)
  await browser.track("purchase", { linkId: data.id, properties: { price: 10 } })
  const native = deepLinks(appKey, { platform: "android" })
  await native.firstOpen({ installReferrer: "shortify_attribution_id=example" })
  // @ts-expect-error A browser key cannot create links.
  await browser.links.create({})
  // @ts-expect-error No deep-link redemption on the browser entry point.
  await browser.deferred({ attributionId: "test" })
  // @ts-expect-error Event attribution is mandatory.
  await browser.track("orphan", {})
  // @ts-expect-error App ID and key are both mandatory.
  await api.deepLinks.create({ appId: "app_1" })
  // @ts-expect-error Browser cannot use an App API Key.
  deepLinks(appKey, { platform: "browser" })
}
