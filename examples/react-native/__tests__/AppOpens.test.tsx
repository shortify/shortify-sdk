import { AppState, type AppStateStatus } from 'react-native';
import type { AppAnalytics } from '@shortify/sdk/native';
import { observe } from '../AppOpens';

jest.mock('@shortify/sdk/native', () => ({ deepLinks: () => ({}) }));

test('observe current state, ignore transient inactivity and detach', () => {
  const analytics = {
    foreground: jest.fn(),
    background: jest.fn(),
  } as unknown as AppAnalytics;
  let change: (state: AppStateStatus) => void;
  const remove = jest.fn();
  const subscribe = jest
    .spyOn(AppState, 'addEventListener')
    .mockImplementation((_, listener) => {
      change = listener;
      return { remove };
    });
  const stop = observe(analytics);
  const initial = AppState.currentState === 'active' ? 1 : 0;
  change!('inactive');
  change!('background');
  change!('active');
  expect(analytics.foreground).toHaveBeenCalledTimes(initial + 1);
  expect(analytics.background).toHaveBeenCalledTimes(
    AppState.currentState === 'background' ? 2 : 1,
  );
  stop();
  expect(remove).toHaveBeenCalledTimes(1);
  subscribe.mockRestore();
});
