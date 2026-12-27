import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:shortify/shortify.dart';

void expect(bool ok, String reason) {
  if (!ok) throw StateError(reason);
}

final class _Adapter implements AnalyticsAdapter, AppAnalyticsStorage {
  final files = <String, String>{};
  bool failDelete = false;
  int attached = 0, reads = 0;
  late void Function(bool) signal;
  @override
  AppAnalyticsStorage get storage => this;
  @override
  Future<String?> read(String key) async {
    reads++;
    return files[key];
  }

  @override
  Future<void> replace(String key, String? value) async {
    if (value == null) {
      if (failDelete) throw StateError('private');
      files.remove(key);
    } else {
      files[key] = value;
    }
  }

  @override
  Future<({String? appVersion, int? osMajor})> metadata() async =>
      (appVersion: '1.0', osMajor: 18);
  @override
  void Function() observe(void Function(bool) changed) {
    attached++;
    signal = changed;
    changed(true);
    return () {
      attached--;
    };
  }
}

Future<void> analyticsTests() async {
  final dir = await Directory.systemTemp.createTemp('shortify-dart-test-');
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final base = 'http://127.0.0.1:${server.port}';
  final calls = <Json>[];
  final issues = <AnalyticsIssue>[];
  final started = Completer<void>();
  final unlock = Completer<void>();
  final replies = <int>[429, 202, 409, 413, 202, 202];
  var clock = DateTime.utc(2026, 12, 2);
  var block = false;
  var reads = 0;
  final storage = AppAnalyticsFileStorage(() async {
    reads++;
    return dir;
  });
  AppAnalytics controller({String env = 'test'}) {
    final links = DeepLinks('pk_app_live_test',
        config: ShortifyConfig(
            baseUrl: base, platform: NativePlatform.ios, environment: env));
    final app = links.appAnalytics(
        appId: 'app_1',
        storage: storage,
        appVersion: '2.0',
        osMajor: 18,
        clock: () => clock,
        onIssue: issues.add);
    expect(identical(app, links.appAnalytics(appId: 'app_1', storage: storage)),
        'duplicate controller');
    return app;
  }

  server.listen((req) async {
    final body = jsonDecode(await utf8.decoder.bind(req).join()) as Json;
    calls.add(body);
    expect(req.uri.path == '/v1/client/deep-links/app-events',
        'unexpected API route');
    if (block) {
      started.complete();
      await unlock.future;
    }
    final status = replies.isEmpty ? 202 : replies.removeAt(0);
    final events = (body['events'] as List).cast<Json>();
    final result = <String, Object?>{
      'success': status == 202,
      'requestId': 'r',
      if (status == 202)
        'data': {
          'accepted': calls.length == 2
              ? []
              : events
                  .map((e) => {'sequence': e['sequence'], 'status': 'queued'})
                  .toList()
        }
      else
        'error': {
          'code': status == 403
              ? 'app_analytics_disabled'
              : status == 409
                  ? 'sequence_conflict'
                  : status == 429
                      ? 'rate_limited'
                      : 'too_large',
          'message': 'test',
          'details': {
            'indexes': [1]
          }
        },
    };
    req.response.statusCode = status;
    req.response.headers.set('retry-after', '60');
    req.response.write(jsonEncode(result));
    await req.response.close();
  });
  final app = controller();
  final alias = controller();
  expect(identical(alias, app), 'duplicate cross-client writer');
  var next = alias;
  final live = controller(env: 'live');
  try {
    await app.foreground();
    expect(reads == 0 && calls.isEmpty, 'pre-consent storage');
    await app.enable(initialRun: InitialRun.existing);
    await app.enable(initialRun: InitialRun.firstLaunch);
    for (var i = 0; i < 3; i++) {
      await app.foreground();
      await app.foreground();
      await app.flush();
      await app.background();
    }
    expect(calls.length == 1, 'backoff or foreground dedupe');
    await app.close();
    next = controller();
    await next.enable();
    await next.foreground();
    await next.flush();
    expect(calls.length == 1, 'a restart must respect Retry-After');
    clock = clock.add(const Duration(minutes: 1));
    await next.flush();
    expect(calls.length == 2, 'malformed receipt should retry later');
    clock = clock.add(const Duration(minutes: 1));
    await next.flush();
    expect(calls.length == 6, 'partial batch handling');
    final batches = calls
        .map((c) => (c['events'] as List)
            .cast<Json>()
            .map((e) => e['sequence'])
            .join(','))
        .join('|');
    expect(batches == '1|1,2,3,4|1,2,3,4|1,3,4|1|3,4', 'retry mutation');
    expect(calls.map((c) => c['installationId']).toSet().length == 1,
        'restart replaced identity');
    final first = (calls.first['events'] as List).single as Json;
    expect(
        first['initialRun'] == 'existing' &&
            first['occurredAt'] == '2026-12-02T00:00:00.000Z',
        'first run status');
    expect(
        issues.length == 2 &&
            issues.first == AnalyticsIssue.configuration &&
            issues.last == AnalyticsIssue.dropped,
        'indexed rejection');
    await next.background();
    await live.enable();
    await live.foreground();
    await live.flush();
    expect(calls.last['installationId'] != calls.first['installationId'],
        'live/test namespace');
    block = true;
    await next.foreground();
    await started.future.timeout(const Duration(seconds: 5));
    expect(
        await next.installationIdForErasure() == calls.first['installationId'],
        'erasure only reveals the active installation');
    await next.disableAndClear();
    expect(await next.installationIdForErasure() == null, 'forgotten ID');
    unlock.complete();
    await next.foreground();
    await next.flush();
    await live.disableAndClear();
    expect(await dir.list().isEmpty, 'withdrawal must clear every queue');
    block = false;
    final adapter = _Adapter();
    final config = ShortifyConfig(
        baseUrl: base, platform: NativePlatform.ios, environment: 'test');
    MobileSdk startup() => MobileSdk.initialize(
        appId: 'automatic',
        appKey: 'pk_app_live_test',
        config: config,
        adapter: adapter,
        analytics: const AnalyticsOptions(
            autoTrackOpens: true, initialRun: InitialRun.firstLaunch));
    final sdk = startup(), second = startup();
    await sdk.ready;
    expect(
        identical(sdk, second) && adapter.attached == 0 && adapter.reads == 0,
        'startup before permission');
    var rejected = false;
    try {
      DeepLinks('pk_app_live_test', config: config)
          .appAnalytics(appId: 'automatic', storage: adapter);
    } on StateError {
      rejected = true;
    }
    expect(rejected, 'mixed manual and automatic mode');
    final count = calls.length;
    await Future.wait(
        [sdk.setConsent(Consent.granted), second.setConsent(Consent.granted)]);
    adapter.signal(true);
    await sdk.flush();
    final event = (calls.last['events'] as List).single as Json;
    expect(
        adapter.attached == 1 &&
            calls.length == count + 1 &&
            sdk.status.lastAcceptedSequence == 1 &&
            event['initialRun'] == 'first_launch' &&
            event['appVersion'] == '1.0',
        'duplicate startup or missing receipt');
    final old = calls.last['installationId'];
    replies.add(403);
    adapter.signal(false);
    adapter.signal(true);
    await sdk.flush();
    expect(sdk.status.state == AnalyticsState.serverDisabled,
        'missing server diagnostics');
    await sdk.retry();
    expect(sdk.status.lastAcceptedSequence == 3, 'missing recovery');
    final stale = adapter.signal;
    adapter.failDelete = true;
    expect(!await second.setConsent(Consent.denied), 'deletion failure hidden');
    expect(
        sdk.status.state == AnalyticsState.clearFailed &&
            adapter.files.values.single == 'revoked',
        'failed clear did not protect old identity');
    expect(!await sdk.setConsent(Consent.granted),
        'reactivated after clear failure');
    adapter.failDelete = false;
    expect(await sdk.setConsent(Consent.denied), 'deletion retry');
    await startup().ready;
    stale(false);
    stale(true);
    await sdk.flush();
    expect(
        adapter.attached == 0 &&
            adapter.files.isEmpty &&
            calls.length == count + 3,
        'client resurrected old state');
    await sdk.setConsent(Consent.granted);
    await sdk.flush();
    expect(
        calls.last['installationId'] != old &&
            sdk.status.lastAcceptedSequence == 1,
        'fresh identity');
    final denied = MobileSdk.initialize(
        appId: 'automatic',
        appKey: 'pk_app_live_test',
        config: config,
        adapter: adapter,
        analytics: const AnalyticsOptions(consent: Consent.denied));
    expect(
        identical(sdk, denied) &&
            await denied.ready &&
            sdk.status.state == AnalyticsState.denied &&
            adapter.attached == 0 &&
            adapter.files.isEmpty,
        'changed startup settings blocked withdrawal');
    await sdk.close();
    await next.close();
    await live.close();
    final prefix =
        'opens-v1|https://${'a' * 63}.example.test|${'x' * 128}|ios|';
    await storage.replace('${prefix}test', 'pending');
    expect(await storage.read('${prefix}test') == 'pending', 'long key');
    expect(await storage.read('${prefix}live') == null, 'long key scope');
    await storage.replace('${prefix}test', null);
    expect(await storage.read('${prefix}test') == null, 'long key withdrawal');
  } finally {
    if (!unlock.isCompleted) unlock.complete();
    await next.background();
    await app.background();
    await live.background();
    await server.close(force: true);
    await dir.delete(recursive: true);
  }
}
