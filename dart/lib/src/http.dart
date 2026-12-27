part of '../shortify.dart';

NativePlatform _device() {
  if (Platform.isAndroid) return NativePlatform.android;
  if (Platform.isIOS) return NativePlatform.ios;
  throw UnsupportedError('Shortify mobile requires iOS or Android');
}

final class _Transport {
  final String _key;
  final ShortifyConfig config;
  final NativePlatform platform;
  final Uri origin;
  final bool deep;

  _Transport(this._key, this.config, {required this.deep})
      : origin = Uri.parse(config.baseUrl),
        platform = config.platform ?? _device() {
    final prefixes = deep
        ? ['pk_app_live_', 'sk_app_', 'sk_deep_']
        : ['pk_live_', 'sk_mobile_'];
    if (!prefixes.any((prefix) =>
            _key.length > prefix.length && _key.startsWith(prefix)) ||
        _key.codeUnits.any((c) => c < 33 || c > 126)) {
      throw ArgumentError('Wrong Shortify client key');
    }
    final local = ['localhost', '127.0.0.1', '::1'].contains(origin.host);
    if (!(origin.scheme == 'https' || (local && origin.scheme == 'http')) ||
        origin.host.isEmpty ||
        origin.authority.contains('@') ||
        origin.hasQuery ||
        origin.hasFragment ||
        !['', '/'].contains(origin.path) ||
        config.timeout <= Duration.zero ||
        config.environment.isEmpty ||
        config.environment.codeUnits.any((c) => c < 33 || c > 126)) {
      throw ArgumentError('Check HTTPS origin, environment and timeout');
    }
  }

  Future<Response<T>> send<T>(String action, Json body, T Function(Json) decode,
      {int? expectedStatus, void Function(HttpClient)? onClient}) async {
    final path = deep ? 'deep-links' : 'short-links';
    final url = origin.replace(path: '/v1/client/$path/$action');
    // Isolate requests from application cookies. Closing on timeout also aborts a pending socket.
    final client = HttpClient()..connectionTimeout = config.timeout;
    try {
      onClient?.call(client);
      return await _post(client, url, body, decode, expectedStatus)
          .timeout(config.timeout);
    } on TimeoutException {
      throw const ShortifyException('timeout', 'Shortify request timed out');
    } on IOException {
      throw const ShortifyException(
          'transport_error', 'Shortify request failed');
    } finally {
      client.close(force: true);
    }
  }

  Future<Response<T>> _post<T>(HttpClient client, Uri url, Json body,
      T Function(Json) decode, int? expectedStatus) async {
    final request = await client.postUrl(url);
    request.followRedirects = false;
    request.headers
      ..contentType = ContentType.json
      ..set('Accept', 'application/json')
      ..set('api-key', _key)
      ..set('x-shortify-sdk-name', 'shortify-dart')
      ..set('x-shortify-sdk-version', '0.2.1')
      ..set('x-shortify-platform', platform.name)
      ..set('x-shortify-environment', config.environment);
    request.add(utf8.encode(jsonEncode(body)));
    final response = await request.close();
    final status = response.statusCode;
    var id = response.headers.value('x-request-id');
    final retry = int.tryParse(response.headers.value('retry-after') ?? '');
    ShortifyException invalid() =>
        ShortifyException('invalid_response', 'Invalid Shortify response',
            status: status, requestId: id, retryAfter: retry);
    try {
      final data =
          jsonDecode(await response.transform(utf8.decoder).join()) as Json;
      id = data['requestId'] as String? ?? id;
      if (data['success'] == false) {
        final error = data['error'] as Json;
        throw ShortifyException(
            error['code'] as String, error['message'] as String,
            status: status,
            requestId: id,
            retryAfter: retry,
            details: error['details']);
      }
      if (status < 200 ||
          status >= 300 ||
          (expectedStatus != null && status != expectedStatus) ||
          data['success'] != true ||
          id == null) throw invalid();
      return Response._(decode(data['data'] as Json), id);
    } on FormatException {
      throw invalid();
    } on TypeError {
      throw invalid();
    }
  }
}
