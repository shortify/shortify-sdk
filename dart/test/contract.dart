import 'dart:io';
import 'package:shortify/shortify.dart';
import 'analytics.dart';

void check(bool ok) {
  if (!ok) throw StateError('SDK check failed');
}

void rejects(void Function() action) {
  try {
    action();
  } on ArgumentError {
    return;
  }
  throw StateError('Expected local rejection');
}

Future<void> verifyHandlers(String base) async {
  check(Uri.parse(base).host == '127.0.0.1');
  for (final platform in NativePlatform.values) {
    final app = DeepLinks('pk_app_live_fixture',
        config: ShortifyConfig(baseUrl: base, platform: platform));
    final link = await app.handleLink(
        Uri.parse('https://go.example.com/offer?private=discard'),
        host: 'go.example.com');
    check(link?.objects?['sku'] == 'tea');
    final click = await app.click(LinkRef.id(link!.linkId));
    check(click.data.eligible);
    final ctx = Attribution.id(click.data.attributionId);
    final open = await app.firstOpen(attribution: ctx);
    final dir = await Directory.systemTemp.createTemp('shortify-handler-');
    try {
      final analytics = app.appAnalytics(
          appId: 'app_1', storage: AppAnalyticsFileStorage(() async => dir));
      await analytics.enable(initialRun: InitialRun.firstLaunch);
      await analytics.foreground();
      await analytics.flush();
      await analytics.disableAndClear();
    } finally {
      await dir.delete(recursive: true);
    }
    check(open.data.deferredDeepLink?.linkId == link.linkId);
    check(!(await app.deferred(ctx)).data.matched);
    final receipt = await app.track(
        'opened', EventContext.click(click.data.clickId),
        eventId: 'dart-${platform.name}-open');
    check(receipt.data.single.status == 'queued');
  }
}

Future<void> main() async {
  final api = Platform.environment['SHORTIFY_TEST_API'];
  if (api != null) return verifyHandlers(api);
  final base = Platform.environment['SHORTIFY_MOCK_URL']!;
  await analyticsTests();
  for (final platform in NativePlatform.values) {
    final config =
        ShortifyConfig(baseUrl: base, environment: 'test', platform: platform);
    rejects(() => ShortLinks('sk_live_test', config: config));
    rejects(() => DeepLinks('pk_live_test', config: config));
    rejects(() => DeepLinks('pk_app_live_', config: config));
    rejects(() => ShortLinks('pk_live_', config: config));
    rejects(() => ShortLinks('pk_live_test',
        config:
            ShortifyConfig(baseUrl: 'http://example.org', platform: platform)));
    final short = ShortLinks('pk_live_test', config: config);
    final deep = DeepLinks('pk_app_live_test', config: config);
    final opens = await deep.recordAppEvents(AppEventsRequest(
        appId: 'app_1',
        installationId: 'd184a1c1-44c6-4fa9-b780-27c9820cc28f',
        events: [
          AppOpen(
              sequence: 1,
              occurredAt: DateTime.now(),
              initialRun: InitialRun.unknown)
        ]));
    check(opens.data.accepted.single.status == 'queued');
    rejects(() => short.publish([]));
    final ignored = await deep.handleLink(
        Uri.parse('https://go.example.com.evil.test/offer'),
        host: 'go.example.com');
    check(ignored == null);
    for (final client in [short, deep]) {
      final link = await client.handleLink(
          Uri.parse('https://go.example.com/offer?secret=discard#private'),
          host: 'go.example.com');
      check(link?.objects?['sku'] == 'A1');
      final click = await client.click(LinkRef.id(link!.linkId));
      check(click.requestId == 'req_1');
      final result = await client.track(
          'purchase', EventContext.click(click.data.clickId),
          eventId: 'sale-1', properties: {'amount': 12.5, 'trial': false});
      check(result.data.first.status == 'queued');
    }
    final ctx = Attribution.id('attr_1');
    check((await deep.firstOpen(attribution: ctx)).data.deferredDeepLink?.key ==
        'offer');
    check(!(await deep.deferred(ctx)).data.matched);
    for (final entry
        in {'limited': 429, 'redirect': 307, 'broken': 200}.entries) {
      try {
        await short.resolve(LinkRef.id(entry.key));
        throw StateError('Expected HTTP failure');
      } on ShortifyException catch (error) {
        check(error.status == entry.value && error.requestId == 'req_1');
        if (entry.key == 'limited')
          check(error.retryAfter == 7 && error.code == 'rate_limited');
      }
    }
  }
  print('Dart mobile tests passed');
}
