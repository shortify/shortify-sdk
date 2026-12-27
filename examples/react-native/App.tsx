import React, { useEffect, useState } from 'react';
import {
  Linking,
  Platform,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  View,
  StatusBar,
} from 'react-native';
import { SafeAreaProvider, SafeAreaView } from 'react-native-safe-area-context';
import { initial, teas, visit, restore } from './links';
import { AppOpens } from './AppOpens';
import { host, testAnalytics } from './config.json';

let queue = Promise.resolve();
function enqueue(...args: Parameters<typeof visit>) {
  queue = queue
    .then(() => visit(...args))
    .catch(() => args[1]({ ...initial, warning: 'Link unavailable' }));
}

export default function App() {
  const [state, display] = useState(initial);
  useEffect(() => {
    let live = true;
    const show = (v: typeof initial) => {
      if (live) display(v);
    };
    let received = false;
    const sub = Linking.addEventListener('url', ({ url }) => {
      received = true;
      enqueue(url, show);
    });
    Linking.getInitialURL()
      .then(url => {
        if (!live || received) return;
        if (url) enqueue(url, show);
        else
          queue = queue
            .then(() => restore(show))
            .catch(() =>
              show({ ...initial, warning: 'Could not check first open' }),
            );
      })
      .catch(() => show({ ...initial, warning: 'Could not read launch URL' }));
    return () => {
      live = false;
      sub.remove();
    };
  }, []);
  const rows = [
    ['Link resolution', state.resolution],
    ['Click', state.click],
    ['First open', state.first],
    ['Product view', state.event],
  ];
  return (
    <SafeAreaProvider>
      <SafeAreaView style={s.page}>
        <StatusBar barStyle="dark-content" />
        <ScrollView contentContainerStyle={s.content}>
          <Text style={s.tag}>
            SHORTIFY / REACT NATIVE · {Platform.OS.toUpperCase()}
          </Text>
          <Text style={s.title}>Link lab</Text>
          <View style={s.hero}>
            <View style={[s.leaf, state.sku === 'mint' && s.mint]} />
            <Text style={s.source}>{state.source}</Text>
            <Text style={s.product}>
              {state.sku ? teas[state.sku] : 'Tea shop'}
            </Text>
            <Text style={s.path}>
              {state.sku ? 'Product   /   ' + state.sku : 'Open a product link'}
            </Text>
          </View>
          <Text style={s.tag}>SESSION RECEIPT</Text>
          <View style={s.card}>
            {rows.map(([label, value], i) => (
              <View key={label} style={[s.row, i !== 0 && s.rule]}>
                <Text style={s.label}>{label}</Text>
                <Text style={s.value}>{value}</Text>
              </View>
            ))}
          </View>
          {state.warning && (
            <Text accessibilityRole="alert" style={s.warn}>
              {state.warning}
            </Text>
          )}
          <View style={s.buttons}>
            {Object.entries(teas).map(([key, label]) => (
              <Pressable
                key={key}
                accessibilityRole="button"
                style={s.btn}
                onPress={() =>
                  enqueue('https://' + host + '/' + key, display, true)
                }
              >
                <Text style={s.value}>{label}</Text>
              </Pressable>
            ))}
          </View>
          <Text style={s.note}>
            {testAnalytics
              ? 'External links send test analytics.'
              : 'Link analytics are off.'}
          </Text>
          <AppOpens />
        </ScrollView>
      </SafeAreaView>
    </SafeAreaProvider>
  );
}
const s = StyleSheet.create({
  page: { flex: 1, backgroundColor: '#f5f5ed' },
  content: { padding: 23, gap: 16 },
  tag: {
    fontSize: 12,
    letterSpacing: 1.6,
    fontWeight: '700',
    color: '#47645b',
  },
  title: {
    fontSize: 42,
    fontWeight: '800',
    letterSpacing: -1.8,
    color: '#12372f',
  },
  hero: {
    backgroundColor: '#103e33',
    padding: 24,
    borderRadius: 26,
    overflow: 'hidden',
    marginBottom: 9,
  },
  leaf: {
    position: 'absolute',
    width: 126,
    height: 126,
    right: -9,
    top: 45,
    borderTopLeftRadius: 126,
    borderBottomRightRadius: 126,
    backgroundColor: '#c7ed79',
  },
  mint: { backgroundColor: '#62d7b6' },
  source: { color: '#ceef92', fontSize: 15, fontWeight: '600' },
  product: {
    color: 'white',
    fontSize: 28,
    fontWeight: '700',
    marginTop: 40,
    maxWidth: '75%',
  },
  path: { color: '#c0dacb', marginTop: 6 },
  card: { backgroundColor: 'white', paddingHorizontal: 18, borderRadius: 20 },
  row: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    justifyContent: 'space-between',
    paddingVertical: 16,
    gap: 5,
  },
  rule: { borderTopColor: '#e6ebe6', borderTopWidth: 1 },
  label: { color: '#29463d', fontSize: 16 },
  value: { color: '#145e49', fontWeight: '700', fontSize: 16 },
  buttons: { flexDirection: 'row', gap: 10 },
  btn: {
    flex: 1,
    backgroundColor: '#e0ecda',
    padding: 15,
    borderRadius: 18,
    alignItems: 'center',
  },
  note: { fontSize: 14, color: '#456055', lineHeight: 21 },
  warn: { color: '#a23720' },
});
