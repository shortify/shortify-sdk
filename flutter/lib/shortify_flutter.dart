/// Use from the main UI isolate. Background isolates must never collect opens.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shortify/shortify.dart';

export 'package:shortify/shortify.dart';

abstract final class Shortify {
  static final _native = _FlutterAdapter();

  /// Initializes app-wide visibility, permission and deep links once.
  static MobileSdk initialize({
    required String appId,
    required String appKey,
    ShortifyConfig config = const ShortifyConfig(),
    AnalyticsOptions analytics = const AnalyticsOptions(),
  }) {
    if (RootIsolateToken.instance == null) {
      throw StateError('Initialize Shortify in the main Flutter isolate');
    }
    WidgetsFlutterBinding.ensureInitialized();
    return MobileSdk.initialize(
        appId: appId,
        appKey: appKey,
        adapter: _native,
        config: config,
        analytics: analytics);
  }
}

final class _FlutterAdapter implements AnalyticsAdapter {
  static const _channel = MethodChannel('com.shortify/analytics');
  @override
  final storage = AppAnalyticsFileStorage(() async {
    final path = await _channel.invokeMethod<String>('directory');
    if (path == null || path.isEmpty)
      throw StateError('Private storage unavailable');
    return Directory(path);
  });

  @override
  Future<({String? appVersion, int? osMajor})> metadata() async {
    final data = await _channel.invokeMapMethod<String, Object?>('metadata');
    return (
      appVersion: data?['appVersion'] as String?,
      osMajor: data?['osMajor'] as int?
    );
  }

  @override
  VoidCallback observe(void Function(bool) changed) {
    void update(AppLifecycleState phase) {
      if (phase == AppLifecycleState.resumed) changed(true);
      if (phase == AppLifecycleState.hidden ||
          phase == AppLifecycleState.paused) changed(false);
    }

    final listener = AppLifecycleListener(onStateChange: update);
    final current = WidgetsBinding.instance.lifecycleState;
    if (current != null) update(current);
    return listener.dispose;
  }
}
