import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shortify/shortify.dart';

import 'config.dart';
import 'links.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(debugShowCheckedModeBanner: false, home: Lab()));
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
  const Lab({super.key});
  @override
  State<Lab> createState() => _LabState();
}

class _LabState extends State<Lab> {
  AppAnalytics? opens;
  AppLifecycleListener? lifecycle;
  bool collecting = false;
  bool updating = false;

  Future<void> setCollection(bool allowed) async {
    if (updating || analyticsAppId.isEmpty) return;
    setState(() => updating = true);
    try {
      final analytics = opens ??=
          DeepLinks(
            appKey,
            config: const ShortifyConfig(environment: 'test'),
          ).appAnalytics(
            appId: analyticsAppId,
            storage: AppAnalyticsFileStorage(() async {
              final path = await const MethodChannel('shortify/play')
                  .invokeMethod<String>('analyticsDirectory');
              if (path == null || path.isEmpty) {
                throw StateError('Missing private directory');
              }
              return Directory(path);
            }),
            onIssue: (issue) {
              if (mounted) {
                setState(() => state.warning = 'App analytics · ${issue.name}');
              }
            },
          );
      lifecycle?.dispose();
      lifecycle = null;
      if (allowed) {
        // This example cannot prove an install, so the default is unknown.
        await analytics.enable();
        if (!mounted) return;
        void changed(AppLifecycleState phase) {
          if (phase == AppLifecycleState.resumed) {
            unawaited(analytics.foreground());
          }
          if (phase == AppLifecycleState.hidden ||
              phase == AppLifecycleState.paused) {
            unawaited(analytics.background());
          }
        }

        lifecycle = AppLifecycleListener(onStateChange: changed);
        final phase = WidgetsBinding.instance.lifecycleState;
        if (phase != null) changed(phase);
      } else {
        await analytics.disableAndClear();
      }
      if (mounted) setState(() => collecting = allowed);
    } catch (_) {
      if (mounted) {
        setState(() => state.warning = 'Could not change app analytics');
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
    lifecycle?.dispose();
    unawaited(opens?.background());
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
            if (analyticsAppId.isNotEmpty &&
                !appKey.endsWith('_replace_me')) ...[
              const SizedBox(height: 12),
              Text('App opens · Test', style: value),
              const Text(
                'Share a random installation ID and foreground opens for this test. Stop to clear the local queue.',
              ),
              TextButton(
                onPressed: updating ? null : () => setCollection(!collecting),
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
