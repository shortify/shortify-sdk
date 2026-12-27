import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shortify_flutter/shortify_flutter.dart';

import 'config.dart';
import 'links.dart';

const permissionKey = 'opens-test-$analyticsAppId';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MobileSdk? sdk;
  var consent = Consent.unknown;
  if (analyticsAppId.isNotEmpty && !appKey.endsWith('_replace_me')) {
    try {
      final saved = await SharedPreferencesAsync().getString(permissionKey);
      if (saved == 'granted') consent = Consent.granted;
      if (saved == 'denied') consent = Consent.denied;
    } catch (_) {
      /* Wait for a decision. Preserve any offline queue. */
    }
    sdk = Shortify.initialize(
      appId: analyticsAppId,
      appKey: appKey,
      config: const ShortifyConfig(environment: 'test'),
      analytics: AnalyticsOptions(
        autoTrackOpens: true,
        consent: consent,
        initialRun: InitialRun.unknown,
      ),
    );
  }
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Lab(sdk: sdk, consent: consent),
    ),
  );
}

const ink = Color(0xff103e33);
const accent = Color(0xff145e49);
const tag = TextStyle(
  fontSize: 12,
  letterSpacing: 1.6,
  fontWeight: FontWeight.bold,
  color: Color(0xff47645b),
);
const value = TextStyle(
  color: accent,
  fontWeight: FontWeight.bold,
  fontSize: 16,
);

class Lab extends StatefulWidget {
  final MobileSdk? sdk;
  final Consent consent;
  const Lab({super.key, this.sdk, this.consent = Consent.unknown});
  @override
  State<Lab> createState() => _LabState();
}

class _LabState extends State<Lab> {
  StreamSubscription<AnalyticsStatus>? observation;
  late bool collecting;
  bool updating = false;

  Future<void> setCollection(bool allowed) async {
    final sdk = widget.sdk;
    if (updating || sdk == null) return;
    setState(() => updating = true);
    try {
      final preferences = SharedPreferencesAsync();
      if (allowed) {
        if (sdk.status.state == AnalyticsState.clearFailed) {
          throw StateError('Clear pending');
        }
        await preferences.setString(permissionKey, 'granted');
        if (!await sdk.setConsent(Consent.granted)) {
          throw StateError('Grant failed');
        }
        collecting = true;
      } else {
        collecting = false;
        final cleared = sdk.setConsent(Consent.denied);
        await preferences.setString(permissionKey, 'denied');
        if (!await cleared) throw StateError('Clear failed');
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => state.warning = 'Could not save permission or clear storage. Retry before enabling.',
        );
      }
    } finally {
      if (mounted) setState(() => updating = false);
    }
  }

  Receipt state = Receipt();
  late final StreamSubscription<String> links;
  Future<void> queue = Future.value();
  @override
  void initState() {
    super.initState();
    collecting = widget.consent == Consent.granted;
    observation = widget.sdk?.changes.listen((_) {
      if (mounted) setState(() {});
    });
    queue = checkHandoff();
    // This stream delivers both launch and foreground links.
    links = AppLinks().stringLinkStream.listen(
      (url) => enqueue(url),
      onError: (_) => show(Receipt()..warning = 'Could not read link'),
    );
  }

  Future<void> checkHandoff() async {
    try {
      if (testAnalytics &&
          (Platform.isAndroid || iosClick.isNotEmpty) &&
          await AppLinks().getInitialLinkString() == null) {
        await restore(show);
      }
    } catch (_) {
      show(Receipt()..warning = 'Could not check first open');
    }
  }

  void show(Receipt receipt) {
    if (mounted) setState(() => state = receipt);
  }

  void enqueue(String url, {bool manual = false}) {
    queue = queue
        .then((_) => visit(url, show, manual: manual))
        .catchError(
          (Object _) => show(Receipt()..warning = 'Link unavailable'),
        );
  }

  @override
  void dispose() {
    unawaited(observation?.cancel());
    links.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = {
      'Link resolution': state.resolution,
      'Click': state.click,
      'First open': state.first,
      'Product view': state.event,
    };
    return Scaffold(
      backgroundColor: const Color(0xfff5f5ed),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(23),
          children: [
            Text(
              'SHORTIFY   /   FLUTTER   ·   ${Platform.operatingSystem.toUpperCase()}',
              style: tag,
            ),
            const SizedBox(height: 12),
            const Text(
              'Link lab',
              style: TextStyle(
                fontSize: 42,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.8,
                color: ink,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: ink,
                borderRadius: BorderRadius.circular(26),
              ),
              child: Stack(
                children: [
                  Positioned(
                    right: -9,
                    top: 45,
                    child: Container(
                      width: 126,
                      height: 126,
                      decoration: BoxDecoration(
                        color: state.sku == 'mint'
                            ? const Color(0xff62d7b6)
                            : const Color(0xffc7ed79),
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(126),
                          bottomRight: Radius.circular(126),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 24, 90, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          state.source,
                          style: const TextStyle(
                            color: Color(0xffceef92),
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 36),
                        Text(
                          teas[state.sku] ?? 'Tea shop',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 28,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          state.sku == null
                              ? 'Open a product link'
                              : 'Product   /   ${state.sku}',
                          style: const TextStyle(color: Color(0xffc0dacb)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 25),
            const Text('SESSION RECEIPT', style: tag),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                children: [
                  for (final row in rows.entries) ...[
                    if (row.key != rows.keys.first)
                      const Divider(height: 1, color: Color(0xffe6ebe6)),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              row.key,
                              style: const TextStyle(fontSize: 16, color: ink),
                            ),
                          ),
                          Flexible(
                            child: Text(
                              row.value,
                              style: value,
                              textAlign: TextAlign.end,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (state.warning != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  state.warning!,
                  style: const TextStyle(color: Color(0xffa23720)),
                ),
              ),
            const SizedBox(height: 16),
            Row(
              spacing: 10,
              children: [
                for (final tea in teas.entries)
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        backgroundColor: const Color(0xffe0ecda),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                        ),
                      ),
                      onPressed: () =>
                          enqueue('https://$host/${tea.key}', manual: true),
                      child: Text(tea.value, style: value),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              testAnalytics
                  ? 'External links send test analytics.'
                  : 'Link analytics are off.',
              style: const TextStyle(color: Color(0xff456055), height: 1.5),
            ),
            if (widget.sdk case final sdk?) ...[
              const SizedBox(height: 12),
              Text('App opens · Test', style: value),
              const Text(
                'Share a random installation ID and foreground opens for this test. Stop to clear the local queue.',
              ),
              Text('Delivery · ${sdk.status.state.name}'),
              Text(
                'Last accepted sequence · ${sdk.status.lastAcceptedSequence ?? '—'}',
              ),
              if (collecting)
                TextButton(
                  onPressed: updating ? null : sdk.retry,
                  child: const Text('Retry delivery'),
                ),
              TextButton(
                onPressed:
                    updating || sdk.status.state == AnalyticsState.clearFailed
                    ? null
                    : () => setCollection(!collecting),
                child: Text(collecting ? 'Stop and clear' : 'Allow test opens'),
              ),
              if (!collecting)
                TextButton(
                  onPressed: updating ? null : () => setCollection(false),
                  child: const Text('Clear any saved opens'),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
