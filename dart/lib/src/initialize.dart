part of '../shortify.dart';

enum Consent { unknown, granted, denied }

final class AnalyticsOptions {
  final bool autoTrackOpens;
  final Consent consent;
  final InitialRun initialRun;
  const AnalyticsOptions(
      {this.autoTrackOpens = false,
      this.consent = Consent.unknown,
      this.initialRun = InitialRun.unknown});
}

/// The Shortify Flutter plugin supplies this adapter. Custom hosts can implement
/// it to deliver aggregate visibility and the current state on attachment.
abstract interface class AnalyticsAdapter {
  AppAnalyticsStorage get storage;
  void Function() observe(void Function(bool visible) changed);
  Future<({String? appVersion, int? osMajor})> metadata();
}

final class MobileSdk {
  final DeepLinks links;
  final AppAnalytics _app;
  final AnalyticsOptions _startup;
  late Future<bool> _ready;
  Future<bool> get ready => _ready;
  late InitialRun _run;
  Consent _decision = Consent.unknown;
  void Function()? _detach;
  bool _closed = false;
  int _epoch = 0;

  MobileSdk._(this.links, this._app, this._startup) {
    _run = _startup.initialRun;
  }

  /// Call from the app's main isolate, once per process. Repeated equivalent
  /// calls share consent, a lifecycle listener and an upload queue.
  static MobileSdk initialize(
      {required String appId,
      required String appKey,
      required AnalyticsAdapter adapter,
      ShortifyConfig config = const ShortifyConfig(),
      AnalyticsOptions analytics = const AnalyticsOptions()}) {
    final links = DeepLinks(appKey, config: config);
    final app =
        links._claim(appId, adapter.storage, null, null, null, null, adapter);
    final owner = app._automatic;
    if (owner != null) {
      if (analytics.consent == Consent.denied) {
        owner._ready = owner.setConsent(Consent.denied);
        return owner;
      }
      final startup = owner._startup;
      if (startup.autoTrackOpens != analytics.autoTrackOpens ||
          startup.initialRun != analytics.initialRun ||
          startup.consent != analytics.consent) {
        throw StateError(
            'Conflicting analytics startup. Change permission with setConsent().');
      }
      return owner;
    }
    final sdk = app._automatic = MobileSdk._(links, app, analytics);
    sdk._ready = sdk.setConsent(analytics.consent);
    return sdk;
  }

  AnalyticsStatus get status => _app.status;
  Stream<AnalyticsStatus> get changes => _app.changes;
  Future<String?> installationIdForErasure() => _app.installationIdForErasure();
  Future<void> flush() => _app.flush();

  void _stopObserving() {
    final stop = _detach;
    _detach = null;
    // A custom host must not strand a pending withdrawal.
    try {
      stop?.call();
    } catch (_) {/* Epoch already invalidated. */}
  }

  Future<bool> setConsent(Consent next, {InitialRun? initialRun}) async {
    if (_closed) return false;
    if (next != Consent.granted) {
      _decision = next;
      _epoch++;
      _stopObserving();
      if (next == Consent.denied) {
        _run = InitialRun.unknown;
        try {
          await _app.disableAndClear();
        } catch (_) {
          return false;
        }
      } else if (_startup.autoTrackOpens) {
        await _app.suspendCollection();
      }
      return status.state != AnalyticsState.clearFailed;
    }
    if (!_startup.autoTrackOpens || _app._mustClear) return false;
    if (_decision == Consent.granted &&
        initialRun != null &&
        _run != initialRun) {
      throw StateError('Conflicting initialRun for this grant');
    }
    _decision = next;
    _run = initialRun ?? _run;
    final token = _epoch;
    await _app.enable(initialRun: _run);
    if (token != _epoch || _closed || _app._mustClear) return false;
    try {
      _detach ??= _app._adapter!.observe((visible) {
        if (token != _epoch || _closed) return;
        unawaited(visible ? _app.foreground() : _app.background());
      });
    } catch (_) {
      _epoch++;
      await _app.suspendCollection();
      _app._issue(AnalyticsIssue.configuration);
      return false;
    }
    return true;
  }

  Future<bool> retry() async {
    if (_decision != Consent.granted || !await setConsent(Consent.granted))
      return false;
    await flush();
    return true;
  }

  Future<void> close() async {
    if (_app._mustClear)
      throw StateError('Retry clearing before closing app analytics');
    _closed = true;
    _epoch++;
    _stopObserving();
    await _app.close();
  }
}
