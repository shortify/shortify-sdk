import 'react-native-url-polyfill/auto';
import React, { useEffect, useState } from 'react';
import { Platform, Pressable, StyleSheet, Text, View } from 'react-native';
import { createAsyncStorage } from '@react-native-async-storage/async-storage';
import { initialize, type AnalyticsStatus } from '@shortify/sdk/react-native';
import { appKey, analyticsAppId } from './config.json';

// The host owns permission. Keep it outside the SDK's resettable queue.
const preferences = createAsyncStorage('linklab');
const consentKey = 'opens-test-' + analyticsAppId;
const sdk =
  analyticsAppId && !appKey.endsWith('_replace_me')
    ? initialize({
        appKey,
        appId: analyticsAppId,
        environment: 'test',
        analytics: {
          autoTrackOpens: true,
          consent: 'unknown',
          initialRun: 'unknown',
        },
        fetch: (url, init) => {
          const headers = new Headers(init?.headers);
          if (Platform.OS === 'android')
            headers.set(
              'User-Agent',
              'ShortifyLinkLab/1.0 (Android; React Native)',
            );
          return fetch(url, { ...init, headers });
        },
      })
    : undefined;

async function restore() {
  if (!sdk) return false;
  const decision = await preferences.getItem(consentKey);
  if (decision === 'granted' || decision === 'denied')
    await sdk.setConsent(decision);
  return decision === 'granted';
}
const restored = restore().catch(() => false);

export function AppOpens() {
  const [collecting, setCollecting] = useState(false);
  const [saving, setSaving] = useState(true);
  const [message, setMessage] = useState('');
  const [status, setStatus] = useState<AnalyticsStatus | undefined>(
    sdk?.status,
  );
  useEffect(() => {
    let live = true;
    const stop = sdk?.subscribe(setStatus);
    restored.then(allowed => {
      if (live) {
        setCollecting(allowed);
        setSaving(false);
      }
    });
    return () => {
      live = false;
      stop?.();
    };
  }, []);
  if (!sdk || !status) return null;

  async function change(allow: boolean) {
    if (saving || !sdk) return;
    setSaving(true);
    setMessage('');
    try {
      if (allow) {
        if (sdk.status.state === 'clear_failed') throw Error();
        await preferences.setItem(consentKey, 'granted');
        setCollecting(true);
        if (!(await sdk.setConsent('granted'))) throw Error();
      } else {
        setCollecting(false);
        const [cleared] = await Promise.all([
          sdk.setConsent('denied'),
          preferences.setItem(consentKey, 'denied'),
        ]);
        if (!cleared) throw Error();
      }
    } catch {
      setMessage(
        'Could not save permission or clear storage. Retry before allowing opens.',
      );
    } finally {
      setSaving(false);
    }
  }
  return (
    <View style={s.card}>
      <Text style={s.title}>App opens · Test</Text>
      <Text style={s.body}>
        Share a random installation ID and foreground opens. Stop to clear the
        local queue.
      </Text>
      <Text style={s.body}>Delivery · {status.state.replace(/_/g, ' ')}</Text>
      <Text style={s.body}>
        Last accepted sequence · {status.lastAcceptedSequence ?? '—'}
      </Text>
      <Pressable
        style={s.button}
        accessibilityRole="button"
        disabled={saving || status.state === 'clear_failed'}
        onPress={() => change(!collecting)}
      >
        <Text style={s.action}>
          {collecting ? 'Stop and clear' : 'Allow test opens'}
        </Text>
      </Pressable>
      {collecting ? (
        <Pressable
          style={s.secondary}
          accessibilityRole="button"
          disabled={saving}
          onPress={() => sdk.retry()}
        >
          <Text style={s.action}>Retry delivery</Text>
        </Pressable>
      ) : (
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
