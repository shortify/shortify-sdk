part of '../shortify.dart';

typedef Json = Map<String, Object?>;

enum NativePlatform { android, ios }

enum OpenType { firstOpen, install }

final class ShortifyConfig {
  final String baseUrl;
  final String environment;
  final Duration timeout;

  /// Defaults to Android or iOS at runtime. Override in platform tests.
  final NativePlatform? platform;
  const ShortifyConfig({
    this.baseUrl = 'https://api.shortify.com',
    this.environment = 'live',
    this.timeout = const Duration(seconds: 10),
    this.platform,
  });
}

final class ShortifyException implements Exception {
  final String code;
  final String message;
  final int status;
  final String? requestId;
  final int? retryAfter;
  final Object? details;
  const ShortifyException(
    this.code,
    this.message, {
    this.status = 0,
    this.requestId,
    this.retryAfter,
    this.details,
  });
  @override
  String toString() =>
      'ShortifyException($code, $status, $requestId): $message';
}

final class Response<T> {
  final T data;
  final String requestId;
  const Response._(this.data, this.requestId);
}

final class LinkRef {
  final Json _fields;
  LinkRef._(this._fields);
  LinkRef.id(String id) : this._({'linkId': id});
  LinkRef.url(Uri url) : this._({'shortLink': url.toString()});
  LinkRef.path(String domain, String key)
      : this._({'domain': domain, 'key': key});
}

final class EventContext {
  final Json _fields;
  EventContext.link(String id) : _fields = {'linkId': id};
  EventContext.click(String id) : _fields = {'clickId': id};
  EventContext.attribution(String id) : _fields = {'attributionId': id};
}

final class Attribution {
  final Json _fields;
  Attribution.id(String id) : _fields = {'attributionId': id};
  Attribution.click(String id) : _fields = {'clickId': id};
  Attribution.install(String id) : _fields = {'installId': id};
  Attribution.session(String id) : _fields = {'sessionId': id};
  Attribution.device(String id) : _fields = {'deviceId': id};
  Attribution.playReferrer(String raw) : _fields = {'installReferrer': raw};
}

final class CustomerEvent {
  final Json _fields;
  CustomerEvent(String name, EventContext context,
      {String? eventId,
      Json? properties,
      String? installId,
      String? sessionId,
      String? externalUserId})
      : _fields = {
          'name': name,
          ...context._fields,
          if (eventId != null) 'eventId': eventId,
          if (properties != null) 'properties': properties,
          if (installId != null) 'installId': installId,
          if (sessionId != null) 'sessionId': sessionId,
          if (externalUserId != null) 'externalUserId': externalUserId,
        } {
    if (properties != null &&
        (properties.length > 50 ||
            properties.values
                .any((v) => v is! String && v is! num && v is! bool))) {
      throw ArgumentError(
          'Use at most 50 string, boolean or numeric properties');
    }
  }
}

final class AcceptedEvent {
  final String eventId;
  final String status;
  AcceptedEvent._(Json json)
      : eventId = json['eventId'] as String,
        status = json['status'] as String;
}

final class ResolvedLink {
  final String linkId, shortLink, domain, key, url, linkType;
  final String? deepLinkAppId;
  final Json? objects;
  ResolvedLink._(Json json)
      : linkId = json['linkId'] as String,
        shortLink = json['shortLink'] as String,
        domain = json['domain'] as String,
        key = json['key'] as String,
        url = json['url'] as String,
        linkType = json['linkType'] as String,
        deepLinkAppId = json['deepLinkAppId'] as String?,
        objects = json['objects'] as Json?;
}

ResolvedLink? _deferred(Json json) => json['deferredDeepLink'] == null
    ? null
    : ResolvedLink._(json['deferredDeepLink'] as Json);

final class Click {
  final String clickId, attributionId, sessionId, expiresAt;
  final bool eligible;
  final String? installId;
  final ResolvedLink? deferredDeepLink;
  Click._(Json json)
      : clickId = json['clickId'] as String,
        attributionId = json['attributionId'] as String,
        sessionId = json['sessionId'] as String,
        expiresAt = json['expiresAt'] as String,
        eligible = json['eligible'] as bool,
        installId = json['installId'] as String?,
        deferredDeepLink = _deferred(json);
}

final class DeferredLink {
  final bool matched;
  final ResolvedLink? deferredDeepLink;
  DeferredLink._(Json json)
      : matched = json['matched'] as bool,
        deferredDeepLink = _deferred(json);
}

final class FirstOpen {
  final String openId;
  final bool matched;
  final ResolvedLink? deferredDeepLink;
  FirstOpen._(Json json)
      : openId = json['openId'] as String,
        matched = json['matched'] as bool,
        deferredDeepLink = _deferred(json);
}
