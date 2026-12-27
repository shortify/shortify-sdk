import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:shortify/shortify.dart';

void expect(bool ok, String reason) {
  if (!ok) throw StateError(reason);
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
          'code': status == 409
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
  final next = controller();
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
    expect(issues.length == 1 && issues.single == AnalyticsIssue.dropped,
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
