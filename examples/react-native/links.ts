import 'react-native-url-polyfill/auto';
import { Platform } from 'react-native';
import { createAsyncStorage } from '@react-native-async-storage/async-storage';
import { deepLinks, ShortifyError } from '@shortify/sdk/native';
import {
  host,
  appKey,
  testAnalytics,
  iosClick,
  androidClick,
} from './config.json';

const storage = createAsyncStorage('linklab');
const platform = Platform.OS === 'ios' ? 'ios' : 'android';
const client = deepLinks(appKey, {
  platform,
  // Identify this Android app explicitly instead of the generic OkHttp transport.
  fetch: async (url, init) => {
    const headers = new Headers(init?.headers);
    if (platform === 'android') {
      headers.set('User-Agent', 'ShortifyLinkLab/1.0 (Android; React Native)');
    }
    return fetch(url, { ...init, headers });
  },
});

export const teas = { tea: 'Green tea', mint: 'Garden mint' };
type Sku = keyof typeof teas;
export type ViewState = {
  sku?: Sku;
  source: string;
  resolution: string;
  click: string;
  first: string;
  event: string;
  warning?: string;
};

export const initial: ViewState = {
  source: 'Waiting for a link',
  resolution: 'Waiting',
  click: '—',
  first: '—',
  event: '—',
};

export function parse(
  raw: string,
): { url: string; path: Sku; source: string } | null {
  const clean = raw.split(/[?#]/, 1)[0];
  const path = clean.slice(clean.lastIndexOf('/') + 1);
  if (path !== 'tea' && path !== 'mint') return null;
  const url = 'https://' + host + '/' + path;
  if (clean === url) return { url, path, source: 'HTTPS' };
  if (clean === 'shortifyrn://open/' + path)
    return { url, path, source: 'Custom scheme' };
  return null;
}

export async function visit(
  raw: string,
  display: (v: ViewState) => void,
  manual = false,
) {
  const route = parse(raw);
  if (!route) return display({ ...initial, warning: 'Unsupported link' });
  let state: ViewState = {
    ...initial,
    source: manual ? 'In-app preview' : route.source,
    resolution: 'Checking…',
  };
  function update(next: Partial<ViewState>) {
    state = { ...state, ...next };
    display(state);
  }
  update({});
  if (host === 'links.example.com')
    return update({
      resolution: 'Setup needed',
      warning: 'Set your host and App API Key in config.json.',
    });
  try {
    const result = await client.handleLink(route.url, host);
    const link = result?.data.link;
    if (
      !link ||
      link.domain !== host ||
      link.key !== route.path ||
      link.objects?.screen !== 'product' ||
      link.objects.sku !== route.path
    ) {
      return update({
        resolution: 'Rejected',
        warning: 'Unexpected product metadata',
      });
    }
    update({ sku: route.path, resolution: 'Resolved' });
    if (manual || !testAnalytics) return update({ click: 'Off' });
    const touch = (await client.click({ linkId: link.linkId })).data;
    update({ click: touch.eligible ? 'Eligible' : 'Ineligible' });
    if (!touch.eligible) return;
    // This lab pairs the first eligible test click with one demo first-open.
    // Persist before submitting. A timeout may hide a successful conversion.
    if (await storage.getItem('attempted')) {
      update({ first: 'Already attempted' });
    } else {
      await storage.setItem('attempted', '1');
      const open = (
        await client.firstOpen({ attributionId: touch.attributionId })
      ).data;
      const match =
        open.matched &&
        open.deferredDeepLink?.linkId === link.linkId &&
        open.deferredDeepLink.objects?.sku === route.path;
      update({ first: match ? 'Matched' : 'Unmatched' });
      if (!match) return;
    }
    const receipt = await client.track('product_view', {
      eventId: touch.clickId,
      clickId: touch.clickId,
      properties: { sku: route.path, framework: 'rn' },
    });
    update({
      event:
        receipt.data.accepted[0].status === 'queued' ? 'Queued' : 'Duplicate',
    });
  } catch (error) {
    update({
      resolution: state.sku ? 'Resolved' : 'Failed',
      warning:
        error instanceof ShortifyError
          ? error.code
          : 'Could not process this link',
    });
  }
}

// Optional lab handoff. In a real app get this from a trusted, consented source.
// Never take a click ID from an arbitrary deep-link query string.
export async function restore(display: (v: ViewState) => void) {
  const clickId = platform === 'ios' ? iosClick : androidClick;
  if (!testAnalytics || !clickId || (await storage.getItem('attempted')))
    return;
  const state = { ...initial, source: 'Deferred link', click: 'Pre-install' };
  display({ ...state, resolution: 'Checking…' });
  await storage.setItem('attempted', '1');
  const open = (await client.firstOpen({ clickId })).data;
  const link = open.deferredDeepLink;
  const sku = link?.objects?.sku;
  if (
    !open.matched ||
    !link ||
    link.domain !== host ||
    link.objects?.screen !== 'product' ||
    (sku !== 'mint' && sku !== 'tea') ||
    link.key !== sku
  ) {
    display({ ...state, resolution: 'Rejected', first: 'Unmatched' });
    return;
  }
  display({ ...state, sku, first: 'Matched', resolution: 'Resolved' });
}
