import { parse, visit, restore } from '../links';
import { host } from '../config.json';

const mockClient = {
  handleLink: jest.fn(),
  click: jest.fn(),
  firstOpen: jest.fn(),
  track: jest.fn(),
};
const mockStorage = new Map();
jest.mock('../config.json', () => ({
  host: 'tea.example.org',
  testAnalytics: true,
  androidClick: 'pending',
  iosClick: 'pending',
}));
jest.mock('react-native-url-polyfill/auto', () => ({}));
jest.mock('@shortify/sdk/native', () => ({
  deepLinks: () =>
    new Proxy(
      {},
      { get: (_, key) => mockClient[key as keyof typeof mockClient] },
    ),
  ShortifyError: Error,
}));
jest.mock('@react-native-async-storage/async-storage', () => ({
  createAsyncStorage: () => ({
    getItem: (key: string) => mockStorage.get(key),
    setItem: (key: string, value: string) => mockStorage.set(key, value),
  }),
}));
const link = {
  linkId: 'id',
  domain: host,
  key: 'tea',
  objects: { screen: 'product', sku: 'tea' },
};
const url = 'https://' + host + '/tea';
beforeEach(() => {
  jest.clearAllMocks();
  mockStorage.clear();
  mockClient.handleLink.mockResolvedValue({ data: { link } });
  mockClient.click.mockResolvedValue({
    data: { clickId: 'click', eligible: true, attributionId: 'touch' },
  });
  mockClient.firstOpen.mockResolvedValue({
    data: { matched: true, deferredDeepLink: link },
  });
  mockClient.track.mockResolvedValue({
    data: { accepted: [{ status: 'queued' }] },
  });
});
test('confines routing to known products and strips untrusted parameters', () => {
  expect(parse(url + '?x=1#fragment')?.url).toBe(url);
  expect(parse('shortifyrn://open/tea')?.url).toBe(url);
  for (const bad of [
    'http://' + host + '/tea',
    'https://' + host + '.evil.test/tea',
    'https://x@' + host + '/tea',
    url + '/../tea',
    'shortifyrn://evil/tea',
    url + 'x',
  ])
    expect(parse(bad)).toBeNull();
});
test('tracks each view but attempts the first open only once', async () => {
  const show = jest.fn();
  await visit(url, show);
  await visit(url, show);
  expect(mockClient.firstOpen).toHaveBeenCalledTimes(1);
  expect(mockClient.track).toHaveBeenCalledTimes(2);
  expect(show).toHaveBeenLastCalledWith(
    expect.objectContaining({
      sku: 'tea',
      first: 'Already attempted',
      event: 'Queued',
    }),
  );
});
test('restores only the first pending click without creating another', async () => {
  const show = jest.fn();
  await restore(show);
  await restore(show);
  expect(mockClient.firstOpen).toHaveBeenCalledTimes(1);
  expect(mockClient.click).not.toHaveBeenCalled();
  expect(show).toHaveBeenLastCalledWith(
    expect.objectContaining({ sku: 'tea', first: 'Matched' }),
  );
});
test('skips analytics on preview or invalid payload', async () => {
  await visit(url, jest.fn(), true);
  mockClient.handleLink.mockResolvedValue({
    data: { link: { ...link, domain: 'evil.test' } },
  });
  await visit(url, jest.fn());
  expect(mockClient.click).not.toHaveBeenCalled();
});

describe('Google Play installs', () => {
  const read = jest.fn();
  beforeEach(() => {
    jest.resetModules();
    jest.doMock('react-native', () => ({
      Platform: { OS: 'android' },
      NativeModules: { ShortifyPlay: { attributionId: read } },
    }));
    jest.doMock('../config.json', () => ({
      host,
      testAnalytics: true,
      iosClick: '',
      androidClick: '',
    }));
  });
  test('redeems only the Play attribution ID and associates the view once', async () => {
    read.mockResolvedValue('ref');
    mockClient.firstOpen.mockResolvedValue({
      data: { openId: 'open', matched: true, deferredDeepLink: link },
    });
    const play = require('../links') as typeof import('../links');
    const show = jest.fn();
    await play.restore(show);
    await play.restore(show);
    expect(read).toHaveBeenCalledTimes(1);
    expect(mockClient.firstOpen).toHaveBeenCalledTimes(1);
    expect(mockClient.firstOpen).toHaveBeenCalledWith({ attributionId: 'ref' });
    expect(mockClient.click).not.toHaveBeenCalled();
    expect(mockClient.track).toHaveBeenCalledWith(
      'product_view',
      expect.objectContaining({ attributionId: 'ref', eventId: 'open' }),
    );
    expect(show).toHaveBeenLastCalledWith(
      expect.objectContaining({
        sku: 'tea',
        first: 'Matched',
        event: 'Queued',
        source: 'Google Play',
      }),
    );
  });
  test('no referrer does not consume a first open or generate a click', async () => {
    read.mockResolvedValue(null);
    const play = require('../links') as typeof import('../links');
    await play.restore(jest.fn());
    expect(read).toHaveBeenCalledTimes(1);
    expect(mockStorage.size).toBe(0);
    expect(mockClient.firstOpen).not.toHaveBeenCalled();
    expect(mockClient.track).not.toHaveBeenCalled();
  });
  test('does not track a mismatched product', async () => {
    read.mockResolvedValue('ref');
    mockClient.firstOpen.mockResolvedValue({
      data: {
        matched: true,
        deferredDeepLink: { ...link, domain: 'other.test' },
      },
    });
    const play = require('../links') as typeof import('../links');
    await play.restore(jest.fn());
    expect(mockClient.track).not.toHaveBeenCalled();
  });
});
