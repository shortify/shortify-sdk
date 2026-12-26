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
