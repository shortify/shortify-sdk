/// Shortify native clients for Android and iOS. Uses only dart:io.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

part 'src/app_analytics.dart';
part 'src/initialize.dart';
part 'src/models.dart';
part 'src/http.dart';

/// Shared short-link and app actions. No requests or storage until called.
sealed class LinkClient {
  final _Transport _http;
  LinkClient._(this._http);

  Future<Response<ResolvedLink>> resolve(LinkRef link) => _http.send(
      'resolve', link._fields, (data) => ResolvedLink._(data['link'] as Json));

  /// Filters OS handoffs. The application decides how to navigate.
  Future<ResolvedLink?> handleLink(Uri incoming, {required String host}) async {
    if (incoming.scheme != 'https' ||
        incoming.userInfo.isNotEmpty ||
        incoming.authority.contains('@') ||
        incoming.host.isEmpty ||
        incoming.host != host.toLowerCase() ||
        incoming.port != 443 ||
        incoming.pathSegments.any((v) => v.contains('\\'))) {
      return null;
    }
    final clean =
        Uri(scheme: 'https', host: incoming.host, path: incoming.path);
    return (await resolve(LinkRef.url(clean))).data;
  }

  Future<Response<Click>> click(LinkRef link,
          {String? sessionId, String? installId, String? deviceId}) =>
      _http.send(
          'click',
          {
            ...link._fields,
            if (sessionId != null) 'sessionId': sessionId,
            if (installId != null) 'installId': installId,
            if (deviceId != null) 'deviceId': deviceId,
          },
          Click._);

  Future<Response<List<AcceptedEvent>>> publish(List<CustomerEvent> events) {
    if (events.isEmpty || events.length > 50) {
      throw ArgumentError('Send 1 to 50 events at a time');
    }
    return _http.send(
        'events',
        {'events': events.map((v) => v._fields).toList()},
        (data) => (data['accepted'] as List)
            .cast<Json>()
            .map(AcceptedEvent._)
            .toList());
  }

  Future<Response<List<AcceptedEvent>>> track(String name, EventContext context,
          {String? eventId, Json? properties}) =>
      publish([
        CustomerEvent(name, context, eventId: eventId, properties: properties)
      ]);
}

/// For active workspace short links. Supply a Short-link Client Key.
final class ShortLinks extends LinkClient {
  ShortLinks(String clientKey, {ShortifyConfig config = const ShortifyConfig()})
      : super._(_Transport(clientKey, config, deep: false));
}

/// For links belonging to a single registered app. Supply its App API Key.
final class DeepLinks extends LinkClient {
  static final _controllers = <String, AppAnalytics>{};

  /// Dormant until enabled. Use one storage owner per app and environment.
  AppAnalytics appAnalytics({
    required String appId,
    required AppAnalyticsStorage storage,
    String? appVersion,
    int? osMajor,
    DateTime Function()? clock,
    void Function(AnalyticsIssue)? onIssue,
  }) =>
      _claim(appId, storage, appVersion, osMajor, clock, onIssue, null);

  AppAnalytics _claim(
      String appId,
      AppAnalyticsStorage storage,
      String? appVersion,
      int? osMajor,
      DateTime Function()? clock,
      void Function(AnalyticsIssue)? onIssue,
      AnalyticsAdapter? adapter) {
    final candidate = AppAnalytics._(_http, appId, storage, appVersion, osMajor,
        clock ?? DateTime.now, onIssue, adapter);
    final existing = _controllers[candidate._key];
    if (existing != null) {
      if (existing._http._key != _http._key ||
          existing._http.config.timeout != _http.config.timeout ||
          !identical(existing._storage, storage) ||
          !identical(existing._adapter, adapter)) {
        throw StateError('Use one key, storage and lifecycle mode per app');
      }
      return existing;
    }
    return _controllers[candidate._key] = candidate;
  }

  Future<Response<AppEventsReceipt>> recordAppEvents(AppEventsRequest batch) =>
      _http.send('app-events', batch._fields, AppEventsReceipt._,
          expectedStatus: 202);

  DeepLinks(String appKey, {ShortifyConfig config = const ShortifyConfig()})
      : super._(_Transport(appKey, config, deep: true));

  Future<Response<ResolvedLink>> resolveKey(String key) =>
      resolve(LinkRef._({'key': key}));

  Future<Response<Click>> clickKey(String key,
          {String? sessionId, String? installId, String? deviceId}) =>
      click(LinkRef._({'key': key}),
          sessionId: sessionId, installId: installId, deviceId: deviceId);

  /// Redeems one touch. Do not also call firstOpen for the same touch.
  Future<Response<DeferredLink>> deferred(Attribution attribution) =>
      _http.send('deferred', attribution._fields, DeferredLink._);

  Future<Response<FirstOpen>> firstOpen(
      {Attribution? attribution,
      LinkRef? link,
      OpenType eventType = OpenType.firstOpen,
      String? installId,
      String? sessionId,
      String? externalUserId}) {
    if (attribution == null && link == null) {
      throw ArgumentError('Supply attribution or an explicit link');
    }
    return _http.send(
        'first-open',
        {
          'eventType':
              eventType == OpenType.firstOpen ? 'first_open' : 'install',
          if (installId != null) 'installId': installId,
          if (sessionId != null) 'sessionId': sessionId,
          if (externalUserId != null) 'externalUserId': externalUserId,
          ...?link?._fields,
          ...?attribution?._fields,
        },
        FirstOpen._);
  }
}
