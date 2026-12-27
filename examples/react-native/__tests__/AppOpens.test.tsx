import { AppState, type AppStateStatus, NativeModules } from 'react-native';
import { initialize } from '@shortify/sdk/react-native';

Object.assign(globalThis, { URL: jest.requireActual('node:url').URL });

test('the installed adapter listens once, ignores inactive and detaches on withdrawal', async () => {
  let change: (state: AppStateStatus) => void = () => {};
  const remove = jest.fn();
  const listen = jest
    .spyOn(AppState, 'addEventListener')
    .mockImplementation((_, fn) => {
      change = fn;
      return { remove };
    });
  const bridge = {
    read: jest.fn(async () => null),
    replace: jest.fn(async () => {}),
    randomUUID: jest.fn(async () => 'd184a1c1-44c6-4fa9-b780-27c9820cc28f'),
    osMajor: 18,
    appVersion: '1.2',
  };
  NativeModules.ShortifyOpens = bridge;
  const upload = jest.fn(async (_url, init) => {
    const request = JSON.parse(init.body);
    const accepted = request.events.map(
      ({ sequence }: { sequence: number }) => ({ sequence, status: 'queued' }),
    );
    return new Response(
      JSON.stringify({ success: true, data: { accepted }, requestId: 'test' }),
      { status: 202, headers: { 'content-type': 'application/json' } },
    );
  });
  const config = {
    appKey: 'pk_app_live_example',
    appId: 'test',
    environment: 'test',
    analytics: { autoTrackOpens: true },
    fetch: upload as typeof fetch,
  };
  const app = initialize(config);
  expect(initialize(config)).toBe(app);
  await app.ready;
  expect(bridge.read).not.toHaveBeenCalled();
  await app.setConsent('granted', 'existing');
  change('active');
  change('inactive');
  change('active');
  await app.flush();
  expect(upload).toHaveBeenCalledTimes(1);
  expect(JSON.parse(upload.mock.calls[0][1].body).events[0]).toMatchObject({
    initialRun: 'existing',
    appVersion: '1.2',
    osMajor: 18,
  });
  change('background');
  change('active');
  await app.flush();
  expect(app.status.lastAcceptedSequence).toBe(2);
  expect(listen).toHaveBeenCalledTimes(1);
  await app.setConsent('denied');
  change('active');
  await app.flush();
  expect(remove).toHaveBeenCalledTimes(1);
  expect(upload).toHaveBeenCalledTimes(2);
  await app.close();
  listen.mockRestore();
});
