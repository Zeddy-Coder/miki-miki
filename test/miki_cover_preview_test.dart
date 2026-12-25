// A preview of the Miki Miki profile card with its own banner over the whole card (phone, Pixel 8 Pro). Not a check:
// it runs only with PREVIEW=1 and writes test/preview/miki_cover_<VARIANT>.png
// (PREVIEW=1 VARIANT=now COVER=<4:5 jpg> AVATAR=<jpg> flutter test --update-goldens test/miki_cover_preview_test.dart).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/models/hikka_profile_models.dart';
import 'package:miki_miki/models/hikka_user_models.dart';
import 'package:miki_miki/models/miki_profile_models.dart';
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

  testWidgets('miki cover', (tester) async {
    if (!kPreview) return;
    final cover = File(_env['COVER']!).readAsBytesSync();
    final avatar = File(_env['AVATAR']!).readAsBytesSync();
    final dir = Directory.systemTemp.createTempSync('cover');
    addTearDown(() => dir.deleteSync(recursive: true));
    HikkaImageStore.instance = HikkaImageStore(dir: dir, fetcher: (url) async => url.contains('cover') ? cover : avatar);
    uiTheme.setThemeMode('dark');
    AppPlatform.debugMobile = true;
    addTearDown(() => AppPlatform.debugMobile = null);
    tester.view.devicePixelRatio = 2.61;
    tester.view.physicalSize = const Size(1344, 2300);
    addTearDown(tester.view.reset);

    const me = MikiUser(
      uid: 'u1',
      handle: 'zeddy',
      name: 'Zeddy',
      bio: 'Дивлюсь усе з озвученням. Пишу Miki Miki.',
      links: [MikiLink(title: 'GitHub', url: 'https://github.com/Zeddy-Coder'), MikiLink(title: 'Telegram', url: 'https://t.me/x')],
      avatar: 'https://firebasestorage.googleapis.com/v0/b/x/o/profiles%2Fu1%2Favatar-1.webp?alt=media',
      cover: 'https://firebasestorage.googleapis.com/v0/b/x/o/profiles%2Fu1%2Fcover-1.webp?alt=media',
      followers: 3,
      following: 1,
      createdAt: 1700000000000,
      role: MikiRole.admin,
    );
    final watch = HikkaWatchStats.fromJson({'duration': 215108, 'completed': 489, 'watching': 23, 'planned': 68, 'dropped': 77, 'on_hold': 18});
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: uiTheme.bgPrimary,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
            child: HikkaProfileCard(
              user: me.toCardUser(),
              scale: 1,
              handle: me.handle,
              sincePrefix: 'У Miki Miki з',
              follow: HikkaFollowStats(followers: me.followers, following: me.following),
              onFollowers: () {},
              onFollowing: () {},
              watch: watch,
              coverFill: true,
              ring: uiTheme.accentColor,
              corner: HikkaProfilePencil(scale: 1, onTap: () {}),
            ),
          ),
        ),
      ),
    ));
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 60));
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('preview/miki_cover_${_env['VARIANT'] ?? 'now'}.png'));
  });
}
