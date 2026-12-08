// A preview of the «Перегляд» panel of a long series on a phone held sideways (not a check: it runs only with
// PREVIEW=1 and writes test/preview/remote_panel_<TAG>_*.png).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/services/episode_guide.dart';
import 'package:miki_miki/services/ui_theme_service.dart';
import 'package:miki_miki/utils/platform_info.dart';
import 'package:miki_miki/widgets/remote_panel.dart';

import 'support/fakes.dart';
import 'support/remote_fakes.dart';

final Map<String, String> _env = Platform.environment;
final bool kPreview = _env['PREVIEW'] == '1';

class _Guide extends EpisodeGuideService {
  _Guide() : super(persist: false, malId: (_) async => null);

  @override
  EpisodeGuide? peek(String animeKey, int from, int to) => null;

  @override
  Future<EpisodeGuide?> load(String animeKey, int from, int to) async => EpisodeGuide(1, {
        for (var n = from; n <= to; n++)
          n: GuideEpisode(n, en: 'Серія $n', aired: DateTime.utc(2026, 4, 8).add(Duration(days: 7 * (n - 1))), still: '${EpisodeGuideService.stills}/s$n.jpg', runtime: 24),
      });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (kPreview) await loadTestFonts();
  });

  testWidgets('long series, sideways', (tester) async {
    if (!kPreview) return;
    uiTheme.setThemeMode('dark');
    AppPlatform.debugMobile = true;
    addTearDown(() => AppPlatform.debugMobile = null);
    EpisodeGuideService.instance = _Guide();
    tester.view.devicePixelRatio = 2.61;
    tester.view.physicalSize = const Size(416 * 2.61, 515 * 2.61);
    addTearDown(tester.view.reset);
    final rig = Rig(episodes: [for (var i = 1; i <= 219; i++) i], openTimeout: const Duration(seconds: 30));
    await tester.runAsync(() => rig.driver.start(rig.launch(epKey: '148')));
    rig.started();
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: uiTheme.bgSurface,
        body: ListenableBuilder(
          listenable: rig.driver,
          builder: (context, _) => RemotePanelBody(scale: 1, driver: rig.driver, sheet: true, onEpisodeSelected: (_) {}, onClose: () {}),
        ),
      ),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    await settle();
    final tag = _env['TAG'] ?? 'now';
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('preview/remote_panel_${tag}_opened.png'));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 20000));
    await settle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('preview/remote_panel_${tag}_top.png'));
    rig.driver.stop();
  });
}
