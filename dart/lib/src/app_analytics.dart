part of '../shortify.dart';

enum InitialRun { firstLaunch, existing, unknown }

enum AnalyticsIssue { storage, dropped, paused, configuration }

enum AnalyticsState {
  off,
  awaitingConsent,
  denied,
  waitingForForeground,
  queued,
  accepted,
  retrying,
  limited,
  serverDisabled,
  invalidCredentials,
  paused,
  storageError,
  clearFailed
}

final class AnalyticsStatus {
  final AnalyticsState state;
  final int? lastAcceptedSequence;
  const AnalyticsStatus(this.state, [this.lastAcceptedSequence]);
}

final class AppOpen {
  final int sequence;
  final DateTime occurredAt;
  final InitialRun? initialRun;
  final String? appVersion;
  final int? osMajor;

  const AppOpen(
      {required this.sequence,
      required this.occurredAt,
      this.initialRun,
      this.appVersion,
      this.osMajor});

  Json get _fields => {
        'type': 'app_open',
        'sequence': sequence,
        'occurredAt': DateTime.fromMillisecondsSinceEpoch(
                occurredAt.millisecondsSinceEpoch,
                isUtc: true)
            .toIso8601String(),
        if (initialRun != null)
          'initialRun': initialRun == InitialRun.firstLaunch
              ? 'first_launch'
              : initialRun!.name,
        if (appVersion != null) 'appVersion': appVersion,
        if (osMajor != null) 'osMajor': osMajor,
      };

  factory AppOpen._decode(Json data) {
    final status = data['initialRun'] as String?;
    if (data['type'] != 'app_open') throw const FormatException();
    return AppOpen(
        sequence: data['sequence'] as int,
        occurredAt: DateTime.parse(data['occurredAt'] as String),
        initialRun: status == null
            ? null
            : status == 'first_launch'
                ? InitialRun.firstLaunch
                : InitialRun.values.byName(status),
        appVersion: data['appVersion'] as String?,
        osMajor: data['osMajor'] as int?);
  }
}

final class AppEventsRequest {
  final String appId;
  final String installationId;
  final List<AppOpen> events;
  AppEventsRequest(
      {required this.appId,
      required this.installationId,
      required this.events}) {
    if (events.isEmpty || events.length > 50)
      throw ArgumentError('Send 1 to 50 app opens');
  }
  Json get _fields => {
        'schemaVersion': 1,
        'appId': appId,
        'installationId': installationId,
        'events': events.map((e) => e._fields).toList()
      };
}

final class AcceptedOpen {
  final int sequence;
  final String status;
  AcceptedOpen._(Json data)
      : sequence = data['sequence'] as int,
        status = data['status'] as String;
}

final class AppEventsReceipt {
  final List<AcceptedOpen> accepted;
  AppEventsReceipt._(Json data)
      : accepted = (data['accepted'] as List)
            .cast<Json>()
            .map(AcceptedOpen._)
            .toList();
}

/// Use a private, non-backed-up location. Throw on failure. Null means absent.
abstract interface class AppAnalyticsStorage {
  Future<String?> read(String key);
  Future<void> replace(String key, String? value);
}

/// Atomic same-directory replacement on iOS and Android. The host must supply
/// an app-private directory excluded from device backups.
final class AppAnalyticsFileStorage implements AppAnalyticsStorage {
  final Future<Directory> Function() directory;
  const AppAnalyticsFileStorage(this.directory);

  Future<File> _file(String key) async {
    final dir = await directory();
    var name = base64Url.encode(utf8.encode(key));
    // Long custom origins and app IDs can outgrow a single file name.
    var path = dir.path;
    while (name.length > 240) {
      path = '$path/.${name.substring(0, 224)}';
      name = name.substring(224);
    }
    return File('$path/$name');
  }

  @override
  Future<String?> read(String key) async {
    final file = await _file(key);
    try {
      return await file.readAsString();
    } on PathNotFoundException {
      return null;
    }
  }

  @override
  Future<void> replace(String key, String? value) async {
    final file = await _file(key);
    final temp = File('${file.path}.tmp');
    if (value == null) {
      for (final item in [file, temp]) {
        try {
          await item.delete();
        } on PathNotFoundException {/* already absent */}
      }
    } else {
      await file.parent.create(recursive: true);
      await temp.writeAsString(value, flush: true);
      await temp.rename(file.path);
    }
  }
}

String _uuid() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((n) => n.toRadixString(16).padLeft(2, '0')).join();
  return [
    hex.substring(0, 8),
    hex.substring(8, 12),
    hex.substring(12, 16),
    hex.substring(16, 20),
    hex.substring(20)
  ].join('-');
}

final _idPattern = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$');
final _versionPattern = RegExp(r'^[A-Za-z0-9._+-]{1,32}$');

final class _OpenState {
  final String id;
  final List<AppOpen> events;
  int sequence, until, retryAt;
  _OpenState(this.id, this.sequence, this.until, this.events,
      {this.retryAt = 0});

  factory _OpenState.read(String? raw) {
    if (raw == null) return _OpenState(_uuid(), 0, 0, []);
    if (raw.length > 131072) throw const FormatException();
    final parsed = jsonDecode(raw) as Json;
    final data = _OpenState(
        parsed['id'] as String,
        parsed['sequence'] as int,
        parsed['until'] as int,
        (parsed['events'] as List).cast<Json>().map(AppOpen._decode).toList(),
        retryAt: parsed['retryAt'] as int? ?? 0);
    if (!_idPattern.hasMatch(data.id) ||
        data.sequence < 1 ||
        data.sequence > 2147483647 ||
        data.events.length > 200) {
      throw const FormatException();
    }
    var last = 0;
    for (final e in data.events) {
      if (e.sequence <= last ||
          e.sequence > data.sequence ||
          (e.sequence == 1) != (e.initialRun != null) ||
          (e.appVersion != null && !_versionPattern.hasMatch(e.appVersion!)) ||
          (e.osMajor != null && (e.osMajor! < 1 || e.osMajor! > 999)))
        throw const FormatException();
      last = e.sequence;
    }
    return data;
  }
  String get encoded => jsonEncode({
        'id': id,
        'sequence': sequence,
        'until': until,
        if (retryAt > 0) 'retryAt': retryAt,
        'events': events.map((e) => e._fields).toList()
      });
}

/// Keep this controller for the life of the app. Forward only resumed and
/// hidden/paused transitions including the current state when enabling.
final class AppAnalytics {
  final _Transport _http;
  final String _appId;
  final AppAnalyticsStorage _storage;
  String? _version;
  int? _os;
  final AnalyticsAdapter? _adapter;
  MobileSdk? _automatic;
  bool _closed = false, _mustClear = false;
  final _changes = StreamController<AnalyticsStatus>.broadcast();
  AnalyticsStatus _status = const AnalyticsStatus(AnalyticsState.off);
  AnalyticsStatus get status => _status;
  Stream<AnalyticsStatus> get changes => _changes.stream;

  void _report(AnalyticsState state, {int? accepted, bool reset = false}) {
    if (_closed) return;
    _status = AnalyticsStatus(
        state, reset ? null : accepted ?? status.lastAcceptedSequence);
    _changes.add(status);
  }

  final DateTime Function() _clock;
  final void Function(AnalyticsIssue)? _onIssue;
  late final String _key;
  late final Duration _ttl;
  var _enabled = false, _visible = false;
  var _generation = 0, _failures = 0, _limit = 50;
  InitialRun _initial = InitialRun.unknown;
  _OpenState? _state;
  HttpClient? _request;
  Timer? _timer;
  Future<void> _writes = Future.value();
  Future<void>? _draining;

  AppAnalytics._(this._http, this._appId, this._storage, String? version,
      int? os, this._clock, this._onIssue, this._adapter)
      : _version = version != null && _versionPattern.hasMatch(version)
            ? version
            : null,
        _os = os != null && os >= 1 && os <= 999 ? os : null {
    final env = _http.config.environment;
    if (!['test', 'live'].contains(env) ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(_appId)) {
      throw ArgumentError('Expected an app ID and live or test environment');
    }
    _key = ['opens-v1', _http.origin.origin, _appId, _http.platform.name, env]
        .join('|');
    _ttl = Duration(days: env == 'test' ? 1 : 7);
  }

  void _issue(AnalyticsIssue issue) {
    try {
      _onIssue?.call(issue);
    } catch (_) {/* isolate host diagnostics */}
  }

  void _pause() {
    _enabled = false;
    _timer?.cancel();
    _request?.close(force: true);
    _request = null;
    _draining = null;
    _state = null;
    _failures = 0;
    _limit = 50;
    _generation++;
  }

  Future<void> _serial(FutureOr<void> Function() action) {
    final token = _generation;
    return _writes = _writes.then((_) async {
      if (_closed || token != _generation) return;
      try {
        await action();
      } catch (_) {
        if (token == _generation) {
          _pause();
          _report(_mustClear
              ? AnalyticsState.clearFailed
              : AnalyticsState.storageError);
          _issue(AnalyticsIssue.storage);
        }
      }
    });
  }

  Future<void> enable({InitialRun initialRun = InitialRun.unknown}) =>
      _serial(() async {
        if (_mustClear) return;
        if (_enabled) {
          if (_initial != initialRun) _issue(AnalyticsIssue.configuration);
          return;
        }
        _enabled = true;
        _report(AnalyticsState.waitingForForeground);
        _initial = initialRun;
        if (_visible) await _record();
      });

  Future<void> foreground() => _serial(() async {
        if (_visible) return;
        _visible = true;
        if (_enabled) await _record();
      });

  Future<void> background() => _serial(() {
        _visible = false;
        _timer?.cancel();
      });

  /// For a user-requested erasure before clearing. Never loads or creates an ID.
  Future<String?> installationIdForErasure() async {
    await _writes;
    return _enabled ? _state?.id : null;
  }

  /// Pause while consent is unresolved. Preserves the authorized queue.
  Future<void> suspendCollection() {
    if (!_closed && !_mustClear) {
      _pause();
      _visible = false;
      _report(AnalyticsState.awaitingConsent);
    }
    return _writes;
  }

  Future<void> disableAndClear() {
    if (_closed) throw StateError('App analytics owner is closed');
    _pause();
    _visible = false;
    _mustClear = true;
    final token = _generation;
    final clear = _writes.then((_) async {
      try {
        await _storage.replace(_key, null);
      } catch (_) {
        try {
          await _storage.replace(_key, 'revoked');
        } catch (_) {
          // The host must also keep its own permission set to denied.
        }
        throw StateError('Could not clear app analytics');
      }
      if (token == _generation) {
        _mustClear = false;
        _report(AnalyticsState.denied, reset: true);
      }
    });
    _writes = clear.catchError((Object _) {
      if (token != _generation) return;
      _pause();
      _report(AnalyticsState.clearFailed, reset: true);
      _issue(AnalyticsIssue.storage);
    });
    return clear;
  }

  /// Release the writer after all consumers finish. Preserve the offline queue.
  Future<void> close() async {
    if (_mustClear)
      throw StateError('Retry clearing before closing app analytics');
    if (_closed) return;
    _closed = true;
    _pause();
    await _writes;
    DeepLinks._controllers.remove(_key);
    await _changes.close();
  }

  bool _expire(_OpenState data) {
    final before = data.events.length;
    final oldest = _clock().subtract(_ttl);
    data.events.removeWhere((e) => !e.occurredAt.isAfter(oldest));
    if (before != data.events.length) _issue(AnalyticsIssue.dropped);
    return before != data.events.length;
  }

  Future<void> _record() async {
    final token = _generation;
    if (_state == null) {
      final raw = await _storage.read(_key);
      if (token != _generation) return;
      if (raw == 'revoked') {
        _mustClear = true;
        throw const FormatException();
      }
      if (_adapter != null) {
        try {
          final info = await _adapter.metadata();
          final version = info.appVersion;
          final os = info.osMajor;
          if (version != null && _versionPattern.hasMatch(version))
            _version = version;
          if (os != null && os > 0 && os <= 999) _os = os;
        } catch (_) {/* Optional metadata. */}
      }
      if (token != _generation) return;
      _state = _OpenState.read(raw);
    }
    final data = _state!;
    if (token != _generation) return;
    final date = _clock().toUtc();
    if (date.millisecondsSinceEpoch < data.until) {
      _report(AnalyticsState.limited);
      return;
    }
    _expire(data);
    if (data.events.length == 200) {
      data.events.removeAt(data.events.first.sequence == 1 ? 1 : 0);
      _issue(AnalyticsIssue.dropped);
    }
    if (data.sequence >= 2147483647) throw const FormatException();
    data.sequence++;
    data.events.add(AppOpen(
        sequence: data.sequence,
        occurredAt: date,
        initialRun: data.sequence == 1 ? _initial : null,
        appVersion: _version,
        osMajor: _os));
    await _storage.replace(_key, data.encoded);
    if (token == _generation) {
      _report(AnalyticsState.queued);
      unawaited(flush());
    }
  }

  /// Retry after connectivity returns. Preserves server backoff.
  Future<void> flush() {
    final token = _generation;
    return _draining ??= _drain(token).whenComplete(() {
      if (token == _generation) _draining = null;
    });
  }

  Future<void> _drain(int token) async {
    while (token == _generation) {
      AppEventsRequest? next;
      await _serial(() async {
        final data = _state;
        if (!_enabled || !_visible || data == null) return;
        if (_expire(data)) await _storage.replace(_key, data.encoded);
        if (data.events.isEmpty || token != _generation) return;
        _timer?.cancel();
        final wait =
            max(data.retryAt, data.until) - _clock().millisecondsSinceEpoch;
        if (wait > 0) {
          _report(data.until > _clock().millisecondsSinceEpoch
              ? AnalyticsState.limited
              : AnalyticsState.retrying);
          _timer = Timer(Duration(milliseconds: wait), flush);
          return;
        }
        next = AppEventsRequest(
            appId: _appId,
            installationId: data.id,
            events: data.events.take(_limit).toList());
      });
      final batch = next;
      if (batch == null || token != _generation) return;
      ShortifyException? error;
      try {
        final response = await _http.send(
            'app-events', batch._fields, AppEventsReceipt._,
            expectedStatus: 202, onClient: (client) => _request = client);
        final accepted = response.data.accepted;
        if (accepted.length != batch.events.length ||
            accepted.indexed.any((row) =>
                row.$2.sequence != batch.events[row.$1].sequence ||
                !['queued', 'duplicate'].contains(row.$2.status)))
          throw const FormatException();
      } on ShortifyException catch (e) {
        error = e;
      } catch (_) {
        error = const ShortifyException('transport_error', 'Upload failed');
      }
      if (token != _generation) return;
      _request = null;
      await _serial(() => _acknowledge(token, batch.events, error));
    }
  }

  Future<void> _acknowledge(
      int token, List<AppOpen> batch, ShortifyException? error) async {
    final data = _state;
    if (data == null) return;
    var remove = batch;
    if (error != null) {
      final status = error.status;
      final details = error.details;
      final indexes = details is Json ? details['indexes'] : null;
      if (status == 403 && error.code == 'app_analytics_disabled') {
        data.events.clear();
        data.retryAt = 0;
        await _storage.replace(_key, data.encoded);
        if (token == _generation) {
          _pause();
          _report(AnalyticsState.serverDisabled);
          _issue(AnalyticsIssue.paused);
        }
        return;
      } else if (status == 429 && error.code == 'app_analytics_limit') {
        data.until = _clock().millisecondsSinceEpoch +
            min(604800, max(1, error.retryAfter ?? 3600)) * 1000;
      } else if (status == 413) {
        if (batch.length > 1) {
          _limit = batch.length ~/ 2;
          return;
        }
      } else if ((status == 400 || status == 409) &&
          indexes is List &&
          indexes.isNotEmpty &&
          indexes.every((v) => v is int && v >= 0 && v < batch.length)) {
        remove = indexes.cast<int>().map((index) => batch[index]).toList();
      } else if (status == 0 ||
          status >= 500 ||
          status == 408 ||
          status == 429 ||
          (status >= 200 && status < 300)) {
        final delay = 5000 << min(8, _failures++);
        data.retryAt = _clock().millisecondsSinceEpoch +
            max(min(604800, error.retryAfter ?? 0) * 1000,
                min(900000, delay + Random().nextInt(delay ~/ 2)));
        await _storage.replace(_key, data.encoded);
        return;
      } else {
        _pause();
        _report(status == 401 || status == 403
            ? AnalyticsState.invalidCredentials
            : AnalyticsState.paused);
        _issue(AnalyticsIssue.paused);
        return;
      }
      _issue(AnalyticsIssue.dropped);
    }
    final ids = remove.map((v) => v.sequence).toSet();
    data.events.removeWhere((v) => ids.contains(v.sequence));
    _failures = data.retryAt = 0;
    _limit = 50;
    await _storage.replace(_key, data.encoded);
    if (token != _generation) return;
    if (data.until > _clock().millisecondsSinceEpoch) {
      _report(AnalyticsState.limited);
    } else if (error == null) {
      _report(
          data.events.isEmpty ? AnalyticsState.accepted : AnalyticsState.queued,
          accepted: batch.last.sequence);
    } else if (data.events.isEmpty) {
      _report(AnalyticsState.paused);
    }
  }
}
