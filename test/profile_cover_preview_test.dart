// A preview of the profile card's cover on a phone (Pixel 8 Pro: 1344 px wide at DPR 2.61) with a real 1500×500 Hikka
// cover. Not a check: it runs only with PREVIEW=1 and writes test/preview/profile_cover_<VARIANT>.png
// (PREVIEW=1 VARIANT=now COVER=… AVATAR=… [SCALE=1.15] flutter test --update-goldens test/profile_cover_preview_test.dart).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/models/hikka_profile_models.dart';
import 'package:miki_miki/models/hikka_user_models.dart';
import 'package:miki_miki/services/hikka_images.dart';
import 'package:miki_miki/services/ui_theme_service.dart';
import 'package:miki_miki/utils/platform_info.dart';
import 'package:miki_miki/widgets/hikka/hikka_user_profile.dart';

import 'support/fakes.dart';

final Map<String, String> _env = Platform.environment;
final bool kPreview = _env['PREVIEW'] == '1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (kPreview) await loadTestFonts();
  });

  testWidgets('profile cover', (tester) async {
    if (!kPreview) return;
    final cover = File(_env['COVER']!).readAsBytesSync();
    final avatar = File(_env['AVATAR']!).readAsBytesSync();
    final dir = Directory.systemTemp.createTempSync('cover');
    addTearDown(() => dir.deleteSync(recursive: true));
    HikkaImageStore.instance = HikkaImageStore(dir: dir, fetcher: (url) async => url.contains('/cover/') ? cover : avatar);
    uiTheme.setThemeMode('dark');
    AppPlatform.debugMobile = true;
    addTearDown(() => AppPlatform.debugMobile = null);
    tester.view.devicePixelRatio = 2.61;
    tester.view.physicalSize = const Size(1344, 2100);
    addTearDown(tester.view.reset);

    const user = HikkaUser(
      username: 'ZEDDY',
      role: 'moderator',
      description: 'Повелитель туалетних мух',
      cover: 'https://cdn.hikka.io/uploads/ZEDDY/cover/1.jpg',
      avatar: 'https://cdn.hikka.io/uploads/ZEDDY/avatar/1.jpg',
      created: 1705190224,
      links: [HikkaUserLink(url: 'https://t.me/x', text: 'Telegram', icon: 'telegram')],
    );
    final watch = HikkaWatchStats.fromJson({'duration': 215108, 'completed': 489, 'watching': 23, 'planned': 68, 'dropped': 77, 'on_hold': 18});
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: uiTheme.bgPrimary,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
            child: HikkaProfileCard(user: user, scale: double.tryParse(_env['SCALE'] ?? '') ?? 1, follow: const HikkaFollowStats(followers: 42, following: 60), watch: watch),
          ),
        ),
      ),
    ));
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('preview/profile_cover_${_env['VARIANT'] ?? 'now'}.png'));
  });
}
