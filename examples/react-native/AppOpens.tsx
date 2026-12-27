import React, { useEffect, useState } from 'react';
import {
  AppState,
  NativeModules,
  Platform,
  Pressable,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { deepLinks, type AppAnalytics } from '@shortify/sdk/native';
import { appKey, analyticsAppId } from './config.json';

const platform = Platform.OS === 'ios' ? 'ios' : 'android';
const links = deepLinks(appKey, {
  platform,
  environment: 'test',
  fetch: (url, init) => {
    const headers = new Headers(init?.headers);
    if (platform === 'android') {
      headers.set('User-Agent', 'ShortifyLinkLab/1.0 (Android; React Native)');
    }
    return fetch(url, { ...init, headers });
  },
});

// Ignore temporary inactivity, notification shade changes and unresolved state.
export function observe(analytics: AppAnalytics) {
  function changed(state: string | null | undefined) {
    if (state === 'active') analytics.foreground();
    if (state === 'background') analytics.background();
  }
  const sub = AppState.addEventListener('change', changed);
  changed(AppState.currentState);
  return () => sub.remove();
}

export function AppOpens() {
  const [collecting, setCollecting] = useState(false);
  const [saving, setSaving] = useState(false);
  const [message, setMessage] = useState('');
  const [controller, setController] = useState<AppAnalytics>();
  useEffect(() => {
    if (!collecting || !controller) return;
    return observe(controller);
  }, [collecting, controller]);

  if (!analyticsAppId || appKey.endsWith('_replace_me')) return null;
  async function change(allow: boolean) {
    if (saving) return;
    setSaving(true);
    setMessage('');
    try {
      const bridge =
        platform === 'ios'
          ? NativeModules.ShortifyOpens
          : NativeModules.ShortifyPlay;
      if (!bridge) throw Error('Missing native adapter');
      const analytics = links.appAnalytics({
        appId: analyticsAppId,
        storage: {
          // Obj-C resolve(nil) can cross the RN bridge as undefined.
          // A rejected native read must still stop collection.
          read: async key => (await bridge.read(key)) ?? null,
          replace: (key, value) => bridge.replace(key, value),
        },
        randomUUID: () => bridge.randomUUID(),
        onIssue: issue => setMessage('App analytics · ' + issue),
      });
      setController(analytics);
      // The sample has no reliable install history. Leave initialRun unknown.
      if (allow) await analytics.enable();
      else await analytics.disableAndClear();
      setCollecting(allow);
    } catch {
      setMessage('Could not change app analytics');
    } finally {
      setSaving(false);
    }
  }
  return (
    <View style={s.card}>
      <Text style={s.title}>App opens · Test</Text>
      <Text style={s.body}>
        Share a random installation ID and foreground opens for this test. Stop
        to clear the local queue.
      </Text>
      <Pressable
        style={s.button}
        accessibilityRole="button"
        disabled={saving}
        onPress={() => change(!collecting)}
      >
        <Text style={s.action}>
          {collecting ? 'Stop and clear' : 'Allow test opens'}
        </Text>
      </Pressable>
      {!collecting && (
        <Pressable
          style={s.secondary}
          accessibilityRole="button"
          disabled={saving}
          onPress={() => change(false)}
        >
          <Text style={s.action}>Clear any saved opens</Text>
        </Pressable>
      )}
      {message && (
        <Text style={s.warning} accessibilityRole="alert">
          {message}
        </Text>
      )}
    </View>
  );
}

const s = StyleSheet.create({
  card: { backgroundColor: 'white', borderRadius: 20, padding: 18, gap: 10 },
  title: { fontWeight: '700', color: '#103e33', fontSize: 18 },
  body: { color: '#456055', lineHeight: 21 },
  button: {
    alignItems: 'center',
    backgroundColor: '#e0ecda',
    padding: 14,
    borderRadius: 16,
  },
  action: { color: '#145e49', fontSize: 16, fontWeight: '600' },
  secondary: { alignItems: 'center', justifyContent: 'center', minHeight: 44 },
  warning: { color: '#a23720' },
});
