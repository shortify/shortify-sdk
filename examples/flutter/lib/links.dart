import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shortify_flutter/shortify_flutter.dart';

import 'config.dart';

const teas = {'tea': 'Green tea', 'mint': 'Garden mint'};
typedef RouteInfo = ({String sku, String source, Uri url});

RouteInfo? parse(String raw) {
  final clean = raw.split(RegExp(r'[?#]')).first;
  final sku = clean.split('/').last;
  if (!teas.containsKey(sku)) return null;
  final url = Uri.https(host, '/$sku');
  if (clean == url.toString()) return (sku: sku, source: 'HTTPS', url: url);
  if (clean == 'shortifyflutter://open/$sku') {
    return (sku: sku, source: 'Custom scheme', url: url);
  }
  return null;
}

class Receipt {
  String? sku, warning;
  String source = 'Waiting for a link',
      resolution = 'Waiting',
      click = '—',
      first = '—',
      event = '—';
}

Future<void> visit(
  String raw,
  void Function(Receipt) display, {
  bool manual = false,
}) async {
  final route = parse(raw);
  final state = Receipt();
  if (route == null) return display(state..warning = 'Unsupported link');
  state.source = manual ? 'In-app preview' : route.source;
  display(state..resolution = 'Checking…');
  if (host == 'links.example.com') {
    return display(
      state
        ..resolution = 'Setup needed'
        ..warning = 'Set your host and App API Key in lib/config.dart.',
    );
  }
  try {
    final client = DeepLinks(appKey);
    final link = await client.handleLink(route.url, host: host);
    if (link == null ||
        link.domain != host ||
        link.key != route.sku ||
        link.objects?['screen'] != 'product' ||
        link.objects?['sku'] != route.sku) {
      return display(
        state
          ..resolution = 'Rejected'
          ..warning = 'Unexpected product metadata',
      );
    }
    display(
      state
        ..sku = route.sku
        ..resolution = 'Resolved',
    );
    if (manual || !testAnalytics) return display(state..click = 'Off');
    final touch = (await client.click(LinkRef.id(link.linkId))).data;
    display(state..click = touch.eligible ? 'Eligible' : 'Ineligible');
    if (!touch.eligible) return;
    final prefs = SharedPreferencesAsync();
    // This lab pairs the first eligible test click with one demo first-open.
    // Persist before submitting. A timeout may hide a successful conversion.
    if (await prefs.getBool('attempted') ?? false) {
      display(state..first = 'Already attempted');
    } else {
      await prefs.setBool('attempted', true);
      final open = (await client.firstOpen(
        attribution: Attribution.id(touch.attributionId),
      )).data;
      final match =
          open.matched &&
          open.deferredDeepLink?.linkId == link.linkId &&
          open.deferredDeepLink?.objects?['sku'] == route.sku;
      display(state..first = match ? 'Matched' : 'Unmatched');
      if (!match) return;
    }
    final receipt = await client.track(
      'product_view',
      EventContext.click(touch.clickId),
      eventId: touch.clickId,
      properties: {'sku': route.sku, 'framework': 'flutter'},
    );
    display(
      state
        ..event = receipt.data.first.status == 'queued'
            ? 'Queued'
            : 'Duplicate',
    );
  } catch (error) {
    if (state.sku == null) state.resolution = 'Failed';
    display(
      state
        ..warning = error is ShortifyException
            ? error.code
            : 'Could not process this link',
    );
  }
}

// Never forward arbitrary URL parameters or the raw Play referrer.
const playChannel = MethodChannel('shortify/play');

Future<void> restore(void Function(Receipt) display) async {
  if (!testAnalytics) return;
  final prefs = SharedPreferencesAsync();
  if (await prefs.getBool('attempted') ?? false) return;
  final clickId = kDebugMode ? (Platform.isIOS ? iosClick : androidClick) : '';
  final fromPlay = Platform.isAndroid && clickId.isEmpty;
  if (!fromPlay && clickId.isEmpty) return;
  final state = Receipt()
    ..source = fromPlay ? 'Google Play' : 'Deferred link'
    ..click = 'Pre-install'
    ..resolution = 'Checking…';
  display(state);
  final id = fromPlay
      ? await playChannel.invokeMethod<String>('attributionId')
      : null;
  if (fromPlay && (id == null || id.isEmpty)) {
    return display(
      state
        ..click = 'No referrer'
        ..resolution = 'Unavailable'
        ..first = 'Skipped',
    );
  }
  final client = DeepLinks(appKey);
  await prefs.setBool('attempted', true);
  final open = (await client.firstOpen(
    attribution: id == null ? Attribution.click(clickId) : Attribution.id(id),
  )).data;
  final link = open.deferredDeepLink;
  final sku = link?.objects?['sku'];
  if (!open.matched ||
      link == null ||
      link.domain != host ||
      link.objects?['screen'] != 'product' ||
      sku is! String ||
      !teas.containsKey(sku) ||
      link.key != sku) {
    return display(
      state
        ..resolution = 'Rejected'
        ..first = 'Unmatched',
    );
  }
  display(
    state
      ..sku = sku
      ..first = 'Matched'
      ..resolution = 'Resolved',
  );
  if (id != null) {
    try {
      final receipt = await client.track(
        'product_view',
        EventContext.attribution(id),
        eventId: open.openId,
        properties: {'sku': sku, 'framework': 'flutter'},
      );
      state.event = receipt.data.first.status == 'queued'
          ? 'Queued'
          : 'Duplicate';
    } catch (_) {
      state.event = 'Failed';
      state.warning = 'Could not record product view';
    }
    display(state);
  }
}
