import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/constants/app_identity.dart';
import 'package:miki_miki/services/app_updater.dart';
import 'package:miki_miki/models/hikka_models.dart';
import 'package:miki_miki/services/backend_client.dart';
import 'package:miki_miki/services/episode_alerts.dart';
import 'package:miki_miki/services/banner_art.dart' show BannerArtwork;
import 'package:miki_miki/services/hikka_images.dart';
import 'package:miki_miki/services/hikka_nav.dart';
import 'package:miki_miki/services/hikka_prefs.dart';
import 'package:miki_miki/services/storage_service.dart';
import 'package:miki_miki/services/watch_store.dart';
import 'package:miki_miki/services/ui_theme_service.dart';
import 'package:miki_miki/utils/app_clock.dart';
import 'package:miki_miki/utils/platform_info.dart';
import 'package:miki_miki/widgets/app_settings_dialog.dart';
import 'package:miki_miki/widgets/design_kit.dart';
import 'package:miki_miki/widgets/hikka/hikka_airing_strip.dart';
import 'package:miki_miki/widgets/hikka/hikka_anime_page.dart' show HikkaSongDialog;
import 'package:miki_miki/widgets/hikka/hikka_banner.dart';
import 'package:miki_miki/widgets/hikka/hikka_cards.dart';
import 'package:miki_miki/widgets/hikka/hikka_common.dart';
import 'package:miki_miki/widgets/hikka/hikka_continue_card.dart';
import 'package:miki_miki/widgets/hikka/hikka_community_cards.dart';
import 'package:miki_miki/widgets/hikka/hikka_hub.dart';
import 'package:miki_miki/widgets/hikka/hikka_page_kit.dart';
import 'package:miki_miki/widgets/hikka/hikka_settings_dialog.dart';
import 'package:miki_miki/widgets/hikka/hikka_filter_sheet.dart';
import 'package:miki_miki/widgets/home_hub.dart';
import 'package:miki_miki/widgets/app_ui_kit.dart' show AppNavItem, AppSidebar;
import 'package:miki_miki/widgets/update_prompt.dart';

import 'support/fakes.dart';
import 'support/hikka_fakes.dart';

const Size kDesktop = Size(1280, 720);
const Size kLandscape = Size(997, 448);
const Size kPortrait = Size(448, 997);
const Size kNarrow = Size(360, 780);

const String frieren = 'sousou-no-frieren-ad4e3e';
const String ongoing = 'kyouran-reijou-nia-liston-byoujaku-reijou-ni-tensei-shita-kamigoroshi-no-bujin-no-karei-naru-musouroku-d98982';

void setScreen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// Gives time to the (fake) network, the disk and the image decoder: they live in real time
Future<void> load(WidgetTester tester, {int rounds = 24}) async {
  for (int i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> shot(WidgetTester tester, String name) =>
    expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/hikka_$name.png'));

/// The first vertical list on the stage (the root tab under an open page does not get here: it is off stage)
Finder verticalScrollable() => find
    .byWidgetPredicate((w) => w is Scrollable && (w.axisDirection == AxisDirection.down || w.axisDirection == AxisDirection.up))
    .first;

double pageOffset(WidgetTester tester) => tester.state<ScrollableState>(verticalScrollable()).position.pixels;

Future<void> scrollPage(WidgetTester tester, double dy) async {
  await tester.drag(verticalScrollable(), Offset(0, -dy));
  await load(tester, rounds: 4);
}

/// A wide AniList banner in the carousel (not a blurred poster)
bool isWideBanner(Widget w) {
  if (w is! Image) return false;
  final p = w.image;
  final inner = p is ResizeImage ? p.imageProvider : p;
  return inner is HikkaImage && inner.url.startsWith('https://s4.anilist.co/');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HikkaTestEnv env;
  late FakeHikka server;
  late List<String> opened;
  late List<int?> settingsOpened;

  setUpAll(() async {
    await loadTestFonts();
    // The name signs of people without a photo: the app's own faces (as on a device), and for the small full name and
    // Japanese titles an environment font (without it those are boxes in the shots, the checks still hold). Loaded for
    // the whole file, so a shot does not depend on the order
    for (final (family, path) in const [
      ('NotoSerifJP', 'assets/fonts/NotoSerifJP.otf'),
      ('NotoSerifKR', 'assets/fonts/NotoSerifKR.otf'),
      ('Noto Serif CJK JP', '/usr/share/fonts/opentype/noto/NotoSerifCJK-Regular.ttc'),
    ]) {
      final f = File(path);
      if (f.existsSync()) await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())))).load();
    }
  });

  setUp(() {
    uiTheme.setThemeMode('dark');
    env = HikkaTestEnv();
    server = env.server;
    opened = env.opened;
    settingsOpened = [];
    HomeHub.debugReset();
  });

  tearDown(() {
    AppPlatform.debugMobile = null;
    StorageService.saveLocalLibrary(false);
    env.dispose();
  });

  Widget app(Widget child, {EdgeInsets pad = EdgeInsets.zero}) => MaterialApp(
        debugShowCheckedModeBanner: false,
        builder: (context, w) => MediaQuery(
          data: MediaQuery.of(context).copyWith(padding: pad, viewPadding: pad),
          child: w!,
        ),
        home: Scaffold(backgroundColor: uiTheme.bgPrimary, body: child),
      );

  HikkaHub hubOf({double scale = 1.0}) => HikkaHub(
        scale: scale,
        onOpenSettings: ({int? tab}) => settingsOpened.add(tab),
        localLibraryBuilder: (_) => const Center(child: Text('Тут медіатека')),
      );

  Widget hub({double scale = 1.0, EdgeInsets pad = EdgeInsets.zero}) => app(hubOf(scale: scale), pad: pad);

  void phone() => AppPlatform.debugMobile = true;

  // ── Desktop ────────────────────────────────────────────────────────────────

  group('Десктоп 1280×720', () {
    testWidgets('«Продовжити перегляд»: горизонтальна картка; тап шукає озвучку, а не знайшовши — відкриває сторінку тайтлу', (tester) async {
      setScreen(tester, kDesktop);
      final slug = sampleMap('info_ongoing.json')['slug'] as String;
      WatchStore.instance.setLast('hikka:$slug', '3', 'g1');
      addTearDown(() => WatchStore.instance.forgetLast('hikka:$slug'));
      await tester.pumpWidget(hub());
      await load(tester);
      expect(find.text('Продовжити перегляд'), findsOneWidget);
      expect(find.byType(HikkaContinueCard), findsOneWidget);
      expect(find.textContaining('Серія 3'), findsWidgets);
      await tester.tap(find.byType(HikkaContinueCard));
      await load(tester, rounds: 6);
      expect(HikkaNav.instance.top?.kind, HikkaRouteKind.anime, reason: 'джерел немає: падаємо на сторінку тайтлу');
      expect(tester.takeException(), isNull);
    });

    testWidgets('головна: пошук, календар, банери й полиці', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Пошук аніме…'), findsOneWidget);
      expect(find.byType(HikkaAiringStrip), findsOneWidget);
      expect(find.byKey(const ValueKey('today-row')), findsOneWidget, reason: 'тихий рядок «сьогодні» під банерами');
      expect(find.byType(HikkaBannerCarousel), findsOneWidget);
      expect(find.text('Продовжити перегляд'), findsNothing, reason: 'історії перегляду ще немає');
      expect(find.text('Рекомендації'), findsOneWidget);
      expect(find.text('Найкращі за оцінкою'), findsOneWidget);
      expect(find.text('Зараз виходить'), findsOneWidget);
      expect(find.text('Анонси'), findsOneWidget);
      expect(find.text('Найпопулярніші'), findsOneWidget);
      expect(find.byType(HikkaAnimeCard), findsWidgets);
      await shot(tester, 'home_desktop');
    });

    testWidgets('сторінка аніме за посиланням: шапка, опис, інформація, полиці', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.openAnime(frieren);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Проводжальниця Фрірен'), findsWidgets);
      expect(find.text('Опис'), findsOneWidget);
      expect(find.text('Персонажі'), findsWidgets);
      expect(find.text('Рекомендації'), findsNothing, reason: 'нижня полиця не вантажиться, поки її не наблизили');
      await shot(tester, 'anime_desktop_top');
      await scrollPage(tester, 560);
      expect(tester.takeException(), isNull);
      await shot(tester, 'anime_desktop_scrolled');
      await scrollPage(tester, 1600);
      await load(tester, rounds: 3);
      expect(find.text('Рекомендації'), findsOneWidget);
      expect(find.text('Франшиза'), findsOneWidget);
      await shot(tester, 'anime_desktop_bottom');
    });

    testWidgets('тап по картці відкриває аніме з даних списку; «Назад» повертає і зберігає прокрутку', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester);
      await scrollPage(tester, 560);
      await tester.pump(const Duration(milliseconds: 500)); // the header finishes its animation and shifts the scroll
      final before = pageOffset(tester);
      expect(before, greaterThan(100));
      // The first card that is really visible on screen
      Offset? target;
      for (final e in find.byType(HikkaAnimeCard).evaluate()) {
        final c = tester.getCenter(find.byWidget(e.widget));
        if (c.dy > 120 && c.dy < 650 && c.dx > 60 && c.dx < 1200) {
          target = c;
          break;
        }
      }
      expect(target, isNotNull, reason: 'на екрані має бути хоч одна картка');
      await tester.tapAt(target!);
      await load(tester, rounds: 3);
      expect(HikkaNav.instance.top, isNotNull);
      expect(HikkaNav.instance.top!.kind, HikkaRouteKind.anime);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Опис'), findsOneWidget);
      HikkaNav.instance.back();
      await load(tester, rounds: 6);
      expect(HikkaNav.instance.top, isNull);
      expect(find.text('Рекомендації'), findsOneWidget);
      expect(pageOffset(tester), before);
    });

    testWidgets('персонажі аніме, персонаж, франшиза', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.openAnimeCharacters(frieren);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(HikkaCharacterCard), findsWidgets);
      expect(find.textContaining('Головні · '), findsOneWidget);
      expect(find.textContaining('Другорядні'), findsOneWidget);
      await shot(tester, 'anime_characters_desktop');

      HikkaNav.instance.openCharacter('frieren-7f706c');
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Фрірен'), findsWidgets);
      expect(find.text('Озвучення'), findsOneWidget);
      expect(find.text('Аніме'), findsWidgets);
      await shot(tester, 'character_desktop');
      await scrollPage(tester, 700);
      await shot(tester, 'character_desktop_scrolled');

      HikkaNav.instance.openFranchise(frieren);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('тайтли'), findsWidgets);
      expect(find.byType(HikkaAnimeRow), findsNWidgets(4));
      await shot(tester, 'franchise_years_desktop');
      await tester.tap(find.text('За групами'));
      await load(tester, rounds: 6);
      expect(find.textContaining('Основна історія'), findsWidgets);
      await shot(tester, 'franchise_groups_desktop');
    });

    testWidgets('люди й персонажі без фото: перший знак оригінального імені, а внизу все ім’я; без нього — латинське', (tester) async {
      setScreen(tester, const Size(760, 300));
      const people = [
        HikkaPerson(slug: 'a', nameNative: '加藤 壮', nameUa: 'Като Со'),
        HikkaPerson(slug: 'b', nameNative: '张晓明', nameUa: 'Чжан Сяомін'),
        HikkaPerson(slug: 'c', nameNative: '차 명준', nameUa: 'Ча Мьонджун'),
        HikkaPerson(slug: 'd', nameEn: 'Aoki Haruka', nameUa: 'Аокі Харука'),
      ];
      await tester.pumpWidget(app(Padding(
        padding: const EdgeInsets.all(16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final p in people) Padding(padding: const EdgeInsets.only(right: 12), child: SizedBox(width: 120, child: HikkaPersonCard(person: p, scale: 1, caption: 'Продюсер'))),
          const SizedBox(width: 120, child: HikkaCharacterCard(character: HikkaCharacter(slug: 'f', nameUa: 'Фрірен', nameJa: 'フリーレン'), scale: 1)),
          const SizedBox(width: 12),
          HikkaAvatar(url: null, size: 46, scale: 1, glyph: originalName('加藤 壮', null)),
        ]),
      )));
      await load(tester, rounds: 4);
      expect(tester.takeException(), isNull);
      for (final g in ['加', '张', '차', 'A', 'フ', '加藤 壮', '张晓明', 'Aoki Haruka']) {
        expect(find.text(g), findsWidgets, reason: g);
      }
      await shot(tester, 'name_glyphs');
    });

    testWidgets('автори: «Усі» відкриває групу, картка — сторінку людини з роботами й озвученими персонажами', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.openAnimeStaff(frieren);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(AppMediaRow), findsWidgets, reason: 'автори — рядки з фото й ролями');
      await shot(tester, 'anime_staff_desktop');

      await tester.tap(find.byType(AppMediaRow).first);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(HikkaNav.instance.top?.kind, HikkaRouteKind.person);
      expect(find.text('Опис людини.'), findsOneWidget);
      expect(find.byType(HikkaAnimeCard), findsNWidgets(2), reason: 'вкладка «Аніме» відкрита одразу');
      expect(find.textContaining('Режисер'), findsWidgets, reason: 'посада під назвою аніме');
      await shot(tester, 'person_desktop');
      await tester.tap(find.byKey(const ValueKey('person-tab-characters')));
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(HikkaCharacterCard), findsOneWidget);
    });

    testWidgets('жанр чи студія зі сторінки тайтла: «Назад» з каталогу повертає на цю сторінку', (tester) async {
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.openAnime(frieren);
      await load(tester);
      expect(HikkaNav.instance.top?.kind, HikkaRouteKind.anime);
      HikkaNav.instance.openCatalog(const HikkaSearchFilters(studios: {'madhouse-b52579'}, studioNames: {'madhouse-b52579': 'Madhouse'}));
      await load(tester);
      expect(HikkaNav.instance.top, isNull);
      expect(HikkaNav.instance.main, MainTab.discover);
      expect(HikkaNav.instance.back(), isTrue);
      await load(tester);
      expect(HikkaNav.instance.top?.kind, HikkaRouteKind.anime, reason: 'не «Головна», а сторінка, звідки відкрито каталог');
      expect(HikkaNav.instance.back(), isTrue);
      await load(tester);
      expect(HikkaNav.instance.main, MainTab.home);
    });

    testWidgets('«Огляд»: поки розділ вантажиться, видно заглушки, а не коло', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.setTab(HikkaTab.collections);
      await tester.pump();
      expect(find.byType(HikkaListSkeleton), findsOneWidget);
      HikkaNav.instance.setTab(HikkaTab.articles);
      await tester.pump();
      expect(find.byType(HikkaListSkeleton), findsOneWidget);
      HikkaNav.instance.setTab(HikkaTab.anime);
      await tester.pump();
      expect(find.byType(HikkaCardSkeleton), findsWidgets);
      await load(tester, rounds: 6);
      expect(find.byType(HikkaCardSkeleton), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('«Огляд»: розділи колекцій, статей, каталогу (пошук і фільтри), персонажів і календаря', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.setMain(MainTab.discover);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Огляд'), findsOneWidget);
      for (final t in HikkaTab.values) {
        expect(find.text(t.label), findsWidgets, reason: t.label);
      }
      expect(HikkaNav.instance.tab, HikkaTab.overview, reason: 'першим відкривається загальна сторінка');
      expect(HikkaNav.instance.tab.index, 0);
      expect(find.text('Сьогодні в ефірі').evaluate().isNotEmpty || find.text('Незабаром в ефірі').evaluate().isNotEmpty, isTrue, reason: 'серії дня першими');
      expect(find.byType(HikkaCollectionFanCard), findsWidgets, reason: 'колекції віялом постерів');
      await tester.dragUntilVisible(find.byType(HikkaAnimeCard).first, find.byType(SingleChildScrollView).first, const Offset(0, -300));
      expect(find.byType(HikkaAnimeCard), findsWidgets, reason: 'каталог на загальній сторінці');
      await tester.drag(find.byType(SingleChildScrollView).first, const Offset(0, 1200)); // the header returns
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppPillTab, 'Колекції'));
      await load(tester);
      expect(HikkaNav.instance.tab, HikkaTab.collections);
      expect(find.text('Правило 3-ох Епізодів'), findsWidgets);
      await shot(tester, 'discover_collections_desktop');

      await tester.tap(find.text('Статті').first);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(HikkaArticleRow), findsWidgets);
      expect(find.text('Новини'), findsWidgets);
      await shot(tester, 'discover_articles_desktop');

      await tester.tap(find.text('Каталог').first);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(HikkaAnimeCard), findsWidgets);
      expect(find.textContaining('знайдено'), findsOneWidget);
      await shot(tester, 'catalog_desktop');

      await tester.tap(find.byTooltip('Фільтри'));
      await load(tester, rounds: 8);
      expect(tester.takeException(), isNull);
      expect(find.text('Скинути'), findsNothing, reason: 'доки нічого не вибрано, скидати нічого');
      // The button counts what the conditions leave (asked a moment after a change)
      final show = find.textContaining(RegExp(r'^Показати \S+ тайтл'));
      expect(show, findsOneWidget);
      await shot(tester, 'filters_desktop');
      await tester.tap(find.text('Онґоїнґ'));
      await load(tester, rounds: 4);
      expect(find.text('Скинути'), findsOneWidget);
      await tester.tap(find.text('Скинути'));
      await load(tester, rounds: 4);
      expect(find.text('Скинути'), findsNothing);
      await tester.tap(find.text('Онґоїнґ'));
      await load(tester, rounds: 14);
      expect(server.log.where((r) => r.url.path == '/anime' && r.method == 'POST' && (r.body ?? '').contains('"status":["ongoing"]')), isNotEmpty, reason: 'лічильник спитав про вибране');
      // "Показати …" applies the choice and closes the panel
      await tester.tap(show);
      await load(tester);
      expect(show, findsNothing);
      expect(
        server.log.where((r) => r.url.path == '/anime' && r.method == 'POST').last.body,
        contains('"status":["ongoing"]'),
      );
      await shot(tester, 'catalog_filtered_desktop');
      // The choice stays: the panel opens with it, and "Назад" again first closes the panel
      await tester.tap(find.byTooltip('Фільтри'));
      await load(tester, rounds: 8);
      expect(find.text('Скинути'), findsOneWidget);
      // "Назад" first closes the filter panel
      expect(HikkaNav.instance.back(), isTrue);
      await load(tester, rounds: 6);
      expect(find.textContaining('Показати'), findsNothing);
      expect(HikkaNav.instance.tab, HikkaTab.anime);

      await tester.tap(find.text('Персонажі').first);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(HikkaCharacterCard), findsWidgets);
      await shot(tester, 'characters_desktop');

      await tester.tap(find.text('Календар').first);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Серія '), findsWidgets);
      await shot(tester, 'schedule_desktop');
    });

    testWidgets('колекція: сторінка з тайтлами, посилання на сайт, 18+ закрита до підтвердження', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.setTab(HikkaTab.collections);
      await load(tester);
      await tester.tap(find.byType(HikkaCollectionRow).first);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(HikkaNav.instance.top!.kind, HikkaRouteKind.collection);
      expect(find.text('Колекція'), findsOneWidget);
      expect(find.text('Правило 3-ох Епізодів'), findsWidgets);
      expect(find.text('12 тайтлів'), findsWidgets);
      expect(find.byType(HikkaAnimeCard), findsWidgets);
      await shot(tester, 'collection_desktop');
      await tester.tap(find.byTooltip('Відкрити на hikka.io'));
      await tester.pump();
      expect(opened.single, startsWith('https://hikka.io/collections/'));

      // A tap on a collection title opens the anime over the collection, "Назад" returns to it
      await tester.tap(find.byType(HikkaAnimeCard).first);
      await load(tester);
      expect(HikkaNav.instance.top!.kind, HikkaRouteKind.anime);
      HikkaNav.instance.back();
      await load(tester, rounds: 6);
      expect(HikkaNav.instance.top!.kind, HikkaRouteKind.collection);

      HikkaNav.instance.openCollection(FakeHikka.adultCollection);
      await load(tester);
      expect(find.text('Контент 18+ прихований'), findsOneWidget);
      expect(find.byType(HikkaAnimeCard), findsNothing);
      await tester.tap(find.text('Показати цю колекцію'));
      await load(tester);
      expect(find.text('Контент 18+ прихований'), findsNothing);
      expect(find.byType(HikkaAnimeCard), findsWidgets);
    });

    testWidgets('стаття: текст із розміткою, картинки, посилання на сайт', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.setTab(HikkaTab.articles);
      await load(tester);
      await tester.tap(find.byType(HikkaArticleRow).first);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(HikkaNav.instance.top!.kind, HikkaRouteKind.article);
      expect(find.text('Стаття'), findsOneWidget);
      await shot(tester, 'article_desktop');
      await tester.tap(find.byTooltip('Відкрити на hikka.io'));
      await tester.pump();
      expect(opened.single, startsWith('https://hikka.io/articles/'));

      HikkaNav.instance.back();
      await load(tester, rounds: 6);
      HikkaNav.instance.openArticle('systema-stattey-tak-yak-neyu-korystuvatys-63a557');
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Система статтей, так як нею користуватись'), findsWidgets);
      await shot(tester, 'article_full_desktop');
      await scrollPage(tester, 900);
      expect(tester.takeException(), isNull);
      await shot(tester, 'article_full_desktop_scrolled');
    });

    testWidgets('«Профіль»: рядки налаштувань, «Про Miki Miki», прихована медіатека з’являється за перемикачем', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.setMain(MainTab.profile);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Профіль'), findsOneWidget);
      expect(find.byKey(const ValueKey('guest-miki-form')), findsOneWidget);
      expect(find.text('Про Miki Miki'), findsOneWidget);
      expect(find.text('Локальна медіатека'), findsNothing, reason: 'за замовчуванням медіатеку приховано');
      await shot(tester, 'profile_desktop');

      expect(find.byKey(const ValueKey('profile-settings')), findsNothing, reason: 'налаштування — лише шестернею в шапці');
      await tester.tap(find.byTooltip('Налаштування застосунку'));
      await tester.pump();
      expect(settingsOpened, [null]);
      await tester.ensureVisible(find.text('Про Miki Miki'));
      await tester.pump();
      await tester.tap(find.text('Про Miki Miki'));
      await tester.pump();
      expect(settingsOpened.last, AppSettingsDialog.tabAbout);

      StorageService.saveLocalLibrary(true);
      await load(tester, rounds: 3);
      expect(find.text('Локальна медіатека'), findsOneWidget);
      await tester.tap(find.text('Локальна медіатека'));
      await load(tester, rounds: 6);
      expect(HikkaNav.instance.top!.kind, HikkaRouteKind.localLibrary);
      expect(find.text('Тут медіатека'), findsOneWidget);
      expect(find.byTooltip('Оновити'), findsNothing, reason: 'у медіатеки немає чого оновлювати');
      expect(find.byTooltip('Відкрити на hikka.io'), findsNothing);
      HikkaNav.instance.back();
      await load(tester, rounds: 6);
      expect(find.byKey(const ValueKey('guest-miki-form')), findsOneWidget);
    });

    testWidgets('«Списки» для гостя: картка входу й пояснення, що буде після входу в Hikka', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.setMain(MainTab.lists);
      await load(tester, rounds: 6);
      expect(tester.takeException(), isNull);
      expect(find.text('Списки'), findsOneWidget);
      expect(find.text('Увійдіть через Hikka'), findsOneWidget);
      expect(find.text('Увійти через Hikka'), findsOneWidget, reason: 'одна жовта кнопка');
      expect(find.text('Що з’явиться після входу'), findsOneWidget);
      for (final p in ['Ваші списки', 'Прогрес серій', 'Нові серії', 'Улюблене']) {
        expect(find.text(p), findsOneWidget, reason: p);
      }
      await shot(tester, 'lists_desktop');
    });

    /// Notifications with their own in-memory store: the test does not touch the real one
    EpisodeAlerts alertsWith(List<EpisodeAlert> items) {
      var data = <String, dynamic>{'items': [for (final a in items) a.toJson()]};
      final alerts = EpisodeAlerts(load: () => data, save: (d) => data = d, fetch: (since, page) async => (const <Map<String, dynamic>>[], 0));
      EpisodeAlerts.instance = alerts;
      return alerts;
    }

    testWidgets('сповіщення: порожня сторінка пояснює, що саме тут з’явиться', (tester) async {
      alertsWith(const []);
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester);
      expect(find.byKey(const ValueKey('bell-badge')), findsNothing);
      await tester.tap(find.byTooltip('Сповіщення'));
      await load(tester, rounds: 6);
      expect(tester.takeException(), isNull);
      expect(find.text('Поки що тихо'), findsOneWidget);
      expect(find.textContaining('в Японії'), findsOneWidget, reason: 'вихід в Японії без озвучення сповіщень не дає');
      await shot(tester, 'notifications_desktop');
      expect(HikkaNav.instance.top?.kind, HikkaRouteKind.notifications, reason: 'окрема сторінка, а не вікно');
      expect(find.text('Сповіщення'), findsWidgets, reason: 'заголовок сторінки');
      HikkaNav.instance.back();
      await load(tester, rounds: 6);
      expect(find.text('Поки що тихо'), findsNothing);
      expect(HikkaNav.instance.top, isNull);
    });

    testWidgets('сповіщення: нові серії в обраній озвучці, лічильник на дзвіночку, тап відкриває тайтл', (tester) async {
      final now = AppClock.now();
      final alerts = alertsWith([
        EpisodeAlert(id: 'a', slug: frieren, title: 'Проводжальниця Фрірен', episode: 7, teamName: 'Togarashi', at: now.subtract(const Duration(minutes: 12))),
        EpisodeAlert(id: 'b', slug: 'other', title: 'Інший тайтл', episode: 3, teamName: 'Inari', kind: 'sub', at: now.subtract(const Duration(days: 1)), read: true),
      ]);
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub());
      await load(tester);
      expect(find.byKey(const ValueKey('bell-badge')), findsOneWidget, reason: 'жовта крапка на дзвіночку');
      await tester.tap(find.byTooltip('Сповіщення: 1 нових'));
      await load(tester, rounds: 6);
      expect(tester.takeException(), isNull);
      expect(find.text('Вийшла серія 7'), findsOneWidget);
      expect(find.text('Озвучення: Togarashi · 12 хв тому'), findsOneWidget);
      expect(find.text('Субтитри: Inari · вчора'), findsOneWidget);
      expect(find.byKey(const ValueKey('alert-unread')), findsOneWidget, reason: 'непрочитане одне');
      await shot(tester, 'notifications_narrow');
      await tester.tap(find.byKey(const ValueKey('alert-a')));
      await load(tester, rounds: 6);
      expect(HikkaNav.instance.top?.kind, HikkaRouteKind.anime);
      expect(HikkaNav.instance.top?.slug, frieren);
      expect(alerts.unread, 0, reason: 'тап позначає прочитаним');
    });

    testWidgets('сповіщення: довге утримання — закріпити (піднімається вгору, з піном) і видалити', (tester) async {
      final now = AppClock.now();
      final alerts = alertsWith([
        EpisodeAlert(id: 'new', slug: frieren, title: 'Свіжий тайтл', episode: 7, teamName: 'Togarashi', at: now.subtract(const Duration(minutes: 5))),
        EpisodeAlert(id: 'old', slug: 'other', title: 'Давній тайтл', episode: 3, teamName: 'Inari', at: now.subtract(const Duration(days: 3)), read: true),
      ]);
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub());
      await load(tester);
      await tester.tap(find.byTooltip('Сповіщення: 1 нових'));
      await load(tester, rounds: 6);
      final before = tester.getTopLeft(find.text('Давній тайтл')).dy;
      expect(before, greaterThan(tester.getTopLeft(find.text('Свіжий тайтл')).dy));

      await tester.longPress(find.byKey(const ValueKey('alert-old')));
      await load(tester, rounds: 4);
      expect(find.text('Закріпити'), findsOneWidget);
      expect(find.text('Видалити'), findsOneWidget);
      await tester.tap(find.text('Закріпити'));
      await load(tester, rounds: 6);
      expect(alerts.items.first.id, 'old');
      expect(find.byKey(const ValueKey('alert-pinned')), findsOneWidget);
      expect(tester.getTopLeft(find.text('Давній тайтл')).dy, lessThan(tester.getTopLeft(find.text('Свіжий тайтл')).dy), reason: 'закріплене нагорі');

      await tester.longPress(find.byKey(const ValueKey('alert-new')));
      await load(tester, rounds: 4);
      await tester.tap(find.text('Видалити'));
      await load(tester, rounds: 6);
      expect(alerts.items.map((e) => e.id), ['old']);
      expect(find.text('Свіжий тайтл'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('сповіщення: повідомлення від розробника (без тайтлу) показується з текстом і не веде нікуди', (tester) async {
      final now = AppClock.now();
      final alerts = alertsWith([
        EpisodeAlert(id: 'p1', slug: '', title: 'Miki Miki', episode: 0, teamName: '', at: now.subtract(const Duration(minutes: 3)), type: 'news', body: 'Тестове повідомлення'),
        EpisodeAlert(id: 'p2', slug: '', title: 'Вийшла нова версія', episode: 0, teamName: '', at: now.subtract(const Duration(hours: 2)), type: 'update', body: '1.1.5 вже на GitHub', read: true),
      ]);
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub());
      await load(tester);
      await tester.tap(find.byTooltip('Сповіщення: 1 нових'));
      await load(tester, rounds: 6);
      expect(find.text('Тестове повідомлення'), findsOneWidget);
      expect(find.text('Від розробника · 3 хв тому'), findsOneWidget);
      expect(find.text('Оновлення · 2 год тому'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('alert-p1')));
      await load(tester, rounds: 6);
      expect(HikkaNav.instance.top?.kind, HikkaRouteKind.notifications, reason: 'без тайтлу тап нікуди не веде');
      expect(alerts.unread, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('пошукова панель «Головної» відкриває каталог із курсором у полі пошуку', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester);
      await tester.tap(find.text('Пошук аніме…'));
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(HikkaNav.instance.main, MainTab.discover);
      expect(HikkaNav.instance.tab, HikkaTab.anime);
      final field = tester.widget<EditableText>(find.byType(EditableText).first);
      expect(field.focusNode.hasFocus, isTrue, reason: 'курсор одразу в полі пошуку');
      expect(HikkaNav.instance.wantsSearchFocus, isFalse, reason: 'прапорець віддається один раз');
    });

    testWidgets('календар: вкладки Пн–Нд, відкривається на сьогодні, інший день гортається тапом і свайпом', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.setTab(HikkaTab.schedule);
      await load(tester);
      for (final d in ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Нд']) {
        expect(find.text(d), findsOneWidget, reason: d);
      }
      expect(find.textContaining('Серія '), findsWidgets, reason: 'сьогодні серії є');
      final other = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Нд'][AppClock.now().weekday % 7];
      await tester.tap(find.text(other));
      await load(tester, rounds: 4);
      expect(find.byType(HikkaSwipeTabs), findsWidgets);
      expect(find.textContaining('Серія ').evaluate().isNotEmpty || find.text('На цей день серій немає').evaluate().isNotEmpty, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('рядок «сьогодні» на «Головній»: одна серія з часом і скільки ще сьогодні, без самогортання', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester);
      final row = find.byKey(const ValueKey('today-row'));
      String label() => tester.widgetList<Text>(find.descendant(of: row, matching: find.byType(Text))).map((t) => t.data ?? '').join('|');
      final first = label();
      expect(first, contains('серія'));
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(milliseconds: 600));
      expect(label(), first, reason: 'рядок тихий: сам не перемикається');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    test('рядок «сьогодні»: обирає серію цієї години, інакше найближчу; рахує, скільки ще до кінця дня', () {
      final now = DateTime(2026, 11, 15, 10, 12);
      HikkaScheduleEntry at(DateTime t, int ep) => HikkaScheduleEntry(
            airingAt: t.millisecondsSinceEpoch ~/ 1000,
            episode: ep,
            anime: const HikkaAnime(slug: 'x', titleUa: 'Х'),
          );
      final list = [
        at(DateTime(2026, 11, 15, 9, 0), 3),
        at(DateTime(2026, 11, 15, 10, 0), 7),
        at(DateTime(2026, 11, 15, 10, 30), 6),
        at(DateTime(2026, 11, 15, 22, 0), 2),
        at(DateTime(2026, 11, 16, 1, 0), 9),
      ];
      expect(HikkaTodayRow.pick(list, now), 1, reason: 'серія цієї години');
      expect(HikkaTodayRow.subtitleOf(list, 1, now), 'Сьогодні о 10:00 · ще 2 серії до кінця дня');
      expect(HikkaTodayRow.pick(list, DateTime(2026, 11, 15, 12, 0)), 3, reason: 'найближча');
      expect(HikkaTodayRow.subtitleOf(list, 3, DateTime(2026, 11, 15, 12, 0)), 'Сьогодні о 22:00');
      expect(HikkaTodayRow.subtitleOf(list, 4, DateTime(2026, 11, 15, 23, 0)), 'Завтра о 01:00');
    });

    testWidgets('календар: перша серія стоїть під вкладками днів, а не під ними (не перекрита шапкою)', (tester) async {
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.setMain(MainTab.discover);
      HikkaNav.instance.setTab(HikkaTab.schedule);
      await load(tester);
      final tabsBottom = tester.getBottomLeft(find.text('Пн')).dy;
      final firstEpisodeTop = tester.getTopLeft(find.textContaining('Серія ').first).dy;
      expect(firstEpisodeTop, greaterThan(tabsBottom), reason: 'шапка з днями не має перекривати першу серію');
    });

    testWidgets('календар: дні — частина шапки: ховаються й повертаються разом із нею, порожнього проміжку над списком немає', (tester) async {
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.setMain(MainTab.discover);
      HikkaNav.instance.setTab(HikkaTab.schedule);
      await load(tester);
      final shown = tester.getTopLeft(find.text('Пн')).dy;
      expect(shown, greaterThan(0));
      await tester.drag(find.textContaining('Серія ').first, const Offset(0, -450));
      await load(tester, rounds: 6);
      expect(tester.getBottomLeft(find.text('Пн')).dy, lessThan(1), reason: 'дні сховалися разом із шапкою');
      final topTile = tester.getTopLeft(find.textContaining('Серія ').first).dy;
      expect(topTile, lessThan(200), reason: 'над списком не лишилося порожнього проміжку');
      await tester.drag(find.byType(ListView).first, const Offset(0, 260));
      await load(tester, rounds: 6);
      expect(tester.getTopLeft(find.text('Пн')).dy, greaterThan(0), reason: 'шапка з днями повернулася');
      expect(tester.takeException(), isNull);
    });

    testWidgets('календар: свайп убік по днях не гортає дні — він для вкладок «Огляду»', (tester) async {
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.setMain(MainTab.discover);
      HikkaNav.instance.setTab(HikkaTab.schedule);
      await load(tester);
      await tester.fling(find.textContaining('Серія ').first, const Offset(-500, 0), 1500);
      await load(tester, rounds: 6);
      expect(HikkaNav.instance.tab, HikkaTab.collections, reason: 'свайп перемкнув вкладку Огляду (наступна — «Колекції»), а не день');
    });

    testWidgets('рядок «сьогодні» на «Головній» відкриває розклад', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester);
      await tester.tap(find.byKey(const ValueKey('today-row')));
      await load(tester);
      expect(HikkaNav.instance.main, MainTab.discover);
      expect(HikkaNav.instance.tab, HikkaTab.schedule);
      expect(find.textContaining('Серія '), findsWidgets);
    });

    testWidgets('«Профіль»: лише налаштування застосунку й «Про…»; окремих рядків каталогу та джерел немає (вони у вкладці налаштувань)', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.setMain(MainTab.profile);
      await load(tester, rounds: 6);
      expect(find.text('Каталог і дані'), findsNothing);
      expect(find.text('Джерела перегляду'), findsNothing);
      await tester.tap(find.byTooltip('Налаштування застосунку'));
      await load(tester, rounds: 4);
      expect(settingsOpened.last, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('вкладка «Каталог»: мова назв, друга назва, 18+ застосовуються одразу; джерела прямо тут', (tester) async {
      // The test changes the preferences: put them back so later screenshots do not depend on the order
      final prefs = HikkaPrefs.instance;
      final saved = (prefs.titleLang, prefs.secondaryLang, prefs.showSecondary, prefs.allowAdult);
      addTearDown(() {
        prefs.titleLang = saved.$1;
        prefs.secondaryLang = saved.$2;
        prefs.showSecondary = saved.$3;
        prefs.allowAdult = saved.$4;
      });
      setScreen(tester, kDesktop);
      await tester.pumpWidget(app(const SingleChildScrollView(child: HikkaCatalogSettings(scale: 1.0))));
      await load(tester, rounds: 6);
      expect(tester.takeException(), isNull);
      await shot(tester, 'settings_desktop');

      // Watch sources are built into the tab, not behind a separate button
      expect(find.text('Максимальна якість відео'), findsOneWidget);
      expect(find.text('Ключ Mikai API'), findsNothing, reason: 'ключі API — у вкладці «Розробник»');

      // A value is chosen in a picker opened from its row
      await tester.tap(find.text('Мова назв'));
      await load(tester, rounds: 4);
      await tester.tap(find.text('English').last);
      await load(tester, rounds: 4);
      expect(HikkaPrefs.instance.titleLang, HikkaTitleLang.en);

      // Second title: the language row appears only when the switch is on
      expect(HikkaPrefs.instance.showSecondary, isTrue);
      await tester.tap(find.text('Мова другої назви'));
      await load(tester, rounds: 4);
      await tester.tap(find.text('Ромаджі').last);
      await load(tester, rounds: 4);
      expect(HikkaPrefs.instance.secondaryLang, HikkaTitleLang.ja);
      await tester.tap(find.text('Друга назва'));
      await load(tester, rounds: 4);
      expect(HikkaPrefs.instance.showSecondary, isFalse);
      expect(find.text('Мова другої назви'), findsNothing);
      await tester.tap(find.text('Контент 18+'));
      await load(tester, rounds: 4);
      expect(HikkaPrefs.instance.allowAdult, isTrue);
    });
  });

  // ── Banners ─────────────────────────────────────────────────────────────────

  group('Банери «Головної»', () {
    testWidgets('один запит до AniList на всі банери; широке зображення лише там, де банер є', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 30);
      expect(tester.takeException(), isNull);
      expect(env.bannerRequests, 1, reason: 'усі тайтли каруселі — одним запитом');
      expect(env.tmdbRequests, 0, reason: 'без ключа TMDB не питаємо');
      expect(find.byWidgetPredicate(isWideBanner), findsWidgets);
      await shot(tester, 'banners_desktop');
    });

    testWidgets('банерів в AniList немає ніде: лишається розмитий постер, запит не повторюється', (tester) async {
      env.hasBanner = (_) => false;
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 30);
      expect(tester.takeException(), isNull);
      expect(find.byWidgetPredicate(isWideBanner), findsNothing);
      expect(find.byType(HikkaBannerCarousel), findsOneWidget);
      expect(env.bannerRequests, 1);
      expect(env.tmdbRequests, 0);
    });

    testWidgets('тап по банеру відкриває сторінку аніме', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 12);
      await tester.tap(find.text('Дивитись').first);
      await load(tester, rounds: 4);
      expect(HikkaNav.instance.top?.kind, HikkaRouteKind.anime);
    });

    testWidgets('карусель гортається сама', (tester) async {
      setScreen(tester, kDesktop);
      final carousel = find.byType(HikkaBannerCarousel);
      await tester.pumpWidget(app(HikkaBannerCarousel(
        items: [for (final a in server.animeList.take(3)) HikkaAnime.fromJson(a)],
        scale: 1.0,
        pad: 24,
        autoAdvance: const Duration(milliseconds: 1500),
        artLoader: (_) async => const {},
      )));
      expect(carousel, findsOneWidget);
      int page() => tester.widget<PageView>(find.byType(PageView)).controller!.page!.round();
      expect(page(), 0);
      await tester.pump(const Duration(milliseconds: 1600)); // the timer fired and started the animation
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 900));
      expect(page(), 1, reason: 'після паузи перейшла на другий банер');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('широке вікно з двома банерами: крапок стільки, скільки місць, остання вмикається в кінці, далі — знову перший', (tester) async {
      setScreen(tester, kDesktop); // 1280: банер 640 і сусід поруч — видно два
      await tester.pumpWidget(app(HikkaBannerCarousel(
        items: [for (final a in server.animeList.take(6)) HikkaAnime.fromJson(a)],
        scale: 1.0,
        pad: 24,
        autoAdvance: const Duration(seconds: 3),
        artLoader: (_) async => const {},
      )));
      // Шість банерів, видно два: прокрутка закінчується, коли п'ятий ліворуч, — п'ять місць
      expect(find.byKey(const ValueKey('banner-dot-4')), findsOneWidget);
      expect(find.byKey(const ValueKey('banner-dot-5')), findsNothing, reason: 'шостий банер ніколи не стає першим — зайвої крапки немає');
      final pager = find.byType(PageView);
      int page() => tester.widget<PageView>(pager).controller!.page!.round();
      double dot(int i) => tester.getSize(find.byKey(ValueKey('banner-dot-$i'))).width;
      // Один оберт таймера: він спрацьовує кожні 3 с, гортання встигає закінчитися за секунду
      var first = true;
      Future<void> tick() async {
        await tester.pump(Duration(milliseconds: first ? 3000 : 2000));
        first = false;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1000));
      }

      for (var i = 0; i < 4; i++) {
        await tick();
      }
      expect(page(), 4, reason: 'дійшла до кінця');
      await tester.pump(const Duration(milliseconds: 400)); // the dot grows after the page is reached
      expect(dot(4), greaterThan(dot(0)), reason: 'остання крапка активна (довша)');
      await tick();
      expect(page(), 0, reason: 'з кінця — знову на початок, а не стоїть');
      await tester.pump(const Duration(milliseconds: 400));
      expect(dot(0), greaterThan(dot(4)));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('підкладка сторінки тайтлу: банер зʼявляється, коли адреса відома; без нього — порожньо', (tester) async {
      setScreen(tester, kDesktop);
      final anime = HikkaAnime.fromJson(server.animeList.first);
      Future<Map<int, BannerArtwork>> found(List<HikkaAnime> _) async => {anime.malId: const BannerArtwork(url: 'https://image.tmdb.org/t/p/w1280/x.jpg')};
      await tester.pumpWidget(app(SizedBox(height: 300, child: HikkaTitleBackdrop(anime: anime, artLoader: (_) async => const {}))));
      await tester.pump();
      expect(find.byType(Image), findsNothing);
      await tester.pumpWidget(app(SizedBox(height: 300, child: HikkaTitleBackdrop(key: const ValueKey('b'), anime: anime, artLoader: found))));
      await tester.pump();
      await tester.pump();
      expect(find.byType(Image), findsOneWidget, reason: 'банер під назвою');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('щойно з бекенду приходить ключ TMDB, банери завантажуються заново', (tester) async {
      setScreen(tester, kDesktop);
      var loads = 0;
      await tester.pumpWidget(app(HikkaBannerCarousel(
        items: [for (final a in server.animeList.take(3)) HikkaAnime.fromJson(a)],
        scale: 1.0,
        pad: 24,
        artLoader: (_) async {
          loads++;
          return const {};
        },
      )));
      await tester.pump();
      expect(loads, 1);
      BackendClient.keyEpoch.value++;
      await tester.pump();
      expect(loads, 2, reason: 'ключ прийшов уже після першого завантаження');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('телефон: карусель безкінечна — після останнього банера знову перший, а не застрягає в кінці', (tester) async {
      phone();
      setScreen(tester, kPortrait);
      await tester.pumpWidget(app(HikkaBannerCarousel(
        items: [for (final a in server.animeList.take(3)) HikkaAnime.fromJson(a)],
        scale: AppPlatform.mobileScale,
        pad: 16,
        autoAdvance: const Duration(milliseconds: 1500),
        artLoader: (_) async => const {},
      )));
      final pager = find.byType(PageView);
      int shown() => tester.widget<PageView>(pager).controller!.page!.round() % 3;
      expect(shown(), 0);
      // We swipe forward twice: the second banner, the third
      for (var i = 0; i < 2; i++) {
        await tester.drag(pager, const Offset(-300, 0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 800));
      }
      expect(shown(), 2, reason: 'це останній банер');
      // Forward again: the first once more (before, the carousel hit the end)
      await tester.drag(pager, const Offset(-300, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));
      expect(shown(), 0);
      // Auto-scrolling (without a finger) also goes forward
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(app(HikkaBannerCarousel(
        items: [for (final a in server.animeList.take(3)) HikkaAnime.fromJson(a)],
        scale: AppPlatform.mobileScale,
        pad: 16,
        autoAdvance: const Duration(milliseconds: 1500),
        artLoader: (_) async => const {},
      )));
      final start = tester.widget<PageView>(pager).controller!.page!.round();
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 1600));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 900));
      }
      expect(tester.widget<PageView>(pager).controller!.page!.round(), greaterThan(start), reason: 'автогортання йде вперед, а не назад');
      await tester.pumpWidget(const SizedBox());
    });
  });

  // ── Phone ────────────────────────────────────────────────────────────────

  group('Телефон', () {
    testWidgets('портрет 448×997: головна', (tester) async {
      phone();
      setScreen(tester, kPortrait);
      await tester.pumpWidget(hub(scale: AppPlatform.mobileScale, pad: const EdgeInsets.fromLTRB(0, 30, 0, 18)));
      await load(tester);
      expect(tester.takeException(), isNull);
      await shot(tester, 'home_portrait');
      await scrollPage(tester, 700);
      expect(tester.takeException(), isNull);
      await shot(tester, 'home_portrait_scrolled');
    });

    testWidgets('вузький 360×780: усі чотири вкладки без переповнення', (tester) async {
      phone();
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub(scale: AppPlatform.mobileScale, pad: const EdgeInsets.fromLTRB(0, 24, 0, 24)));
      await load(tester);
      expect(tester.takeException(), isNull);
      await shot(tester, 'home_narrow');
      for (final tab in [MainTab.discover, MainTab.lists, MainTab.profile]) {
        HikkaNav.instance.setMain(tab);
        await load(tester, rounds: 10);
        expect(tester.takeException(), isNull, reason: tab.label);
        await shot(tester, '${tab.name}_narrow');
      }
      for (final t in HikkaTab.values) {
        HikkaNav.instance.setTab(t);
        await load(tester, rounds: 10);
        expect(tester.takeException(), isNull, reason: t.label);
        await shot(tester, 'discover_${t.name}_narrow');
      }
    });

    testWidgets('вузький 360×780: сторінка аніме без переповнення', (tester) async {
      phone();
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub(scale: AppPlatform.mobileScale, pad: const EdgeInsets.fromLTRB(0, 24, 0, 24)));
      await load(tester, rounds: 4);
      HikkaNav.instance.openAnime(ongoing);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Наступна серія '), findsOneWidget, reason: 'тихий рядок під кнопкою «Дивитись»');
      await shot(tester, 'anime_narrow_top');
      await scrollPage(tester, 700);
      expect(tester.takeException(), isNull);
      await shot(tester, 'anime_narrow_scrolled');
      await scrollPage(tester, 1800);
      expect(tester.takeException(), isNull);
      await shot(tester, 'anime_narrow_bottom');
    });

    /// The title page scrolled to «Музика», its covers come
    Future<void> toMusic(WidgetTester tester) async {
      HikkaNav.instance.openAnime(frieren);
      await load(tester);
      await tester.scrollUntilVisible(find.text('Музика'), 300, scrollable: verticalScrollable());
      await load(tester);
      // The heading up top, the whole shelf on screen
      await Scrollable.ensureVisible(tester.element(find.text('Музика')), alignment: 0.15);
      await load(tester);
    }

    bool storeCover(Widget w) => w is HikkaPoster && (w.url ?? '').contains('mzstatic.com');

    testWidgets('сторінка аніме: «Музика» з обкладинками, дотик — де послухати пісню', (tester) async {
      phone();
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub(scale: AppPlatform.mobileScale, pad: const EdgeInsets.fromLTRB(0, 24, 0, 24)));
      await load(tester, rounds: 4);
      expect(env.songRequests, 0);
      await toMusic(tester);
      expect(tester.takeException(), isNull);
      expect(find.byWidgetPredicate(storeCover), findsNWidgets(3), reason: 'обкладинки пісень з «Apple Music»');
      expect(env.songRequests, 3, reason: 'шукається лише те, що на сторінці, і лише коли «Музика» близько');
      await shot(tester, 'anime_music_narrow');

      await tester.tap(find.text('Опенінґ 1'));
      await load(tester, rounds: 6);
      expect(find.byType(HikkaSongDialog), findsOneWidget);
      expect(find.text('Yuusha'), findsOneWidget);
      expect(find.text('勇者'), findsOneWidget);
      expect(find.text('YOASOBI'), findsOneWidget);
      for (final app in ['Spotify', 'YouTube Music', 'Apple Music', 'YouTube']) {
        expect(find.text(app), findsOneWidget, reason: app);
      }
      expect(find.text('пошук'), findsNWidgets(3), reason: 'Spotify, YouTube Music і YouTube — пошук');
      expect(find.text('пісня'), findsOneWidget, reason: 'Apple Music — сама пісня, знайдена разом з обкладинкою');
      expect(env.songRequests, 3, reason: 'обкладинка й посилання — із запам’ятаного');
      await shot(tester, 'anime_song_dialog_narrow');

      await tester.tap(find.text('YouTube Music'));
      await load(tester, rounds: 2);
      expect(opened.last, 'https://music.youtube.com/search?q=${Uri.encodeComponent('YOASOBI 勇者')}');
      await tester.tap(find.text('Apple Music'));
      await load(tester, rounds: 2);
      expect(opened.last, startsWith('https://music.apple.com/jp/album/'));
      expect(opened.last, isNot(contains('uo=')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('ПК: пісня зі сторінки аніме — вікно «де послухати»', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      await toMusic(tester);
      expect(find.byWidgetPredicate(storeCover), findsNWidgets(3));
      await tester.tap(find.text('Ендінґ 1'));
      await load(tester, rounds: 6);
      expect(find.byType(HikkaSongDialog), findsOneWidget);
      expect(find.text('milet'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await shot(tester, 'anime_song_dialog_desktop');
    });

    testWidgets('альбомна 997×448: головна й сторінка аніме у два стовпці', (tester) async {
      phone();
      setScreen(tester, kLandscape);
      await tester.pumpWidget(hub(scale: AppPlatform.mobileScale, pad: const EdgeInsets.fromLTRB(46, 0, 0, 0)));
      await load(tester, rounds: 8);
      expect(tester.takeException(), isNull);
      await shot(tester, 'home_landscape');
      HikkaNav.instance.openAnime(frieren);
      await load(tester);
      expect(tester.takeException(), isNull);
      await shot(tester, 'anime_landscape');
    });

    testWidgets('персонаж і франшиза на вузькому екрані', (tester) async {
      phone();
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub(scale: AppPlatform.mobileScale, pad: const EdgeInsets.fromLTRB(0, 24, 0, 24)));
      await load(tester, rounds: 4);
      HikkaNav.instance.openCharacter('frieren-7f706c');
      await load(tester);
      expect(tester.takeException(), isNull);
      await shot(tester, 'character_narrow');
      await scrollPage(tester, 600);
      await shot(tester, 'character_narrow_scrolled');
      HikkaNav.instance.openFranchise(frieren);
      await load(tester);
      expect(tester.takeException(), isNull);
      await shot(tester, 'franchise_narrow');
    });

    testWidgets('колекція й стаття на вузькому екрані', (tester) async {
      phone();
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub(scale: AppPlatform.mobileScale, pad: const EdgeInsets.fromLTRB(0, 24, 0, 24)));
      await load(tester, rounds: 4);
      HikkaNav.instance.openCollection('ff0f841a-7e7f-4cae-b61f-db123dcbab8b');
      await load(tester);
      expect(tester.takeException(), isNull);
      await shot(tester, 'collection_narrow');
      await scrollPage(tester, 500);
      expect(tester.takeException(), isNull);
      HikkaNav.instance.openArticle('systema-stattey-tak-yak-neyu-korystuvatys-63a557');
      await load(tester);
      expect(tester.takeException(), isNull);
      await shot(tester, 'article_narrow');
      await scrollPage(tester, 800);
      expect(tester.takeException(), isNull);
      await shot(tester, 'article_narrow_scrolled');
    });

    testWidgets('нижня панель фільтрів: її прокручування не рухає шапку сторінки під нею', (tester) async {
      phone();
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub(scale: AppPlatform.mobileScale, pad: const EdgeInsets.fromLTRB(0, 24, 0, 24)));
      await load(tester, rounds: 4);
      HikkaNav.instance.setTab(HikkaTab.anime);
      await load(tester);
      await tester.tap(find.byTooltip('Фільтри'));
      await load(tester, rounds: 8);
      final before = tester.getTopLeft(find.text('Огляд')).dy;
      await tester.drag(find.text('Сортування'), const Offset(0, -300));
      await load(tester, rounds: 6);
      expect(tester.getTopLeft(find.text('Огляд')).dy, before, reason: 'шапка «Огляду» лишилась на місці');
      expect(tester.takeException(), isNull);
    });

    testWidgets('календар → каталог: дні тижня не залишаються в шапці іншої вкладки', (tester) async {
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.setMain(MainTab.discover);
      HikkaNav.instance.setTab(HikkaTab.schedule);
      await load(tester);
      expect(find.text('Пн'), findsOneWidget);
      HikkaNav.instance.setTab(HikkaTab.anime);
      await load(tester, rounds: 6);
      expect(find.text('Пн'), findsNothing, reason: 'вкладки днів лишилися б висіти над каталогом');
      expect(tester.getTopLeft(find.text('Пошук аніме за назвою…')).dy - tester.getBottomLeft(find.text('Каталог').first).dy, lessThan(50), reason: 'шапка каталогу лишила порожнє місце під дні, яких уже нема');
      HikkaNav.instance.setTab(HikkaTab.schedule);
      await load(tester, rounds: 6);
      expect(find.text('Пн'), findsOneWidget, reason: 'і повертаються разом із календарем');
      expect(tester.takeException(), isNull);
    });

    testWidgets('фільтри відкриваються нижньою панеллю', (tester) async {
      phone();
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub(scale: AppPlatform.mobileScale, pad: const EdgeInsets.fromLTRB(0, 24, 0, 24)));
      await load(tester, rounds: 4);
      HikkaNav.instance.setTab(HikkaTab.anime);
      await load(tester);
      await shot(tester, 'catalog_narrow');
      await tester.tap(find.byTooltip('Фільтри'));
      await load(tester, rounds: 8);
      expect(tester.takeException(), isNull);
      await shot(tester, 'filters_narrow');
    });

    testWidgets('«Профіль» на телефоні: рядки меню ≥ 48 dp; вкладка «Каталог» вміщується без переповнення', (tester) async {
      phone();
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub(scale: AppPlatform.mobileScale, pad: const EdgeInsets.fromLTRB(0, 24, 0, 24)));
      await load(tester, rounds: 4);
      HikkaNav.instance.setMain(MainTab.profile);
      await load(tester, rounds: 6);
      final row = find.descendant(of: find.byKey(const ValueKey('profile-about')), matching: find.byType(InkWell)).first;
      expect(tester.getSize(row).height, greaterThanOrEqualTo(AppPlatform.touchTarget));
      expect(find.byTooltip('Завантаження'), findsOneWidget, reason: 'на телефоні завантаження — кнопкою в шапці');
      expect(find.byTooltip('Налаштування застосунку'), findsOneWidget);
      expect(find.byKey(const ValueKey('profile-settings')), findsNothing, reason: 'і лише там: рядки їх не повторюють');
      expect(find.byKey(const ValueKey('profile-downloads')), findsNothing);

      await tester.pumpWidget(app(const SingleChildScrollView(child: HikkaCatalogSettings(scale: AppPlatform.mobileScale))));
      await load(tester, rounds: 6);
      expect(tester.takeException(), isNull);
      await shot(tester, 'settings_narrow');
      expect(find.text('Максимальна якість відео'), findsOneWidget);
    });

    testWidgets('потяг вниз оновлює головну: кеш скидається, полиці перезавантажуються', (tester) async {
      phone();
      setScreen(tester, kNarrow);
      await tester.pumpWidget(hub(scale: AppPlatform.mobileScale, pad: const EdgeInsets.fromLTRB(0, 24, 0, 24)));
      await load(tester);
      final before = server.count((r) => r.url.path == '/anime' && r.method == 'POST');
      expect(before, greaterThan(0));
      await tester.fling(find.byType(Scrollable).first, const Offset(0, 500), 1000);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(server.count((r) => r.url.path == '/anime' && r.method == 'POST'), greaterThan(before));
    });
  });

  // ── As part of the main screen ──────────────────────────────────────────────

  group('Оболонка HomeHub', () {
    Widget home({EdgeInsets pad = EdgeInsets.zero}) => app(
          HomeHub(
            scale: AppPlatform.isMobile ? AppPlatform.mobileScale : 1.0,
            onOpenFile: (_) {},
            onOpenMultipleFiles: (_) {},
            onOpenQueue: (_, __) {},
            onOpenSettings: ({int? tab}) => settingsOpened.add(tab),
          ),
          pad: pad,
        );

    testWidgets('телефон: панель фільтрів каталогу лежить над шапкою «Огляду» й нижньою навігацією — її верх видно, а затемнення закриває все під нею', (tester) async {
      phone();
      // A 20:9 phone (1080×2400 at 2.625): the "Огляд" header and the bottom navigation leave the catalog less room
      // than the sheet's two thirds of the screen, so in the page it slid up under the header
      setScreen(tester, const Size(412, 915));
      await tester.pumpWidget(home(pad: const EdgeInsets.fromLTRB(0, 32, 0, 24)));
      await load(tester);
      await tester.tap(find.text('Огляд'));
      await load(tester, rounds: 6);
      HikkaNav.instance.setTab(HikkaTab.anime);
      await load(tester);
      await tester.tap(find.byTooltip('Фільтри'));
      await load(tester, rounds: 8);
      expect(tester.takeException(), isNull);

      /// Whether a finger at [f]'s middle lands on it (nothing lies over it)
      bool reachable(Finder f) {
        final target = tester.renderObject(f);
        return tester.hitTestOnBinding(tester.getCenter(f)).path.any((e) => e.target == target);
      }

      final sheet = find.byType(HikkaFilterSheet);
      final title = find.descendant(of: sheet, matching: find.text('Фільтри'));
      final handle = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_GrabHandle');
      expect(reachable(handle), isTrue, reason: 'верх панелі (ручка) не ховається під шапкою «Огляду»');
      expect(reachable(title), isTrue);
      expect(reachable(find.descendant(of: sheet, matching: find.text('Сортування'))), isTrue);
      expect(tester.getTopLeft(title).dy, greaterThan(32), reason: 'під рядком стану');
      expect(reachable(find.descendant(of: sheet, matching: find.textContaining('Показати'))), isTrue);
      await shot(tester, 'homehub_filters_phone');

      // The dimming lies over the bottom navigation too: a tap there closes the sheet and does not switch the tab
      await tester.tapAt(tester.getCenter(find.text('Головна').last));
      await load(tester, rounds: 8);
      expect(HikkaNav.instance.main, MainTab.discover);
      expect(reachable(find.text('Головна').last), isTrue, reason: 'панель закрилась, навігація знову під пальцем');
      expect(tester.takeException(), isNull);
    });

    testWidgets('телефон: чотири пункти нижньої навігації; вкладки відкриваються ліниво; «Назад» веде на «Головну»', (tester) async {
      phone();
      setScreen(tester, kNarrow);
      await tester.pumpWidget(home(pad: const EdgeInsets.fromLTRB(0, 24, 0, 24)));
      await load(tester);
      expect(tester.takeException(), isNull);
      for (final label in ['Головна', 'Огляд', 'Списки', 'Профіль']) {
        expect(find.text(label), findsWidgets, reason: label);
      }
      for (final old in ['Історія', 'Плейлисти', 'Каталог', 'Налаштування']) {
        expect(find.text(old), findsNothing, reason: 'старих пунктів у навігації вже немає: $old');
      }
      // "Огляд" was not opened: it has no requests yet
      expect(server.count((r) => r.url.path == '/collections' || r.url.path == '/articles'), 0);
      await shot(tester, 'homehub_narrow_home');

      await tester.tap(find.text('Огляд'));
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(HikkaNav.instance.main, MainTab.discover);
      expect(server.count((r) => r.url.path == '/collections'), greaterThan(0));
      await shot(tester, 'homehub_narrow_discover');

      HikkaNav.instance.openAnime(frieren);
      await load(tester);
      expect(find.text('Опис'), findsOneWidget);
      await shot(tester, 'homehub_narrow_anime');

      // The system "Back" button: first closes the page, then from another tab we lead to "Головна"…
      expect(HomeHub.backHandler!(), isTrue);
      await load(tester, rounds: 6);
      expect(HikkaNav.instance.top, isNull);
      expect(HikkaNav.instance.main, MainTab.discover);
      expect(HomeHub.backHandler!(), isTrue);
      await load(tester, rounds: 6);
      expect(HikkaNav.instance.main, MainTab.home);
      // …and from "Головна" we exit the app (the handler says "nothing closed")
      expect(HomeHub.backHandler!(), isFalse);

      // Returning to "Огляд" keeps its state
      await tester.tap(find.text('Огляд'));
      await load(tester, rounds: 6);
      expect(find.byType(HikkaCollectionFanCard), findsWidgets);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Списки'));
      await load(tester, rounds: 6);
      expect(find.text('Що з’явиться після входу'), findsOneWidget);
      await tester.tap(find.text('Профіль'));
      await load(tester, rounds: 6);
      expect(find.byKey(const ValueKey('guest-miki-form')), findsOneWidget);
      await shot(tester, 'homehub_narrow_profile');
    });

    testWidgets('повторний тап по вкладці повертає на її корінь', (tester) async {
      phone();
      setScreen(tester, kNarrow);
      await tester.pumpWidget(home(pad: const EdgeInsets.fromLTRB(0, 24, 0, 24)));
      await load(tester, rounds: 6);
      HikkaNav.instance.openAnime(frieren);
      await load(tester, rounds: 8);
      expect(find.text('Опис'), findsOneWidget);
      await tester.tap(find.text('Головна'));
      await load(tester, rounds: 8);
      expect(HikkaNav.instance.top, isNull);
      expect(find.text('Опис'), findsNothing);
      expect(find.text('Пошук аніме…'), findsOneWidget);
    });

    testWidgets('нижня навігація: зони дотику ≥ 48 dp, вибрана вкладка підсвічена', (tester) async {
      phone();
      setScreen(tester, kNarrow);
      await tester.pumpWidget(home(pad: const EdgeInsets.fromLTRB(0, 24, 0, 24)));
      await load(tester, rounds: 4);
      for (final tab in MainTab.values) {
        final item = find.ancestor(of: find.text(tab.label), matching: find.byType(InkWell)).first;
        final size = tester.getSize(item);
        expect(size.height, greaterThanOrEqualTo(AppPlatform.touchTarget), reason: tab.label);
        expect(size.width, greaterThanOrEqualTo(AppPlatform.touchTarget), reason: tab.label);
      }
      final semantics = tester.ensureSemantics();
      await tester.pump();
      expect(tester.getSemantics(find.bySemanticsLabel('Головна').first), containsSemantics(isButton: true, isSelected: true));
      expect(tester.getSemantics(find.bySemanticsLabel('Огляд').first), containsSemantics(isButton: true, isSelected: false));
      semantics.dispose();
    });

    testWidgets('перемикання вкладок анімоване: нова вкладка проявляється й виїжджає, пташка в навігації розростається; стан вкладки не губиться', (tester) async {
      phone();
      setScreen(tester, kNarrow);
      await tester.pumpWidget(home(pad: const EdgeInsets.fromLTRB(0, 24, 0, 24)));
      await load(tester, rounds: 6);
      HikkaNav.instance.setMain(MainTab.discover);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final enter = find.byType(HikkaTabEnter);
      expect(enter, findsWidgets);
      final opacities = tester.widgetList<Opacity>(find.descendant(of: enter, matching: find.byType(Opacity))).map((o) => o.opacity);
      expect(opacities.any((o) => o < 1), isTrue, reason: 'посеред переходу нова вкладка ще напівпрозора');
      await tester.pump(const Duration(milliseconds: 400));
      final after = tester.widgetList<Opacity>(find.descendant(of: enter, matching: find.byType(Opacity))).map((o) => o.opacity);
      expect(after.every((o) => o == 1), isTrue, reason: 'після переходу — повна видимість');
      expect(tester.takeException(), isNull);
    });

    testWidgets('десктоп: бічне меню — угорі людина й кнопка згортання, три вкладки, внизу завантаження, налаштування й версія', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(home());
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Miki Miki'), findsNothing, reason: 'угорі людина, а не знак застосунку');
      expect(find.text('M'), findsNothing);
      // At the top, the person (a guest here: grey avatar, "Гість"): the way to "Профіль"
      final profile = find.byKey(const ValueKey('sidebar-profile'));
      expect(find.descendant(of: profile, matching: find.text('Гість')), findsOneWidget);
      expect(find.descendant(of: profile, matching: find.text('Увійти в Hikka')), findsOneWidget);
      expect(find.descendant(of: profile, matching: find.byType(HikkaAvatar)), findsOneWidget);
      for (final label in ['Головна', 'Огляд', 'Списки', 'Завантаження', 'Налаштування']) {
        expect(find.text(label), findsWidgets, reason: label);
      }
      expect(tester.widgetList<AppNavItem>(find.byType(AppNavItem)).where((i) => i.label == 'Профіль'), isEmpty,
          reason: '«Профіль» — плитка людини вгорі, окремого пункту немає');
      expect(find.text('v${AppIdentity.version}'), findsOneWidget);
      // The fold button: a small control beside the person's tile, not an item of the list
      final toggle = find.byKey(const ValueKey('sidebar-toggle'));
      expect((tester.getCenter(toggle).dy - tester.getCenter(profile).dy).abs(), lessThan(6));
      expect(tester.getTopLeft(toggle).dx, greaterThan(tester.getTopRight(profile).dx - 1));
      expect(tester.getSize(toggle).height, lessThan(tester.getSize(find.widgetWithText(AppNavItem, 'Огляд')).height));
      // Downloads and settings sit at the bottom, under the tabs
      expect(tester.getTopLeft(find.byKey(const ValueKey('sidebar-downloads'))).dy,
          greaterThan(tester.getTopLeft(find.text('Списки').first).dy));
      expect(tester.getTopLeft(find.byKey(const ValueKey('sidebar-settings'))).dy,
          greaterThan(tester.getTopLeft(find.byKey(const ValueKey('sidebar-downloads'))).dy));
      expect(find.text('MyPlayer'), findsNothing);
      expect(find.text('YouTube Mobile Fork'), findsNothing);
      await shot(tester, 'homehub_desktop_home');

      await tester.tap(find.text('Огляд').first);
      await load(tester);
      expect(HikkaNav.instance.main, MainTab.discover);
      expect(find.byType(HikkaCollectionFanCard), findsWidgets);
      await shot(tester, 'homehub_desktop_discover');
      await tester.tap(find.text('Головна').first);
      await load(tester, rounds: 6);
      expect(find.text('Пошук аніме…'), findsOneWidget);

      await tester.tap(find.text('Налаштування').first);
      await tester.pump();
      expect(settingsOpened, [null]);

      // The person's tile opens "Профіль" and is lit there
      await tester.tap(profile);
      await load(tester, rounds: 6);
      expect(HikkaNav.instance.main, MainTab.profile);
      expect(tester.widget<AppNavItem>(profile).isSelected, isTrue);
    });

    testWidgets('десктоп: «Завантаження» й «Налаштування» — лише в бічному меню; «Профіль» їх не повторює', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(home());
      await load(tester);
      AppNavItem item(String key) => tester.widget<AppNavItem>(find.byKey(ValueKey(key)));

      HikkaNav.instance.setMain(MainTab.profile);
      await load(tester, rounds: 6);
      expect(find.byKey(const ValueKey('guest-miki-form')), findsOneWidget);
      expect(find.byTooltip('Завантаження'), findsNothing, reason: 'шапка профілю без кнопок: вони в меню');
      expect(find.byTooltip('Налаштування застосунку'), findsNothing);
      expect(find.byKey(const ValueKey('profile-downloads-button')), findsNothing);
      expect(find.byKey(const ValueKey('profile-settings')), findsNothing);
      expect(find.text('Про Miki Miki'), findsOneWidget, reason: '«Застосунок» гостя лишається з «Про…»');
      await shot(tester, 'homehub_desktop_profile');

      // "Завантаження" opens its page over the tab and is the lit item while it is open
      await tester.tap(find.byKey(const ValueKey('sidebar-downloads')));
      await load(tester, rounds: 4);
      expect(HikkaNav.instance.top?.kind, HikkaRouteKind.downloads);
      expect(item('sidebar-downloads').isSelected, isTrue);
      expect(item('sidebar-profile').isSelected, isFalse, reason: 'підсвічено один пункт');
      // A tab's item closes it: back to the tab's root
      await tester.tap(find.byKey(const ValueKey('sidebar-profile')));
      await load(tester, rounds: 4);
      expect(HikkaNav.instance.top, isNull);
      expect(item('sidebar-downloads').isSelected, isFalse);
      expect(item('sidebar-profile').isSelected, isTrue);
      expect(item('sidebar-settings').dot, isFalse, reason: 'оновлення немає — крапки немає');
      expect(tester.takeException(), isNull);
    });

    testWidgets('десктоп: є оновлення — крапка на «Налаштуваннях» у меню, підказка, відкривається «Про застосунок»', (tester) async {
      final saved = AppUpdater.instance;
      addTearDown(() => AppUpdater.instance = saved);
      final store = <String, dynamic>{};
      final u = AppUpdater.instance = AppUpdater(
        load: () => store,
        save: (d) => store
          ..clear()
          ..addAll(d),
        currentVersion: '1.1.0',
        isAndroid: () => false,
        isWindows: () => false,
        dir: () => Directory.systemTemp.path,
      );
      // Skipped: the update window does not pop up over the test
      u.skip('1.2.0');
      u.state.value = const UpdateAvailable(UpdateInfo(version: '1.2.0', notes: '', pageUrl: 'https://x/r', downloadUrl: 'https://x/a.apk', size: 1));
      setScreen(tester, kDesktop);
      await tester.pumpWidget(home());
      await load(tester);
      expect(UpdatePrompt.isOpen, isFalse);
      expect(tester.widget<AppNavItem>(find.byKey(const ValueKey('sidebar-settings'))).dot, isTrue);
      expect(find.byKey(const ValueKey('nav-item-dot')), findsOneWidget);
      expect(find.byTooltip('Є оновлення: версія 1.2.0'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sidebar-settings')));
      await tester.pump();
      expect(settingsOpened, [AppSettingsDialog.tabAbout]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('десктоп: бічна панель згортається у вузьку смугу (іконки з підписами під ними) і розгортається; стан запам’ятовується', (tester) async {
      addTearDown(() => StorageService.saveSidebarRail(false));
      setScreen(tester, kDesktop);
      await tester.pumpWidget(home());
      await load(tester);
      double width() => tester.getSize(find.byType(AppSidebar)).width;
      final toggle = find.byKey(const ValueKey('sidebar-toggle'));
      final profile = find.byKey(const ValueKey('sidebar-profile'));
      expect(width(), 220);
      expect(find.text('Увійти в Hikka'), findsOneWidget, reason: 'другий рядок плитки людини');
      expect(find.byTooltip('Згорнути бічну панель'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('sidebar-toggle')));
      await load(tester);
      expect(width(), AppSidebar.railWidth);
      expect(StorageService.getSidebarRail(), isTrue);
      expect(find.byTooltip('Розгорнути бічну панель'), findsOneWidget);
      // At the very top the small fold button, under it the person: avatar with the name under it (no second line)
      expect(tester.getBottomLeft(toggle).dy, lessThanOrEqualTo(tester.getTopLeft(profile).dy));
      expect((tester.getCenter(toggle).dx - tester.getCenter(profile).dx).abs(), lessThan(1.5));
      expect(tester.getSize(toggle).height, lessThan(tester.getSize(profile).height / 1.5));
      final avatar = find.descendant(of: profile, matching: find.byType(HikkaAvatar));
      expect(tester.getCenter(find.descendant(of: profile, matching: find.text('Гість'))).dy, greaterThan(tester.getBottomLeft(avatar).dy));
      expect(find.text('Увійти в Hikka'), findsNothing);
      // Every item keeps its label, under the icon
      for (final label in ['Головна', 'Огляд', 'Списки', 'Завантаження', 'Налаштування']) {
        final tile = find.widgetWithText(AppNavItem, label);
        expect(tile, findsOneWidget, reason: label);
        final icon = find.descendant(of: tile, matching: find.byType(Icon)).first;
        final text = find.descendant(of: tile, matching: find.text(label));
        expect(tester.getCenter(text).dy, greaterThan(tester.getBottomLeft(icon).dy), reason: '$label — під іконкою');
        expect((tester.getCenter(text).dx - tester.getCenter(icon).dx).abs(), lessThan(1.5), reason: '$label — по центру');
        expect(tester.getSize(tile).width, lessThanOrEqualTo(AppSidebar.railWidth));
      }
      expect(find.text('v${AppIdentity.version}'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await shot(tester, 'homehub_desktop_rail');

      // The items work as before
      await tester.tap(find.text('Огляд').first);
      await load(tester);
      expect(HikkaNav.instance.main, MainTab.discover);
      await tester.tap(find.byKey(const ValueKey('sidebar-downloads')));
      await load(tester, rounds: 4);
      expect(HikkaNav.instance.top?.kind, HikkaRouteKind.downloads);
      await shot(tester, 'homehub_desktop_rail_downloads');

      // A new launch keeps the rail
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(home());
      await load(tester);
      expect(width(), AppSidebar.railWidth);

      await tester.tap(find.byKey(const ValueKey('sidebar-toggle')));
      await load(tester);
      expect(width(), 220);
      expect(StorageService.getSidebarRail(), isFalse);
      expect(find.text('Увійти в Hikka'), findsOneWidget);
    });

    testWidgets('після відтворення (HomeHub перебудовано) людина лишається на тій самій сторінці', (tester) async {
      phone();
      setScreen(tester, kNarrow);
      await tester.pumpWidget(home(pad: const EdgeInsets.fromLTRB(0, 24, 0, 24)));
      await load(tester, rounds: 6);
      await tester.tap(find.text('Огляд'));
      await load(tester);
      HikkaNav.instance.openCharacter('frieren-7f706c');
      await load(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.pumpWidget(home(pad: const EdgeInsets.fromLTRB(0, 24, 0, 24)));
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Персонаж'), findsOneWidget);
      expect(find.text('Озвучення'), findsOneWidget);
    });
  });

  // ── States and edge cases ─────────────────────────────────────────────────

  group('Стани', () {
    testWidgets('сторінка 18+ закрита, доки її не відкрито вручну', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.openAnime(FakeHikka.adultSlug);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Контент 18+ прихований'), findsOneWidget);
      expect(find.text('Опис'), findsNothing);
      expect(find.text('Персонажі'), findsNothing);
      await shot(tester, 'adult_gate');
      await tester.tap(find.text('Показати цю сторінку'));
      await load(tester);
      expect(find.text('Контент 18+ прихований'), findsNothing);
      expect(find.text('Опис'), findsOneWidget);
    });

    testWidgets('18+ дозволено в налаштуваннях — сторінка відкрита одразу', (tester) async {
      HikkaPrefs.instance.allowAdult = true;
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.openAnime(FakeHikka.adultSlug);
      await load(tester);
      expect(find.text('Контент 18+ прихований'), findsNothing);
      expect(find.text('Опис'), findsOneWidget);
    });

    testWidgets('без мережі: зрозуміла помилка, «Повторити» піднімає полицю', (tester) async {
      setScreen(tester, kDesktop);
      server.offline = true;
      await tester.pumpWidget(hub());
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Немає зв’язку з Hikka. Перевірте інтернет.'), findsWidgets);
      await shot(tester, 'offline_home');
      // There are several buttons (ticker, banners, shelves): we take the one by the first shelf, which is on screen
      final retry = find.text('Повторити');
      expect(retry, findsNWidgets(7));
      server.offline = false;
      await tester.tap(retry.at(2));
      await load(tester);
      expect(find.byType(HikkaAnimeCard), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('аніме, якого немає: помилка «Нічого не знайдено»', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.openAnime('there-is-no-such-anime');
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Нічого не знайдено.'), findsOneWidget);
    });

    testWidgets('колекції чи статті, якої немає: помилка «Нічого не знайдено»', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.openCollection('нема-такої');
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Нічого не знайдено.'), findsOneWidget);
      HikkaNav.instance.openArticle('нема-такої');
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Нічого не знайдено.'), findsOneWidget);
    });

    testWidgets('«Оновити» скидає кеш і перезавантажує відкриту сторінку', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.openAnime(frieren);
      await load(tester);
      final before = server.count((r) => r.url.path == '/anime/$frieren');
      expect(before, 1);
      final rootBefore = server.count((r) => r.url.path == '/schedule/anime' || r.url.path == '/anime' && r.method == 'POST');
      await tester.tap(find.byTooltip('Оновити'));
      await load(tester);
      expect(server.count((r) => r.url.path == '/anime/$frieren'), 2);
      expect(find.text('Опис'), findsOneWidget);
      // Tabs under a page are not reloaded: that is extra traffic
      expect(server.count((r) => r.url.path == '/schedule/anime' || r.url.path == '/anime' && r.method == 'POST'), rootBefore);
      expect(tester.takeException(), isNull);
    });

    testWidgets('«Оновити» на ПК: кнопка поруч зі сповіщеннями перезавантажує «Головну»', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester);
      final before = server.count((r) => r.url.path == '/schedule/anime');
      expect(before, greaterThan(0));
      await tester.tap(find.byTooltip('Оновити'));
      await load(tester);
      expect(server.count((r) => r.url.path == '/schedule/anime'), greaterThan(before));
      expect(tester.takeException(), isNull);
    });

    testWidgets('«Оновити» не закриває сторінку 18+, яку вже відкрили', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.openAnime(FakeHikka.adultSlug);
      await load(tester);
      await tester.tap(find.text('Показати цю сторінку'));
      await load(tester);
      expect(find.text('Опис'), findsOneWidget);
      await tester.tap(find.byTooltip('Оновити'));
      await load(tester);
      expect(find.text('Контент 18+ прихований'), findsNothing);
      expect(find.text('Опис'), findsOneWidget);
    });

    testWidgets('мова назв: англійська змінює шапку сторінки та картки', (tester) async {
      setScreen(tester, kDesktop);
      HikkaPrefs.instance.titleLang = HikkaTitleLang.en;
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.openAnime(frieren);
      await load(tester);
      expect(find.text("Frieren: Beyond Journey's End"), findsWidgets);
      HikkaPrefs.instance.titleLang = HikkaTitleLang.ja;
      await load(tester, rounds: 4);
      expect(find.text('Sousou no Frieren'), findsWidgets);
    });

    testWidgets('пошук у каталозі й у персонажах: запит іде після паузи', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.setTab(HikkaTab.anime);
      await load(tester);
      final calls = server.count((r) => r.url.path == '/anime' && r.body!.contains('"query"'));
      await tester.enterText(find.byType(TextField).first, 'Фрірен');
      await tester.pump(const Duration(milliseconds: 200));
      expect(server.count((r) => r.url.path == '/anime' && r.body!.contains('"query"')), calls, reason: 'до паузи запиту немає');
      await load(tester);
      expect(server.count((r) => r.url.path == '/anime' && r.body!.contains('"query"')), calls + 1);

      HikkaNav.instance.setTab(HikkaTab.characters);
      await load(tester);
      await tester.enterText(find.byType(TextField).first, 'Фрірен');
      await load(tester);
      expect(find.byType(HikkaCharacterCard), findsWidgets);
      expect(find.text('Персонажів не знайдено'), findsNothing);
    });

    testWidgets('жанр на сторінці аніме відкриває каталог із цим жанром', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.openAnime(frieren);
      await load(tester);
      await tester.tap(find.text('Пригоди').first);
      await load(tester);
      expect(HikkaNav.instance.main, MainTab.discover);
      expect(HikkaNav.instance.tab, HikkaTab.anime);
      expect(HikkaNav.instance.top, isNull);
      final body = server.log.where((r) => r.url.path == '/anime' && r.method == 'POST').last.body!;
      expect(body, contains('"genres":["adventure"]'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('посилання на сайт у шапці сторінки відкриваються в браузері', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 4);
      HikkaNav.instance.openAnime(frieren);
      await load(tester);
      await tester.tap(find.byTooltip('Відкрити на hikka.io'));
      await tester.pump();
      expect(opened, ['https://hikka.io/anime/$frieren']);
    });

    testWidgets('картинки: перший показ качає, повторний береться з диска', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 30);
      final first = HikkaImageStore.instance;
      expect(first.downloads, greaterThan(5));
      final size = await tester.runAsync(first.diskSize);
      expect(size, greaterThan(0));
      expect(PaintingBinding.instance.imageCache.currentSize, greaterThan(0), reason: 'картинки розкодовані й показані');

      // "Fresh launch": another store instance on the same folder and a silent image server
      await tester.pumpWidget(const SizedBox());
      PaintingBinding.instance.imageCache.clear();
      final second = HikkaImageStore(dir: env.imageDir, fetcher: (url) async => throw Exception('offline'));
      HikkaImageStore.instance = second;
      await tester.pumpWidget(hub());
      await load(tester, rounds: 30);
      expect(second.downloads, 0, reason: 'усе береться з диска');
      expect(PaintingBinding.instance.imageCache.currentSize, greaterThan(0));
      expect(tester.takeException(), isNull);

      // Clearing the cache frees space
      final freed = await tester.runAsync(second.clear);
      expect(freed, greaterThanOrEqualTo(size!));
      expect(await tester.runAsync(second.diskSize), 0);
    });
  });

  // ── Narrow window on desktop ───────────────────────────────────────────────

  group('Вузьке вікно десктопу', () {
    for (final size in const [Size(700, 700), Size(520, 700)]) {
      final w = size.width.toInt();
      testWidgets('$w px: головна, розділи «Огляду» і сторінки без переповнення', (tester) async {
        setScreen(tester, size);
        await tester.pumpWidget(hub());
        await load(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Пошук аніме…'), findsOneWidget);
        await shot(tester, 'home_win$w');

        HikkaNav.instance.setMain(MainTab.discover);
        await load(tester, rounds: 8);
        for (final t in HikkaTab.values) {
          expect(find.text(t.label), findsWidgets, reason: t.label);
        }
        await shot(tester, 'discover_win$w');
        for (final tab in HikkaTab.values) {
          HikkaNav.instance.setTab(tab);
          await load(tester, rounds: 10);
          expect(tester.takeException(), isNull, reason: tab.label);
        }
        for (final tab in [MainTab.lists, MainTab.profile]) {
          HikkaNav.instance.setMain(tab);
          await load(tester, rounds: 6);
          expect(tester.takeException(), isNull, reason: tab.label);
        }

        HikkaNav.instance.openAnime(frieren);
        await load(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Опис'), findsOneWidget);
        await shot(tester, 'anime_win$w');
        await scrollPage(tester, 500);
        expect(tester.takeException(), isNull);

        HikkaNav.instance.openCharacter('frieren-7f706c');
        await load(tester);
        expect(tester.takeException(), isNull);
        HikkaNav.instance.openFranchise(frieren);
        await load(tester);
        expect(tester.takeException(), isNull);
        expect(find.byType(HikkaAnimeRow), findsNWidgets(4));
        HikkaNav.instance.openCollection('ff0f841a-7e7f-4cae-b61f-db123dcbab8b');
        await load(tester);
        expect(tester.takeException(), isNull);
        HikkaNav.instance.openArticle('systema-stattey-tak-yak-neyu-korystuvatys-63a557');
        await load(tester);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('вікно розтягується й стискається: заголовок перебудовується без втрат стану', (tester) async {
      setScreen(tester, kDesktop);
      await tester.pumpWidget(hub());
      await load(tester, rounds: 6);
      HikkaNav.instance.setTab(HikkaTab.characters);
      await load(tester, rounds: 6);
      tester.view.physicalSize = const Size(560, 700);
      await load(tester, rounds: 4);
      expect(tester.takeException(), isNull);
      expect(HikkaNav.instance.tab, HikkaTab.characters);
      expect(find.byType(HikkaCharacterCard), findsWidgets);
      tester.view.physicalSize = kDesktop;
      await load(tester, rounds: 4);
      expect(tester.takeException(), isNull);
      expect(find.byType(HikkaCharacterCard), findsWidgets);
    });
  });
}
