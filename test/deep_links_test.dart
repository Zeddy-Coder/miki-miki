import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/services/app_updater.dart';
import 'package:miki_miki/services/deep_links.dart';
import 'package:miki_miki/services/hikka_auth.dart';
import 'package:miki_miki/services/hikka_nav.dart';

void main() {
  test('miki://open/anime/<slug> відкриває сторінку тайтлу', () {
    final nav = HikkaNav();
    expect(DeepLinks.handle('miki://open/anime/sousou-no-frieren-abc123', nav: nav), isTrue);
    expect(nav.top?.kind, HikkaRouteKind.anime);
    expect(nav.top?.slug, 'sousou-no-frieren-abc123');
  });

  test('інші сторінки й просте відкриття', () {
    final nav = HikkaNav();
    expect(DeepLinks.handle('miki://open', nav: nav), isTrue);
    expect(nav.top, isNull);
    expect(DeepLinks.handle('miki://open/character/frieren', nav: nav), isTrue);
    expect(nav.top?.kind, HikkaRouteKind.character);
  });

  test('чужі та підозрілі посилання ігноруються', () {
    final nav = HikkaNav();
    expect(DeepLinks.handle('https://example.com/anime/x', nav: nav), isFalse);
    expect(DeepLinks.handle('miki://other/anime/x', nav: nav), isFalse);
    expect(DeepLinks.handle('miki://open/anime/../../etc', nav: nav), isFalse);
    expect(DeepLinks.handle('miki://open/anime/a b', nav: nav), isFalse);
    expect(DeepLinks.handle('miki://open/невідомо/x', nav: nav), isFalse);
    expect(nav.top, isNull);
  });

  test('код входу за посиланням приймається лише коли вхід триває', () {
    final auth = HikkaAuth(load: () => {}, save: (_) {});
    expect(auth.phase, HikkaAuthPhase.signedOut);
    expect(DeepLinks.handle('miki://open/auth?reference=00000000-0000-4000-8000-000000000003', auth: auth, nav: HikkaNav()), isFalse);
    expect(auth.phase, HikkaAuthPhase.signedOut, reason: 'чужий код не логінить без початого входу');
  });

  test('повідомлення: «нова версія» відкриває вікно оновлення, оголошення — сторінку сповіщень', () async {
    final store = <String, dynamic>{};
    final updater = AppUpdater(
      transport: (_) async => (404, '{}'),
      load: () => store,
      save: (d) => store
        ..clear()
        ..addAll(d),
      currentVersion: '1.1.0',
    );
    final nav = HikkaNav();
    expect(DeepLinks.handle('miki://open/update', nav: nav, updater: updater), isTrue);
    expect(updater.promptRequests.value, 1);
    expect(nav.top, isNull);
    await updater.check();
    expect(DeepLinks.handle('miki://open/notifications', nav: nav, updater: updater), isTrue);
    expect(nav.top?.kind, HikkaRouteKind.notifications);
  });

  test('miki://open/watch/<slug>: сторінка тайтлу й серія з моменту в озвучці', () async {
    final nav = HikkaNav();
    final asked = <(String, int, Duration?, String?)>[];
    final was = DeepLinks.playAt;
    DeepLinks.playAt = (slug, ep, at, team) async {
      asked.add((slug, ep, at, team));
      return true;
    };
    addTearDown(() => DeepLinks.playAt = was);
    final link = DeepLinks.watch('shingeki-no-kyojin-1a2b', 6, at: 1337.5, team: 'Рідний Голос');
    expect(link, startsWith('miki://open/watch/shingeki-no-kyojin-1a2b?ep=6&t=1337.5&team='));
    expect(DeepLinks.handle(link, nav: nav), isTrue);
    expect(nav.top?.kind, HikkaRouteKind.anime);
    expect(nav.top?.slug, 'shingeki-no-kyojin-1a2b');
    await Future<void>.delayed(Duration.zero);
    expect(asked, [('shingeki-no-kyojin-1a2b', 6, const Duration(milliseconds: 1337500), 'Рідний Голос')]);
    // Without a dub, without a time; a bad episode is ignored
    expect(DeepLinks.handle('miki://open/watch/x?ep=2', nav: nav), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(asked.last, ('x', 2, null, null));
    expect(DeepLinks.handle('miki://open/watch/x?ep=abc', nav: nav), isFalse);
  });
}
