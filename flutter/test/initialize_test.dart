import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shortify_flutter/shortify_flutter.dart';

class _LoopbackBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

void main() {
  final binding = _LoopbackBinding();
  test(
      'one listener, no storage before grant, foreground only and private cleanup',
      () async {
    final dir = await Directory.systemTemp.createTemp('shortify-flutter-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = <int>[];
    server.listen((request) async {
      expect(request.uri.path, '/v1/client/deep-links/app-events');
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Json;
      final event = (payload['events'] as List).single as Json;
      expect(event['osMajor'], 17);
      final sequence = event['sequence'] as int;
      received.add(sequence);
      request.response.statusCode = 202;
      request.response.write(jsonEncode({
        'success': true,
        'requestId': 'fixture',
        'data': {
          'accepted': [
            {'sequence': sequence, 'status': 'queued'}
          ]
        }
      }));
      await request.response.close();
    });
    const channel = MethodChannel('com.shortify/analytics');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls++;
      if (call.method == 'metadata')
        return {'appVersion': '1.2', 'osMajor': 17};
      expect(call.method, 'directory');
      return dir.path;
    });
    MobileSdk start() => Shortify.initialize(
          appId: 'widget',
          appKey: 'pk_app_live_fixture',
          config: ShortifyConfig(
              baseUrl: 'http://127.0.0.1:${server.port}',
              environment: 'test',
              platform: NativePlatform.android),
          analytics: const AnalyticsOptions(
              autoTrackOpens: true, initialRun: InitialRun.existing),
        );
    final sdk = start();
    expect(start(), same(sdk));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await sdk.ready;
    expect(calls, 0);
    expect(sdk.status.state, AnalyticsState.awaitingConsent);
    try {
      await sdk.setConsent(Consent.granted);
      await sdk.flush();
      final first = await sdk.installationIdForErasure();
      expect(first, isNotNull);
      Future<String> saved() async =>
          ((await dir.list().first) as File).readAsString();
      expect(await saved(), contains('"sequence":1'));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await sdk.flush();
      expect(await saved(), contains('"sequence":1'));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await sdk.flush();
      expect(await saved(), contains('"sequence":2'));
      expect(await start().setConsent(Consent.denied), isTrue);
      expect(received, [1, 2]);
      expect(await dir.list().isEmpty, isTrue);
      expect(await sdk.installationIdForErasure(), isNull);
    } finally {
      await sdk.close();
      await server.close(force: true);
      await dir.delete(recursive: true);
      messenger.setMockMethodCallHandler(channel, null);
    }
  });
}
