import 'dart:io';
import 'dart:typed_data';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:miki_miki/models/hikka_user_models.dart';
import 'package:miki_miki/services/backend_client.dart';
import 'package:miki_miki/services/hikka_api.dart';
import 'package:miki_miki/services/hikka_auth.dart';
import 'package:miki_miki/services/hikka_client_key.dart';
import 'package:miki_miki/services/hikka_images.dart';
import 'package:miki_miki/services/hikka_lists.dart';
import 'package:miki_miki/services/hikka_nav.dart';
import 'package:miki_miki/services/miki_account.dart';
import 'package:miki_miki/services/miki_comments.dart';
import 'package:miki_miki/services/miki_media.dart';
import 'package:miki_miki/widgets/miki/miki_media_ui.dart';
import 'package:miki_miki/services/miki_rich_text.dart';
import 'package:miki_miki/services/moon_catalog.dart';

import 'moon_catalog_test.dart' show fakeMoon;
import 'package:miki_miki/services/miki_presence.dart';
import 'package:miki_miki/models/miki_profile_models.dart';
import 'package:miki_miki/services/storage_service.dart';
import 'package:miki_miki/services/ui_theme_service.dart';
import 'package:miki_miki/utils/platform_info.dart';
import 'package:miki_miki/widgets/hikka/hikka_account_ui.dart' show HikkaLoginButton;
import 'package:miki_miki/widgets/hikka/hikka_cards.dart';
import 'package:miki_miki/widgets/hikka/hikka_common.dart';
import 'package:miki_miki/widgets/hikka/hikka_hub.dart';
import 'package:miki_miki/widgets/hikka/hikka_list_sheet.dart';
import 'package:miki_miki/widgets/hikka/hikka_page_kit.dart';
import 'package:miki_miki/widgets/hikka/hikka_user_profile.dart';
import 'package:miki_miki/widgets/home_hub.dart';
import 'package:miki_miki/widgets/app_ui_kit.dart' show AppNavItem;
import 'package:miki_miki/widgets/design_kit.dart';

import 'support/fakes.dart';
import 'support/hikka_account_fakes.dart';
import 'support/hikka_fakes.dart';
import 'support/miki_fakes.dart';

const Size kDesktop = Size(1280, 720);
const Size kNarrow = Size(360, 780);

const String frieren = 'sousou-no-frieren-ad4e3e';
const String aot = 'shingeki-no-kyojin-0cf69a'; // 25 episodes
const String deathNote = 'death-note-e967c4'; // 37 episodes
const String onePunch = 'one-punch-man-fccb30'; // 12 episodes
const String kimetsu = 'kimetsu-no-yaiba-6d4c98';

void setScreen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// Gives time to the (fake) network, the disk and the image decoder: they live in real time
Future<void> load(WidgetTester tester, {int rounds = 12}) async {
  for (int i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> shot(WidgetTester tester, String name) =>
    expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/hikka_$name.png'));

/// The "tester" account on the fake Hikka server: lists, favorites, sign-in. It changes with requests like a real one.
class FakeAccountServer {
  final FakeHikka server;
  final Map<String, Map<String, dynamic>> mine = {};
  final Set<String> favourites = {};

  /// "METHOD /path" of all account requests in order
  final List<String> calls = [];
  final List<Map<String, dynamic>> tokenBodies = [];
  final List<Map<String, dynamic>> listBodies = [];
  final List<String?> authHeaders = [];

  /// Hikka's comments of every title (one with a reply) and what was written there
  final List<Map<String, dynamic>> hikkaWritten = [];
  final Map<String, dynamic> hikkaComments = {
    'pagination': {'total': 2, 'pages': 1, 'page': 1},
    'list': [
      {
        'reference': '0b6c4d2e-1f3a-4b5c-8d9e-0f1a2b3c4d5e',
        'author': {...kMe, 'username': 'other'},
        'text': 'Найкращий сезон. **Без питань.**',
        'created': 1765700000,
        'updated': 1765700000,
        'vote_score': 12,
        'total_replies': 1,
        'depth': 1,
        'replies': [
          {'reference': '11111111-1f3a-4b5c-8d9e-0f1a2b3c4d5e', 'author': {...kMe, 'username': 'tester'}, 'text': 'Згоден!', 'created': 1765710000, 'vote_score': 2, 'depth': 2, 'replies': []},
        ],
      },
    ],
  };

  FakeAccountServer(this.server) {
    server.interceptor = _handle;
  }

  Map<String, dynamic> animeJson(String slug) {
    if (slug == frieren) return sampleMap('info.json');
    return server.animeList.firstWhere((a) => a['slug'] == slug);
  }

  Map<String, dynamic> watchJson(String slug, {required String status, int episodes = 0, int score = 0}) => {
        'reference': 'w-$slug',
        'note': null,
        'updated': 10,
        'created': 5,
        'status': status,
        'rewatches': 0,
        'duration': 0,
        'episodes': episodes,
        'score': score,
        'start_date': null,
        'end_date': null,
        'anime': animeJson(slug),
      };

  void seed() {
    mine
      ..clear()
      ..[aot] = watchJson(aot, status: 'watching', episodes: 5, score: 8)
      ..[deathNote] = watchJson(deathNote, status: 'watching', episodes: 3)
      ..[onePunch] = watchJson(onePunch, status: 'planned')
      ..[frieren] = watchJson(frieren, status: 'completed', episodes: 28, score: 9);
    favourites
      ..clear()
      ..add(kimetsu);
  }

  HikkaResponse _ok(Object? body) => HikkaResponse(200, jsonEncode(body));

  /// November 12, 2025 (Wednesday), UTC midnight: activity days and history are counted from it so screenshots do not depend on the date
  static const int profileDay = 1762905600;

  /// Public profile: `/user/{u}`, `/user/{u}/stats`, `/user/{u}/activity`, `/follow/{u}/stats`, `/history/user/{u}`,
  /// favorite characters. For unknown users, 404.
  HikkaResponse? _profile(HikkaRequest r, List<String> segs) {
    if (segs.isEmpty || segs.first == 'auth') return null;
    final known = {'tester', 'other'};
    String? name;
    if (segs.first == 'user' && segs.length >= 2 && segs[1] != 'me') name = segs[1];
    if (segs.first == 'follow' && segs.length == 3 && segs[2] == 'stats') name = segs[1];
    if (segs.first == 'follow' && segs.length == 3 && (segs[2] == 'followers' || segs[2] == 'following')) {
      // Hikka's followers / following: "other" on one side, "senko" on the other
      final who = segs[2] == 'followers' ? 'other' : 'senko';
      return _ok({
        'pagination': {'total': 1, 'pages': 1, 'page': 1},
        'list': [
          {...kMe, 'username': who, 'reference': 'ref-$who'},
        ],
      });
    }
    if (segs.first == 'history' && segs.length == 3 && segs[1] == 'user') name = segs[2];
    if (segs.first == 'favourite' && segs.length == 4 && segs[1] == 'character') name = segs[2];
    if (name == null) return null;
    calls.add('${r.method} ${r.url.path}');
    if (!known.contains(name)) return _err(404, 'user:not_found');
    if (segs.first == 'user' && segs.length == 2) {
      return _ok({
        ...kMe,
        'username': name,
        'created': 1705190224,
        'description': name == 'tester' ? 'Дивлюсь усе, що виходить' : null,
        'cover': null,
        'role': name == 'tester' ? 'moderator' : 'user',
        'links': [
          {'url': 'https://t.me/tester', 'text': 'Telegram', 'icon': 'telegram'},
        ],
      });
    }
    if (segs.first == 'user' && segs[2] == 'stats') {
      return _ok({
        'favourites_count': {'anime': favourites.length, 'character': 1, 'collection': 0, 'manga': 2},
        'comments_count': 741,
        'reviews_count': 2,
        'edits_count': 5552,
      });
    }
    if (segs.first == 'user' && segs[2] == 'activity') {
      return _ok([
        for (int i = 364; i >= 0; i--) {'timestamp': profileDay - i * 86400, 'actions': (i * 7) % 11 == 0 ? 0 : (i * 13) % 37},
      ]);
    }
    if (segs.first == 'follow') return _ok({'followers': 42, 'following': 60});
    if (segs.first == 'favourite') {
      return _ok(_page([
        {'slug': 'afghanis-tan-6d7b4b', 'name_ua': 'Афганіс-тан', 'name_en': 'Afghanis-tan', 'image': null, 'synonyms': []},
      ]));
    }
    // History: two events "today" (November 12, 2025) and two a day earlier; one is about manga (not shown)
    Map<String, dynamic> h(String ref, int time, String type, Map<String, dynamic> before, Map<String, dynamic> after, {Map<String, dynamic>? content, bool isNew = false}) => {
          'reference': ref,
          'created': time,
          'updated': time,
          'history_type': type,
          'user': kMe,
          'content': content,
          'data': {'before': before, 'after': after, if (type == 'watch') 'new_watch': isNew},
        };
    final day = profileDay - 3600; // November 11, 2025, 23:00 UTC
    return _ok({
      'pagination': {'total': 5, 'pages': 1, 'page': 1},
      'list': [
        h('h1', profileDay + 13 * 3600, 'watch', {'episodes': 4}, {'episodes': 5}, content: animeJson(aot)),
        h('h2', profileDay + 9 * 3600, 'watch', {'status': 'watching', 'episodes': 26}, {'status': 'completed', 'episodes': 28}, content: animeJson(frieren)),
        h('h3', day - 2 * 3600, 'read_manga', {'chapters': 1}, {'chapters': 2}, content: {'data_type': 'manga', 'slug': 'm', 'title_ua': 'Манґа'}),
        h('h4', day - 3 * 3600, 'watch', {}, {'status': 'planned', 'episodes': 0}, content: animeJson(onePunch), isNew: true),
        h('h5', day - 5 * 3600, 'favourite_anime_add', {}, {}, content: animeJson(kimetsu)),
      ],
    });
  }
  HikkaResponse _err(int status, String code) => HikkaResponse(status, jsonEncode({'code': code, 'message': code}));

  Map<String, dynamic> _page(List<Map<String, dynamic>> items) => {
        'pagination': {'total': items.length, 'pages': 1, 'page': 1},
        'list': items,
      };

  HikkaResponse? _handle(HikkaRequest r) {
    final p = r.url.path;
    final segs = p.split('/').where((s) => s.isNotEmpty).toList();
    final body = r.body == null ? const <String, dynamic>{} : jsonDecode(r.body!) as Map<String, dynamic>;
    // People search and a title's comments (Miki Miki's tests)
    if (r.method == 'POST' && p == '/user/list') {
      final q = '${(jsonDecode(r.body ?? '{}') as Map)['query']}'.toLowerCase();
      return _ok([for (final n in ['tester', 'other', 'frieren_fan_hk']) if (n.contains(q)) {...kMe, 'username': n}]);
    }
    if (segs.length == 4 && segs[0] == 'comments' && segs[1] == 'anime' && segs[3] == 'list') return _ok(hikkaComments);
    if (r.method == 'PUT' && segs.length == 3 && segs[0] == 'comments' && segs[1] == 'anime') {
      hikkaWritten.add(jsonDecode(r.body!) as Map<String, dynamic>);
      return _ok({...hikkaComments['list'][0], 'reference': '99999999-0000-0000-0000-000000000000', 'text': hikkaWritten.last['text']});
    }
    if (segs.length == 3 && segs[0] == 'comments' && segs[1] == 'thread') return _ok(hikkaComments['list'][0]);
    final profile = _profile(r, segs);
    if (profile != null) return profile;
    final isAccount = p == '/auth/token' || p.startsWith('/auth/') || p == '/user/me' || segs.firstOrNull == 'watch' || segs.firstOrNull == 'favourite';
    if (!isAccount) return null;
    calls.add('${r.method} $p');
    if (segs.firstOrNull == 'watch' || segs.firstOrNull == 'favourite') authHeaders.add(r.headers['auth']);

    if (r.method == 'POST' && p == '/auth/token') {
      tokenBodies.add(body);
      return _ok({'secret': 'tok-ui', 'created': 1, 'expiration': 2});
    }
    if (r.method == 'GET' && p == '/user/me') return _ok(kMe);
    if (r.method == 'GET' && p == '/auth/token/info') return _ok({'reference': 'token-ref-1'});
    if (r.method == 'DELETE' && segs.length == 3 && segs[0] == 'auth' && segs[1] == 'token') return _ok({'success': true});

    if (segs.firstOrNull == 'watch') {
      if (r.method == 'POST' && segs.length == 3 && segs[2] == 'list') {
        listBodies.add(body);
        final status = body['watch_status'];
        return _ok(_page([
          for (final e in mine.values)
            if (e['status'] == status) e,
        ]));
      }
      if (r.method == 'GET' && segs.length == 3 && segs[2] == 'stats') {
        int n(String s) => mine.values.where((e) => e['status'] == s).length;
        return _ok({'duration': 0, 'watching': n('watching'), 'planned': n('planned'), 'completed': n('completed'), 'on_hold': n('on_hold'), 'dropped': n('dropped')});
      }
      if (segs.length == 2) {
        final slug = segs[1];
        switch (r.method) {
          case 'GET':
            return mine[slug] == null ? _err(404, 'watch:not_found') : _ok(mine[slug]);
          case 'PUT':
            return _ok(mine[slug] = watchJson(slug, status: body['status'] as String, episodes: body['episodes'] as int, score: (body['score'] as int?) ?? 0));
          case 'DELETE':
            mine.remove(slug);
            return _ok({'success': true});
        }
      }
    }
    if (segs.firstOrNull == 'favourite' && segs.length >= 3 && segs[1] == 'anime') {
      if (r.method == 'POST' && segs.length == 4 && segs[3] == 'list') {
        return _ok(_page([for (final s in favourites) animeJson(s)]));
      }
      if (segs.length == 3) {
        final slug = segs[2];
        switch (r.method) {
          case 'GET':
            return favourites.contains(slug) ? _ok({'success': true}) : _err(404, 'favourite:not_found');
          case 'PUT':
            favourites.add(slug);
            return _ok({'success': true});
          case 'DELETE':
            favourites.remove(slug);
            return _ok({'success': true});
        }
      }
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HikkaTestEnv env;
  late FakeAccountServer account;
  late FakeBackend backend;
  late FakeMikiServer miki;

  setUpAll(() async {
    await loadTestFonts();
  });

  setUp(() {
    uiTheme.setThemeMode('dark');
    env = HikkaTestEnv();
    account = FakeAccountServer(env.server)..seed();
    HikkaClientKey.testReference = 'ui-client';
    backend = FakeBackend();
    BackendClient.instance = backend.client();
    miki = FakeMikiServer();
    final mikiClient = miki.client();
    MikiAccount.instance = MikiAccount(
      backend: () => mikiClient,
      load: () => {},
      save: (_) {},
      urlOpener: (url) async {
        env.opened.add(url);
        return true;
      },
      hikkaToken: () => HikkaAuth.instance.token,
      googlePoll: const Duration(milliseconds: 20),
    );
    MikiSocial.instance = MikiSocial(backend: () => mikiClient);
    MikiCommentsApi.instance = MikiCommentsApi(backend: () => mikiClient);
    MikiMediaApi.instance = MikiMediaApi(backend: () => mikiClient);
    HomeHub.debugReset();
  });

  tearDown(() {
    HikkaClientKey.testReference = null;
    AppPlatform.debugMobile = null;
    env.dispose();
  });

  /// The person is already signed in (the token and profile are saved)
  void signIn({bool sync = true}) {
    HikkaAuth.instance = HikkaAuth(
      load: () => {'token': 'tok-ui', 'me': Map<String, dynamic>.of(kMe), if (!sync) 'sync': false},
      save: (_) {},
      urlOpener: (url) async {
        env.opened.add(url);
        return true;
      },
      loopbackFactory: () async => null,
    );
    HikkaMyList.instance = HikkaMyList();
  }

  Widget hub({double scale = 1.0}) => MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: uiTheme.bgPrimary,
          body: HikkaHub(scale: scale, onOpenSettings: ({int? tab}) {}, localLibraryBuilder: (_) => const SizedBox(), settingsBuilder: (_) => const Center(child: Text('НАЛАШТУВАННЯ'))),
        ),
      );

  Future<void> openTab(WidgetTester tester, MainTab tab, {Size size = kDesktop}) async {
    setScreen(tester, size);
    await tester.pumpWidget(hub());
    await load(tester, rounds: 4);
    HikkaNav.instance.setMain(tab);
    await load(tester, rounds: 8);
    expect(tester.takeException(), isNull);
  }

  /// The grey line under a card in "Дивлюсь": "5 з 25"
  String progressLine(String slug, int episodes) {
    final total = account.animeJson(slug)['episodes_total'];
    return total is int && total > 0 ? '$episodes з $total' : '$episodes';
  }

  /// A pill tab by its label (the counter is a separate grey text inside it)
  Finder tab(String label) => find.ancestor(of: find.text(label), matching: find.byType(AppPillTab)).first;

  group('списки: фільтр і оновлення', () {
    testWidgets('телефон: кнопки «Оновити» немає, є фільтр; сортування за замовчуванням — нещодавно оновлені; потяг вниз оновлює', (tester) async {
      AppPlatform.debugMobile = true;
      signIn();
      await openTab(tester, MainTab.lists, size: kNarrow);
      expect(find.byTooltip('Оновити'), findsNothing);
      expect(find.byTooltip('Фільтри й сортування'), findsOneWidget);
      expect(account.listBodies.last['sort'], ['watch_updated:desc']);
      expect(account.listBodies.last['watch_status'], 'watching');

      final before = account.listBodies.length;
      await tester.fling(find.byType(HikkaAnimeCard).first, const Offset(0, 500), 1500);
      await load(tester, rounds: 10);
      expect(account.listBodies.length, greaterThan(before), reason: 'потяг вниз перезавантажив список');
      expect(tester.takeException(), isNull);
    });

    testWidgets('фільтр відкривається, застосування перезавантажує список із новим тілом запиту', (tester) async {
      signIn();
      await openTab(tester, MainTab.lists, size: kNarrow);
      final before = account.listBodies.length;
      await tester.tap(find.byTooltip('Фільтри й сортування'));
      await load(tester, rounds: 6);
      expect(find.text('Сортування й фільтри'), findsOneWidget);
      expect(find.text('Оновлені'), findsWidgets);
      final show = find.textContaining(RegExp(r'^Показати'));
      expect(show, findsOneWidget);
      await tester.tap(show);
      await load(tester, rounds: 8);
      expect(find.text('Сортування й фільтри'), findsNothing);
      expect(account.listBodies.length, greaterThan(before));
      expect(tester.takeException(), isNull);
    });

    testWidgets('ПК: кнопка «Оновити» лишається', (tester) async {
      signIn();
      await openTab(tester, MainTab.lists);
      expect(find.byTooltip('Оновити'), findsOneWidget);
      expect(find.byTooltip('Фільтри й сортування'), findsOneWidget);
    });
  });

  group('картки каталогу', () {
    testWidgets('каталог: чисті постери без плашок статусу й оцінки; рік і оцінка сірим під назвою', (tester) async {
      signIn();
      await HikkaMyList.instance.loadIndex();
      HikkaNav.instance.setTab(HikkaTab.anime);
      await openTab(tester, MainTab.discover, size: kNarrow);
      await load(tester, rounds: 10);
      expect(find.text('Дивлюсь'), findsNothing, reason: 'статусу на постері немає');
      expect(find.byIcon(Symbols.star_rounded), findsNothing, reason: 'оцінка — сірим під назвою, без зірки-плашки');
      expect(find.byType(HikkaMetaLine), findsWidgets);
      await shot(tester, 'catalog_cards_narrow');
    });
  });

  group('«Списки» після входу', () {
    testWidgets('вкладки з лічильниками, картки з прогресом і оцінкою, порожня вкладка', (tester) async {
      signIn();
      await openTab(tester, MainTab.lists);

      expect(find.text('Списки'), findsOneWidget);
      expect(find.text('tester'), findsOneWidget, reason: 'під заголовком — імʼя користувача');
      expect(find.text('Увійдіть через Hikka'), findsNothing);
      for (final (label, n) in [('Дивлюсь', '2'), ('У планах', '1'), ('Переглянуто', '1'), ('Відкладено', '0'), ('Кинуто', '0')]) {
        expect(find.descendant(of: tab(label), matching: find.text(n)), findsOneWidget, reason: '$label $n');
      }
      expect(find.text('Улюблене'), findsOneWidget);
      expect(find.byType(HikkaAnimeCard), findsNWidgets(2));
      // Progress: "5 з 25 · ★ 8" in grey under the title and a thin bar on the poster
      expect(find.byWidgetPredicate((w) => w is HikkaMetaLine && w.text.startsWith(progressLine(aot, 5)) && w.text.contains('★ 8')), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is HikkaMetaLine && w.text == progressLine(deathNote, 3)), findsOneWidget);
      expect(find.byType(HikkaProgressBar), findsNWidgets(2));
      expect(find.text('Оновлені нещодавно'), findsOneWidget, reason: 'тихий рядок сортування');
      await shot(tester, 'lists_signed_in_desktop');

      await tester.tap(tab('У планах'));
      await load(tester, rounds: 6);
      expect(find.byType(HikkaAnimeCard), findsOneWidget);
      expect(find.byType(HikkaProgressBar), findsNothing, reason: 'у «У планах» прогресу немає');

      await tester.tap(tab('Відкладено'));
      await load(tester, rounds: 6);
      expect(find.byType(HikkaAnimeCard), findsNothing);
      expect(find.text('Відкладеного немає'), findsOneWidget);
      expect(find.text('Перейти до огляду'), findsOneWidget);

      await tester.tap(find.text('Улюблене'));
      await load(tester, rounds: 6);
      expect(find.byType(HikkaAnimeCard), findsOneWidget);
      expect(account.calls, contains('POST /favourite/anime/tester/list'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('довге натискання на картці прибирає тайтл зі списку, лічильник зменшується', (tester) async {
      signIn();
      await openTab(tester, MainTab.lists);
      expect(find.byType(HikkaAnimeCard), findsNWidgets(2));

      await tester.longPress(find.byType(HikkaAnimeCard).first);
      await load(tester, rounds: 4);
      expect(find.text('Продовжити · серія 6'), findsOneWidget, reason: 'переглянуто 5');
      expect(find.text('Мій список…'), findsOneWidget);
      expect(find.text('Прибрати зі списку'), findsOneWidget);
      await tester.tap(find.text('Прибрати зі списку'));
      await load(tester, rounds: 10);

      expect(account.calls, contains('DELETE /watch/$aot'));
      expect(account.mine.containsKey(aot), isFalse);
      expect(find.byType(HikkaAnimeCard), findsOneWidget);
      expect(find.descendant(of: tab('Дивлюсь'), matching: find.text('1')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('поки вкладка вантажиться, видно сітку-заглушку, а не порожнечу чи коло', (tester) async {
      signIn();
      AppPlatform.debugMobile = true;
      await openTab(tester, MainTab.lists, size: kNarrow);
      await tester.tap(find.textContaining('Переглянуто'));
      await tester.pump();
      expect(find.byType(HikkaCardSkeleton), findsWidgets);
      await load(tester, rounds: 6);
      expect(find.byType(HikkaCardSkeleton), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('свайп по вмісту перемикає вкладку з анімацією, чип вкладки лишається в полі зору', (tester) async {
      signIn();
      AppPlatform.debugMobile = true;
      await openTab(tester, MainTab.lists, size: kNarrow);
      expect(find.byType(HikkaAnimeCard), findsNWidgets(2));
      await tester.fling(find.byType(HikkaAnimeCard).first, const Offset(-400, 0), 1500);
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byType(HikkaSwipeTabs), findsOneWidget);
      final mid = tester.widget<Opacity>(find.descendant(of: find.byType(HikkaSwipeTabs), matching: find.byType(Opacity)).first).opacity;
      expect(mid, lessThan(1), reason: 'під час переходу вміст ще з’являється');
      await load(tester, rounds: 6);
      final done = tester.widget<Opacity>(find.descendant(of: find.byType(HikkaSwipeTabs), matching: find.byType(Opacity)).first).opacity;
      expect(done, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('вузький екран: вкладки прокручуються, переповнення немає', (tester) async {
      signIn();
      AppPlatform.debugMobile = true;
      await openTab(tester, MainTab.lists, size: kNarrow);
      expect(find.byType(HikkaAnimeCard), findsNWidgets(2));
      await shot(tester, 'lists_signed_in_narrow');
      expect(tester.getTopLeft(find.text('Улюблене')).dx, greaterThan(kNarrow.width), reason: 'остання вкладка поза екраном, її видно лише після прокрутки');
      await tester.drag(tab('Дивлюсь'), const Offset(-700, 0));
      await load(tester, rounds: 3);
      expect(tester.getTopLeft(find.text('Улюблене')).dx, lessThan(kNarrow.width));
      await tester.tap(find.text('Улюблене'));
      await load(tester, rounds: 6);
      expect(find.byType(HikkaAnimeCard), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('вхід', () {
    testWidgets('телефон: вікно входу має «Копіювати посилання» і не переповнюється', (tester) async {
      AppPlatform.debugMobile = true;
      await openTab(tester, MainTab.lists, size: kNarrow);
      await tester.tap(find.text('Увійти через Hikka'));
      await load(tester, rounds: 6);
      expect(find.text('Вхід у Hikka'), findsOneWidget);
      expect(find.text('Відкрити знову'), findsOneWidget);
      expect(find.text('Копіювати посилання'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await shot(tester, 'login_dialog_phone');
    });

    testWidgets('вікно входу: сторінка дозволу відкривається, вставлена адреса завершує вхід і відкриває списки', (tester) async {
      await openTab(tester, MainTab.lists);
      expect(find.text('Увійдіть через Hikka'), findsOneWidget);

      await tester.tap(find.text('Увійти через Hikka'));
      await load(tester, rounds: 6);
      expect(find.text('Вхід у Hikka'), findsOneWidget);
      expect(find.text('Чекаю на підтвердження в браузері…'), findsOneWidget);
      expect(env.opened, hasLength(1));
      expect(env.opened.single, startsWith('https://hikka.io/oauth?reference=ui-client&scope=user-details,watchlist,favourite'));
      expect(find.text('Адреса або код входу'), findsOneWidget, reason: 'локальна адреса не піднялась — лишається вставити код');
      await shot(tester, 'login_dialog_desktop');

      await tester.enterText(find.byType(TextField), 'http://127.0.0.1:47615/auth/confirm?reference=$kRequestRef');
      await tester.tap(find.text('Підтвердити'));
      await load(tester, rounds: 14);

      expect(find.text('Вхід у Hikka'), findsNothing, reason: 'після входу вікно закривається саме');
      expect(HikkaAuth.instance.signedIn, isTrue);
      expect(HikkaAuth.instance.username, 'tester');
      expect(backend.exchanges.single, {'request_reference': kRequestRef}, reason: 'секрет клієнта до бекенду не передається застосунком');
      expect(find.descendant(of: tab('Дивлюсь'), matching: find.text('2')), findsOneWidget, reason: 'списки відкрились без перезапуску');
      expect(account.authHeaders.every((h) => h == null || h == 'tok-ui'), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('«Скасувати» закриває вікно й лишає гостем; сторінка дозволу не вимагає нічого вводити', (tester) async {
      await openTab(tester, MainTab.profile);
      await tester.ensureVisible(find.byKey(const ValueKey('guest-hikka')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('guest-hikka')));
      await load(tester, rounds: 6);
      expect(find.text('Вхід у Hikka'), findsOneWidget);
      await tester.tap(find.text('Скасувати'));
      await load(tester, rounds: 6);
      expect(find.text('Вхід у Hikka'), findsNothing);
      expect(HikkaAuth.instance.signedIn, isFalse);
      expect(HikkaAuth.instance.phase, HikkaAuthPhase.signedOut);
      expect(find.byKey(const ValueKey('guest-miki-form')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('сміття замість адреси: зрозуміла підказка, вікно лишається', (tester) async {
      await openTab(tester, MainTab.profile);
      await tester.ensureVisible(find.byKey(const ValueKey('guest-hikka')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('guest-hikka')));
      await load(tester, rounds: 6);
      // The window's field: the last one (the page has its own sign-in form under it)
      await tester.enterText(find.byType(TextField).last, 'привіт');
      await tester.tap(find.text('Підтвердити'));
      await load(tester, rounds: 3);
      expect(HikkaAuth.instance.error, isNotNull);
      expect(HikkaAuth.instance.signedIn, isFalse);
      expect(find.text('Вхід у Hikka'), findsOneWidget);
      expect(backend.exchanges, isEmpty, reason: 'на сервер нічого не пішло');
      await tester.tap(find.text('Скасувати'));
      await load(tester, rounds: 4);
    });
  });

  group('профіль', () {
    testWidgets('десктоп: угорі бічного меню — людина з Hikka (аватар і нік), шлях на «Профіль»; у смузі — аватар із ніком під ним', (tester) async {
      signIn();
      addTearDown(() => StorageService.saveSidebarRail(false));
      setScreen(tester, kDesktop);
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: uiTheme.bgPrimary,
          body: HomeHub(scale: 1.0, onOpenFile: (_) {}, onOpenMultipleFiles: (_) {}, onOpenQueue: (_, __) {}, onOpenSettings: ({int? tab}) {}),
        ),
      ));
      await load(tester, rounds: 6);
      final profile = find.byKey(const ValueKey('sidebar-profile'));
      expect(find.descendant(of: profile, matching: find.text('tester')), findsOneWidget);
      expect(find.descendant(of: profile, matching: find.text('Профіль')), findsOneWidget);
      expect(tester.widget<HikkaAvatar>(find.descendant(of: profile, matching: find.byType(HikkaAvatar))).url, kMe['avatar']);
      await tester.tap(profile);
      await load(tester, rounds: 10);
      expect(HikkaNav.instance.main, MainTab.profile);
      expect(find.byTooltip('Налаштування застосунку'), findsNothing, reason: 'налаштування — у бічному меню');
      expect(tester.takeException(), isNull);
      await shot(tester, 'homehub_profile_signed_in_desktop');

      await tester.tap(find.byKey(const ValueKey('sidebar-toggle')));
      await load(tester, rounds: 4);
      expect(find.descendant(of: profile, matching: find.text('tester')), findsOneWidget);
      expect(find.descendant(of: profile, matching: find.text('Профіль')), findsNothing, reason: 'у смузі без другого рядка');
      // The lit tile is as wide as the other items of the rail
      expect(tester.getSize(profile).width, tester.getSize(find.widgetWithText(AppNavItem, 'Головна')).width);
      expect(tester.takeException(), isNull);
      await shot(tester, 'homehub_profile_signed_in_rail');
    });

    testWidgets('профіль-вітрина: картка (ім’я, роль, підписники, опис, посилання, три числа, статуси), «Зараз дивлюсь», улюблене, «Активність», «Історія»; «Застосунок» і «Акаунт» під карткою, вихід через питання', (tester) async {
      signIn();
      await openTab(tester, MainTab.profile);
      await load(tester, rounds: 10);
      expect(find.text('tester'), findsOneWidget);
      expect(find.text('Модератор'), findsOneWidget);
      expect(find.text('Дивлюсь усе, що виходить'), findsOneWidget);
      expect(find.textContaining('стежать'), findsOneWidget);
      expect(find.text('На Hikka з січня 2024'), findsOneWidget);
      expect(find.text('Telegram'), findsOneWidget);
      expect(find.byType(HikkaProfileCard), findsOneWidget);
      // Three numbers on the card: titles in the lists (2 + 1 + 1), watched, watch time
      final card = find.byType(HikkaProfileCard);
      expect(find.descendant(of: card, matching: find.text('у списку')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('переглянуто')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('у перегляді')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('4')), findsOneWidget, reason: 'у списку 4');
      expect(find.text('Час перегляду'), findsNothing, reason: 'час — числом на картці');
      expect(account.calls, containsAll(['GET /user/tester', 'GET /user/tester/stats', 'GET /follow/tester/stats', 'GET /user/tester/activity']));

      // Status counters come from `GET /watch/tester/stats`: a bar of shares and each status with its number
      final summary = find.byType(HikkaListSummary);
      expect(find.byKey(const ValueKey('list-bar')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('list-row-watching')), matching: find.text('2')), findsOneWidget, reason: 'дивлюсь 2');
      expect(find.descendant(of: summary, matching: find.textContaining('%')), findsNothing, reason: 'відсотків немає');
      // "Зараз дивлюсь": the titles in "Дивлюсь", the one changed last first, with progress
      expect(find.text('Зараз дивлюсь'), findsOneWidget);
      expect(account.listBodies.any((b) => b['watch_status'] == 'watching'), isTrue);
      expect(find.text('5 з 25 серій'), findsOneWidget);
      expect(find.text('3 з 37 серій'), findsOneWidget);
      await shot(tester, 'profile_signed_in_desktop');

      // A wide window: "Акаунт" under the card; downloads and the gear only in the header (no rows repeating them,
      // and without the media library or the admin panel there is no "Застосунок" group at all)
      expect(find.text('Застосунок'), findsNothing);
      expect(find.byKey(const ValueKey('profile-settings')), findsNothing);
      expect(find.byKey(const ValueKey('profile-downloads')), findsNothing);
      expect(tester.getTopLeft(find.text('Акаунт')).dy, greaterThan(tester.getBottomLeft(card).dy), reason: 'під карткою');
      expect(tester.getTopLeft(find.text('Акаунт')).dx, lessThan(tester.getTopLeft(find.text('Зараз дивлюсь')).dx), reason: 'у лівій колонці');
      expect(find.byTooltip('Налаштування застосунку'), findsOneWidget);
      expect(find.byTooltip('Завантаження'), findsOneWidget);
      expect(find.text('Про Miki Miki'), findsNothing, reason: '«Про застосунок» — у налаштуваннях');
      expect(find.byTooltip('Акаунт'), findsNothing, reason: 'окремого вікна акаунта немає');

      // Below: activity, favorites, "Історія" (manga dropped)
      await tester.scrollUntilVisible(find.text('Історія'), 300, scrollable: find.byType(Scrollable).first);
      await load(tester, rounds: 6);
      expect(find.text('Активність'), findsOneWidget);
      expect(find.byType(HikkaActivityHeatmap), findsOneWidget);
      expect(find.text('правки'), findsOneWidget);
      expect(find.text('5\u00a0552'), findsOneWidget);
      expect(find.text('Улюблені аніме'), findsOneWidget);
      expect(find.text('Переглянуто епізод 5 з 25'), findsOneWidget);
      expect(find.text('Завершено'), findsOneWidget);
      expect(find.text('Додано до списку «У планах»'), findsOneWidget);
      expect(find.text('Додано до улюблених'), findsOneWidget);
      expect(find.text('Манґа'), findsNothing);

      await tester.scrollUntilVisible(find.text('Передавати прогрес у списки'), -300, scrollable: find.byType(Scrollable).first);
      await load(tester, rounds: 4);
      await tester.tap(find.text('Передавати прогрес у списки'));
      await load(tester, rounds: 3);
      expect(HikkaAuth.instance.syncProgress, isFalse);

      // Signing out asks first; "Скасувати" keeps the account
      await tester.ensureVisible(find.text('Вийти з акаунта'));
      await tester.tap(find.text('Вийти з акаунта'));
      await load(tester, rounds: 6);
      expect(find.text('Вийти з акаунта Hikka?'), findsOneWidget);
      await tester.tap(find.text('Скасувати'));
      await load(tester, rounds: 6);
      expect(HikkaAuth.instance.signedIn, isTrue);
      await tester.tap(find.text('Вийти з акаунта'));
      await load(tester, rounds: 6);
      await tester.tap(find.text('Вийти'));
      await load(tester, rounds: 8);
      expect(HikkaAuth.instance.signedIn, isFalse);
      expect(account.calls, containsAllInOrder(['GET /auth/token/info', 'DELETE /auth/token/token-ref-1']));
      expect(find.byKey(const ValueKey('guest-miki-form')), findsOneWidget);
      expect(find.byKey(const ValueKey('guest-hikka')), findsOneWidget);
      expect(find.byType(HikkaListSummary), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('рядок статусу в профілі відкриває «Списки» на цьому статусі', (tester) async {
      signIn();
      await openTab(tester, MainTab.profile);
      await load(tester, rounds: 10);
      await tester.tap(find.descendant(of: find.byType(HikkaListSummary), matching: find.text('У планах')));
      await load(tester, rounds: 8);
      expect(HikkaNav.instance.main, MainTab.lists);
      expect(account.listBodies.last['watch_status'], 'planned');
      expect(tester.takeException(), isNull);
    });

    testWidgets('«Зараз дивлюсь»: «+1» позначає наступну серію, остання переносить у «Переглянуто»', (tester) async {
      signIn();
      account.mine[deathNote] = account.watchJson(deathNote, status: 'watching', episodes: 36);
      await openTab(tester, MainTab.profile);
      await load(tester, rounds: 10);
      await tester.tap(find.byKey(ValueKey('watching-next-$aot')));
      await load(tester, rounds: 6);
      expect(account.calls, contains('PUT /watch/$aot'));
      expect(account.mine[aot]?['episodes'], 6);
      expect(account.mine[aot]?['status'], 'watching');
      expect(find.text('6 з 25 серій'), findsOneWidget);
      // The last episode: the title is watched, the button is gone
      await tester.tap(find.byKey(ValueKey('watching-next-$deathNote')));
      await load(tester, rounds: 6);
      expect(account.mine[deathNote]?['episodes'], 37);
      expect(account.mine[deathNote]?['status'], 'completed');
      expect(find.byKey(ValueKey('watching-next-$deathNote')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('статуси на картці: смужка часток і кожен статус із числом; дотик — цей статус', (tester) async {
      setScreen(tester, kNarrow);
      AppPlatform.debugMobile = true;
      addTearDown(() => AppPlatform.debugMobile = null);
      final tapped = <HikkaWatchStatus?>[];
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(),
        home: Scaffold(
          backgroundColor: uiTheme.bgPrimary,
          body: ListView(
            children: [
              Padding(
                padding: const EdgeInsets.all(18),
                child: HikkaListSummary(
                  scale: 1,
                  stats: const HikkaWatchStats(completed: 488, watching: 21, planned: 69, dropped: 77, onHold: 18, duration: 215108),
                  onStatus: tapped.add,
                ),
              ),
            ],
          ),
        ),
      ));
      await tester.pump();
      await shot(tester, 'profile_list_zeddy');
      for (final n in ['488', '21', '69', '77', '18']) {
        expect(find.text(n), findsOneWidget, reason: n);
      }
      // The bar: a part per status, as wide as its share
      final parts = tester.widgetList<Expanded>(find.descendant(of: find.byKey(const ValueKey('list-bar')), matching: find.byType(Expanded))).map((e) => e.flex).toList();
      expect(parts, [21, 69, 488, 18, 77]);
      await tester.tap(find.text('Кинуто'));
      await tester.tap(find.text('Дивлюсь'));
      await tester.pump();
      expect(tapped, [HikkaWatchStatus.dropped, HikkaWatchStatus.watching]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('повернення з налаштувань (рядок «Назад» зникає): вміст вкладки не підстрибує', (tester) async {
      setScreen(tester, kNarrow);
      AppPlatform.debugMobile = true;
      addTearDown(() => AppPlatform.debugMobile = null);
      signIn();
      await openTab(tester, MainTab.profile, size: kNarrow);
      await load(tester, rounds: 10);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -700));
      await load(tester, rounds: 6);
      final before = tester.getTopLeft(find.text('Історія')).dy;
      final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;
      HikkaNav.instance.openSettings();
      await load(tester, rounds: 10);
      HikkaNav.instance.back();
      final trace = <String>[];
      for (int i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        final f = find.text('Улюблені аніме');
        final h = find.text('Профіль');
        final g = find.text('Улюблені персонажі');
        trace.add('${f.evaluate().isEmpty ? '-' : tester.getTopLeft(f.first).dy.toStringAsFixed(0)}/${h.evaluate().isEmpty ? '-' : tester.getTopLeft(h.first).dy.toStringAsFixed(0)}');
      }
      // ignore: avoid_print
      print('before=$before scroll=$scroll trace=$trace');
      await load(tester, rounds: 6);
      final after = tester.getTopLeft(find.text('Історія')).dy;
      expect(after, closeTo(before, 1));
    });

    testWidgets('телефон: профіль без переповнень', (tester) async {
      setScreen(tester, kNarrow);
      AppPlatform.debugMobile = true;
      addTearDown(() => AppPlatform.debugMobile = null);
      signIn();
      await openTab(tester, MainTab.profile, size: kNarrow);
      await load(tester, rounds: 10);
      expect(find.text('tester'), findsOneWidget);
      expect(find.byType(HikkaActivityHeatmap), findsOneWidget);
      await shot(tester, 'profile_signed_in_narrow');
      await tester.scrollUntilVisible(find.text('Улюблені аніме'), 300, scrollable: find.byType(Scrollable).first);
      await load(tester, rounds: 4);
      await shot(tester, 'profile_favourites_narrow');
      await tester.scrollUntilVisible(find.text('Історія'), 300, scrollable: find.byType(Scrollable).first);
      await load(tester, rounds: 4);
      await shot(tester, 'profile_history_narrow');
      expect(tester.takeException(), isNull);
    });

    testWidgets('профіль іншого користувача: автор статті веде на його сторінку', (tester) async {
      await openTab(tester, MainTab.home);
      HikkaNav.instance.openUser('other');
      await load(tester, rounds: 10);
      expect(find.text('Користувач'), findsOneWidget);
      expect(find.text('other'), findsOneWidget, reason: 'ім’я в шапці профілю (смуга — лише «Користувач»)');
      expect(find.text('Модератор'), findsNothing);
      expect(find.text('у перегляді'), findsOneWidget);
      expect(find.byKey(const ValueKey('profile-downloads')), findsNothing, reason: 'рядки застосунку — лише у своєму профілі');
      expect(find.byKey(ValueKey('watching-next-$aot')), findsNothing, reason: '«+1» — лише у своєму профілі');
      // Other users' statuses are not clickable
      await tester.tap(find.descendant(of: find.byType(HikkaListSummary), matching: find.text('Дивлюсь')));
      await load(tester, rounds: 3);
      expect(HikkaNav.instance.main, MainTab.home);
      expect(tester.takeException(), isNull);
    });
  });

  group('Miki Miki: акаунт і профіль', () {
    /// Signs up on the fake server and fills the profile (outside the frame clock)
    Future<MikiUser> mikiMe(WidgetTester tester, {bool hikka = true}) async {
      await tester.runAsync(() async {
        await MikiAccount.instance.signUp('zeddy@example.com', 'longenough1');
        await MikiAccount.instance.updateProfile(
          name: 'Zeddy',
          bio: 'Дивлюсь усе з озвученням. Пишу Miki Miki.',
          links: const [MikiLink(title: 'GitHub', url: 'https://github.com/Zeddy-Coder'), MikiLink(title: 'Telegram', url: 'https://t.me/mikimiki')],
        );
      });
      final me = MikiAccount.instance.me!;
      if (hikka) miki.users[me.uid]!['hikka'] = 'tester';
      final a = miki.addUser('frieren_fan', name: 'Фрірен назавжди');
      final b = miki.addUser('bee', name: 'Бджілка');
      final c = miki.addUser('kotik');
      miki.follow(a, me.uid);
      miki.follow(b, me.uid);
      miki.follow(c, me.uid);
      miki.follow(me.uid, b);
      await tester.runAsync(() => MikiAccount.instance.refresh());
      return MikiAccount.instance.me!;
    }

    Finder field(String key) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(TextField));

    testWidgets('гість: форма просто на сторінці; реєстрація без вікон', (tester) async {
      AppPlatform.debugMobile = true;
      await openTab(tester, MainTab.profile, size: kNarrow);
      expect(find.byKey(const ValueKey('guest-miki-form')), findsOneWidget);
      expect(find.byKey(const ValueKey('guest-hikka')), findsOneWidget);
      await shot(tester, 'miki_guest_narrow');
      await tester.tap(find.byKey(const ValueKey('miki-mode-signup')));
      await load(tester, rounds: 4);
      await tester.enterText(field('miki-email'), 'new@example.com');
      await tester.enterText(field('miki-password'), 'longenough1');
      await tester.enterText(field('miki-repeat'), 'longenough2');
      await tester.ensureVisible(find.byKey(const ValueKey('miki-submit')));
      await tester.tap(find.byKey(const ValueKey('miki-submit')));
      await load(tester, rounds: 4);
      expect(find.text('Паролі не збігаються.'), findsOneWidget);
      await tester.enterText(field('miki-repeat'), 'longenough1');
      await tester.tap(find.byKey(const ValueKey('miki-submit')));
      await load(tester, rounds: 10);
      expect(MikiAccount.instance.me?.handle, 'new');
      expect(find.byKey(const ValueKey('profile-edit')), findsOneWidget);
    });

    testWidgets('вхід через Google: браузер, очікування на сторінці, профіль', (tester) async {
      AppPlatform.debugMobile = true;
      await openTab(tester, MainTab.profile, size: kNarrow);
      await tester.tap(find.byKey(const ValueKey('miki-google')));
      await load(tester, rounds: 6);
      expect(env.opened.last, startsWith('https://accounts.google.com/'));
      expect(find.text('Чекаю на вхід у браузері…'), findsOneWidget);
      miki.completeGoogle('liken@gmail.com');
      await load(tester, rounds: 10);
      expect(MikiAccount.instance.me?.handle, 'liken');
      expect(find.text('Чекаю на вхід у браузері…'), findsNothing);
    });

    testWidgets('власний профіль: картка Miki Miki, вітрина Hikka, редагування', (tester) async {
      AppPlatform.debugMobile = true;
      signIn();
      final me = await mikiMe(tester);
      await openTab(tester, MainTab.profile, size: kNarrow);
      await load(tester, rounds: 10);
      expect(find.text('Zeddy'), findsWidgets);
      expect(find.text('@zeddy'), findsOneWidget);
      expect(find.byKey(const ValueKey('profile-followers')), findsOneWidget);
      expect(find.byType(HikkaActivityHeatmap), findsOneWidget, reason: 'the linked Hikka account\'s showcase');
      await shot(tester, 'miki_profile_narrow');

      await tester.tap(find.byKey(const ValueKey('profile-edit')));
      await load(tester, rounds: 8);
      expect(find.text('Редагування профілю'), findsOneWidget, reason: 'a page with its own heading');
      await shot(tester, 'miki_edit_narrow');
      await tester.enterText(field('edit-handle'), 'Zeddy.Coder');
      await tester.enterText(field('edit-name'), 'Зедді');
      await tester.ensureVisible(find.byKey(const ValueKey('edit-save')));
      await tester.tap(find.byKey(const ValueKey('edit-save')));
      await load(tester, rounds: 8);
      expect(find.text('Редагування профілю'), findsNothing);
      expect(MikiAccount.instance.me!.handle, 'zeddy.coder');
      expect(MikiAccount.instance.me!.uid, me.uid);
      expect(find.text('@zeddy.coder'), findsOneWidget);

      // followers → the list (Miki Miki's; Hikka's of the linked account in a tab)
      await tester.tap(find.byKey(const ValueKey('profile-followers')));
      await load(tester, rounds: 10);
      expect(find.text('Фрірен назавжди'), findsOneWidget);
      expect(find.byKey(const ValueKey('people-hikka')), findsOneWidget);
      await shot(tester, 'miki_people_narrow');
      await tester.tap(find.text('Фрірен назавжди'));
      await load(tester, rounds: 10);
      expect(find.text('Стежить за вами'), findsOneWidget);
      await shot(tester, 'miki_user_narrow');
      await tester.tap(find.byKey(ValueKey('follow-${miki.handles['frieren_fan']!.uid}')));
      await load(tester, rounds: 6);
      expect(find.text('Ви стежите'), findsOneWidget);
      expect(miki.users[miki.handles['frieren_fan']!.uid]!['followers'], 1);
    });

    testWidgets('списки: підписки з Hikka окремо, навіть без імпорту', (tester) async {
      AppPlatform.debugMobile = true;
      signIn();
      await mikiMe(tester, hikka: false);
      await openTab(tester, MainTab.profile, size: kNarrow);
      await load(tester, rounds: 10);
      await tester.tap(find.byKey(const ValueKey('profile-followers')));
      await load(tester, rounds: 10);
      expect(find.text('Фрірен назавжди'), findsOneWidget, reason: 'Miki Miki\'s list first');
      expect(find.text('Hikka · tester'), findsOneWidget, reason: 'the Hikka account signed in here');
      await tester.tap(find.byKey(const ValueKey('people-hikka')));
      await load(tester, rounds: 10);
      expect(find.text('Фрірен назавжди'), findsNothing, reason: 'the lists are not mixed');
      expect(find.text('other'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('people-following')));
      await load(tester, rounds: 10);
      expect(find.text('senko'), findsOneWidget);
      await shot(tester, 'miki_people_hikka_narrow');
    });

    testWidgets('статус: рамка аватарки, щит адміна, банер того, що грає, з часом серії', (tester) async {
      AppPlatform.debugMobile = true;
      signIn();
      final me = await mikiMe(tester);
      miki.users[me.uid]!['role'] = 'admin';
      // One's own card: what this device's player plays (the server's presence is for others)
      MikiPresenceService.instance.source = () => const MikiActivity(slug: frieren, title: 'Проводжальниця Фрірен — 2 сезон', episode: 4, pos: 277, dur: 1437, at: 1765800000000);
      addTearDown(() => MikiPresenceService.instance.source = null);
      await tester.runAsync(() => MikiAccount.instance.refresh());
      await openTab(tester, MainTab.profile, size: kNarrow);
      await load(tester, rounds: 10);
      expect(find.byKey(const ValueKey('avatar-ring')), findsOneWidget);
      expect(find.byKey(const ValueKey('profile-role-admin')), findsOneWidget);
      expect(find.text('Адміністратор'), findsNothing, reason: 'just the shield');
      expect(find.byTooltip('Адміністратор'), findsOneWidget);
      // What plays: its own banner under the card, not a line in it
      expect(find.byKey(const ValueKey('presence-activity')), findsNothing);
      final banner = find.byKey(const ValueKey('presence-banner'));
      expect(banner, findsOneWidget);
      for (final t in ['На паузі', 'Проводжальниця Фрірен — 2 сезон', 'Серія 4', '04:37 / 23:57']) {
        expect(find.descendant(of: banner, matching: find.text(t)), findsOneWidget, reason: t);
      }
      await tester.ensureVisible(banner);
      await tester.pump();
      await shot(tester, 'miki_presence_narrow');
      // A tap on the banner opens the title
      await tester.tap(banner);
      await load(tester, rounds: 8);
      expect(HikkaNav.instance.top?.slug, frieren);
    });

    testWidgets('пошук користувачів в «Огляді»: Miki Miki й Hikka окремо', (tester) async {
      AppPlatform.debugMobile = true;
      signIn();
      final me = await mikiMe(tester);
      final fan = miki.handles['frieren_fan']!.uid;
      miki.users[fan]!['presence'] = {'online': true};
      await openTab(tester, MainTab.discover, size: kNarrow);
      await load(tester, rounds: 6);
      expect(find.byKey(const ValueKey('profile-search')), findsNothing);
      await tester.ensureVisible(find.byKey(const ValueKey('discover-tab-people')));
      await tester.tap(find.byKey(const ValueKey('discover-tab-people')));
      await load(tester, rounds: 6);
      expect(find.text('Від двох літер: нік (@zeddy) або ім’я. Користувачі Hikka — від трьох.'), findsOneWidget);
      expect(find.text('Пошук користувачів: нік або ім’я…'), findsOneWidget);
      await tester.enterText(find.descendant(of: find.byKey(const ValueKey('discover-search')), matching: find.byType(TextField)), 'frieren');
      await tester.pump(const Duration(milliseconds: 400));
      await load(tester, rounds: 8);
      expect(find.byKey(ValueKey('found-$fan')), findsOneWidget);
      expect(find.byKey(const ValueKey('found-hikka-frieren_fan_hk')), findsOneWidget);
      expect(find.descendant(of: find.byKey(ValueKey('found-$fan')), matching: find.byKey(const ValueKey('avatar-ring'))), findsOneWidget, reason: 'online: the ring');
      expect(find.byKey(ValueKey('found-${me.uid}')), findsNothing);
      await shot(tester, 'miki_search_narrow');
    });

    testWidgets('коментарі на телефоні: на самому верху потягнути вниз — аркуш іде за пальцем; повільно й мало — назад, швидко — закривається', (tester) async {
      AppPlatform.debugMobile = true;
      signIn();
      await mikiMe(tester);
      final fan = miki.handles['frieren_fan']!.uid;
      for (var i = 0; i < 12; i++) {
        miki.addComment('anime:52991', fan, 'Коментар $i', at: 1765750000000 + i * 1000);
      }
      await openTab(tester, MainTab.home, size: kNarrow);
      HikkaNav.instance.openAnime(frieren);
      await load(tester, rounds: 16);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('comments-tile')), 300, scrollable: find.byType(Scrollable).first);
      await load(tester, rounds: 8);
      await tester.tap(find.byKey(const ValueKey('comments-open')));
      await load(tester, rounds: 8);
      final sheet = find.byKey(const ValueKey('comments-sheet'));
      final list = find.descendant(of: sheet, matching: find.byType(Scrollable)).first;
      final top0 = tester.getTopLeft(sheet).dy;

      // Scrolled down first: a pull only scrolls the list back, the sheet stays
      await tester.drag(list, const Offset(0, -300));
      await load(tester, rounds: 4);
      await tester.drag(list, const Offset(0, 200));
      await load(tester, rounds: 6);
      expect(tester.getTopLeft(sheet).dy, top0);

      // At the top: the sheet follows the finger, then springs back after a short slow pull
      tester.widget<Scrollable>(list).controller!.jumpTo(0);
      await load(tester, rounds: 4);
      expect(tester.getTopLeft(sheet).dy, top0);
      final g = await tester.startGesture(tester.getCenter(list));
      await g.moveBy(const Offset(0, 30));
      await tester.pump();
      await g.moveBy(const Offset(0, 60));
      await tester.pump();
      expect(tester.getTopLeft(sheet).dy, greaterThan(top0 + 40), reason: 'moves with the finger');
      await tester.pump(const Duration(milliseconds: 400));
      await g.up();
      await load(tester, rounds: 8);
      expect(sheet, findsOneWidget);
      expect(tester.getTopLeft(sheet).dy, moreOrLessEquals(top0, epsilon: 1), reason: 'springs back');

      // Scrolling the field's many lines moves the field only, however fast
      await tester.enterText(find.byKey(const ValueKey('composer-field')), List.generate(14, (i) => 'рядок $i').join('\n'));
      await load(tester, rounds: 4);
      final field = find.descendant(of: find.byKey(const ValueKey('composer-field')), matching: find.byType(Scrollable)).first;
      await tester.fling(field, const Offset(0, -150), 1600);
      await load(tester, rounds: 6);
      await tester.fling(field, const Offset(0, 300), 1600);
      await load(tester, rounds: 10);
      expect(sheet, findsOneWidget);
      expect(tester.getTopLeft(sheet).dy, top0);

      // A quick flick down closes it
      await tester.fling(list, const Offset(0, 150), 1600);
      await load(tester, rounds: 10);
      expect(sheet, findsNothing);
    });

    testWidgets('тайтли лише з MoonAnime: вкладка в «Огляді», пошук, сторінка з «Дивитись» без списків Hikka', (tester) async {
      AppPlatform.debugMobile = true;
      final was = MoonCatalog.instance;
      MoonCatalog.instance = fakeMoon();
      addTearDown(() => MoonCatalog.instance = was);
      await openTab(tester, MainTab.discover, size: kNarrow);
      await load(tester, rounds: 6);
      // «Огляд»: the shelf «Лише на MoonAnime»
      await tester.scrollUntilVisible(find.byKey(const ValueKey('moon-shelf')), 300, scrollable: find.byType(Scrollable).first);
      expect(find.descendant(of: find.byKey(const ValueKey('moon-shelf')), matching: find.text('Аватар: Останній захисник')), findsOneWidget);
      // A query in the catalog finds the title among MoonAnime's
      await tester.ensureVisible(find.byKey(const ValueKey('discover-tab-anime')));
      await tester.tap(find.byKey(const ValueKey('discover-tab-anime')));
      await load(tester, rounds: 6);
      await tester.enterText(find.descendant(of: find.byKey(const ValueKey('discover-search')), matching: find.byType(TextField)), 'Аватар');
      await load(tester, rounds: 8);
      expect(find.byKey(const ValueKey('moon-found-Аватар')), findsOneWidget);
      await tester.enterText(find.descendant(of: find.byKey(const ValueKey('discover-search')), matching: find.byType(TextField)), '');
      await load(tester, rounds: 4);
      // The tab with all of them
      await tester.ensureVisible(find.byKey(const ValueKey('discover-tab-moon')));
      await tester.tap(find.byKey(const ValueKey('discover-tab-moon')));
      await load(tester, rounds: 6);
      expect(find.descendant(of: find.byKey(const ValueKey('moon-grid')), matching: find.text('Аватар: Останній захисник')), findsOneWidget);
      await shot(tester, 'moon_tab_narrow');
      await tester.tap(find.descendant(of: find.byKey(const ValueKey('moon-grid')), matching: find.text('Аватар: Останній захисник')));
      await load(tester, rounds: 12);
      expect(find.textContaining('Світ поділений'), findsWidgets, reason: 'the description');
      expect(find.byKey(const ValueKey('mylist-moon-2982')), findsNothing, reason: 'no Hikka list button');
      expect(find.text('Персонажі'), findsNothing);
      await shot(tester, 'moon_title_narrow');
    });

    testWidgets('форматування видно в полі: жирний, спойлер, блок з підписом над полем', (tester) async {
      AppPlatform.debugMobile = true;
      signIn();
      final me = await mikiMe(tester);
      await openTab(tester, MainTab.home, size: kNarrow);
      HikkaNav.instance.openAnime(frieren);
      await load(tester, rounds: 16);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('comments-tile')), 300, scrollable: find.byType(Scrollable).first);
      await load(tester, rounds: 8);
      await tester.tap(find.byKey(const ValueKey('comments-open')));
      await load(tester, rounds: 8);
      const words = 'Сезон жирний і з спойлером\nА тут кінцівка';
      await tester.enterText(find.byKey(const ValueKey('composer-field')), words);
      await tester.pump();
      final c = tester.widget<EditableText>(find.descendant(of: find.byKey(const ValueKey('composer-field')), matching: find.byType(EditableText))).controller as MikiRichController;
      void mark(String what, MikiMark m) {
        final at = words.indexOf(what);
        c.selection = TextSelection(baseOffset: at, extentOffset: at + what.length);
        c.toggle(m);
      }

      mark('жирний', MikiMark.bold);
      mark('спойлером', MikiMark.spoiler);
      mark('кінцівка', MikiMark.block);
      c.selection = TextSelection.collapsed(offset: words.length);
      await load(tester, rounds: 2);
      expect(find.byKey(const ValueKey('composer-block')), findsOneWidget, reason: 'the cursor is in the block: its label above');
      await tester.enterText(find.byKey(const ValueKey('composer-block-label')), 'Фінал');
      await load(tester, rounds: 2);
      expect(c.text, words);
      await shot(tester, 'miki_rich_composer_narrow');
      await tester.tap(find.byKey(const ValueKey('composer-send')));
      await load(tester, rounds: 8);
      final sent = miki.comments.values.firstWhere((x) => x['author'] == me.uid)['text'];
      expect(sent, 'Сезон **жирний** і з ||спойлером||\n:::spoiler Фінал\nА тут кінцівка\n:::');
    });

    testWidgets('стікер під спойлером і у висувному блоці з підписом', (tester) async {
      AppPlatform.debugMobile = true;
      signIn();
      await mikiMe(tester);
      final pack = miki.addPack('Фрірен', items: [['привіт'], ['плаче']]);
      await openTab(tester, MainTab.home, size: kNarrow);
      HikkaNav.instance.openAnime(frieren);
      await load(tester, rounds: 16);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('comments-tile')), 300, scrollable: find.byType(Scrollable).first);
      await load(tester, rounds: 8);
      await tester.tap(find.byKey(const ValueKey('comments-open')));
      await load(tester, rounds: 8);
      Future<void> post(String item, String hide, {String? label}) async {
        await tester.tap(find.byKey(const ValueKey('composer-sticker')));
        await load(tester, rounds: 6);
        await tester.tap(find.byKey(ValueKey('picker-item-$pack$item')));
        await load(tester, rounds: 6);
        await tester.tap(find.byKey(ValueKey('media-hide-$hide')));
        await load(tester, rounds: 2);
        if (label != null) {
          await tester.enterText(find.byKey(const ValueKey('media-label')), label);
          await load(tester, rounds: 2);
          await shot(tester, 'miki_media_composer_narrow');
        }
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('composer-send')));
        await load(tester, rounds: 8);
      }

      await post('i0', 'spoiler');
      await post('i1', 'block', label: 'Кінцівка');
      final sent = miki.comments.values.where((c) => c['media'] != null).map((c) => c['media'] as Map).toList();
      expect([for (final m in sent) (m['hide'], m['label'])], containsAll([('spoiler', null), ('block', 'Кінцівка')]));
      expect(find.byKey(const ValueKey('composer-media')), findsNothing, reason: 'the composer is clear again');
      // The block: its label; the sticker shows after a tap
      final block = find.byKey(const ValueKey('media-block'));
      expect(find.descendant(of: block, matching: find.textContaining('Кінцівка')), findsOneWidget);
      expect(find.descendant(of: block, matching: find.byType(MikiMediaImage)), findsNothing);
      await tester.tap(find.descendant(of: block, matching: find.textContaining('Кінцівка')));
      await load(tester, rounds: 4);
      expect(find.descendant(of: block, matching: find.byType(MikiMediaImage)), findsOneWidget);
      // The spoiler: «Спойлер» over a blur until a tap
      final spoiler = find.byKey(const ValueKey('media-spoiler'));
      expect(find.descendant(of: spoiler, matching: find.text('Спойлер')), findsOneWidget);
      await shot(tester, 'miki_media_hidden_narrow');
      await tester.tap(spoiler);
      await load(tester, rounds: 3);
      expect(find.descendant(of: spoiler, matching: find.text('Спойлер')), findsNothing);
    });

    testWidgets('коментарі під тайтлом: плитка, розгортання, Hikka окремо, свій коментар, відповідь, реакція', (tester) async {
      AppPlatform.debugMobile = true;
      signIn();
      final me = await mikiMe(tester);
      final fan = miki.handles['frieren_fan']!.uid;
      final top = miki.addComment('anime:52991', fan, 'Хто ще чекав цей сезон? ||Фрірен повертається||', at: 1765750000000);
      miki.addComment('anime:52991', miki.handles['bee']!.uid, 'Я!', parent: top, at: 1765760000000);
      await openTab(tester, MainTab.home, size: kNarrow);
      HikkaNav.instance.openAnime(frieren);
      await load(tester, rounds: 16);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('comments-tile')), 300, scrollable: find.byType(Scrollable).first);
      await load(tester, rounds: 8);
      expect(find.byKey(const ValueKey('comments-count')), findsOneWidget);
      expect(find.textContaining('[спойлер]', findRichText: true), findsOneWidget, reason: 'the tile never shows a spoiler');
      expect(find.textContaining('Фрірен повертається', findRichText: true), findsNothing);
      expect(find.textContaining('**', findRichText: true), findsNothing, reason: 'no raw markup in the excerpt');
      await shot(tester, 'miki_comments_tile_narrow');
      await tester.tap(find.byKey(const ValueKey('comments-open')));
      await load(tester, rounds: 8);
      expect(find.byKey(const ValueKey('comment-hikka')), findsOneWidget, reason: 'Hikka\'s comment is set apart');
      expect(find.text('Найкращий сезон. '), findsNothing);
      // A new one of one's own tops the feed
      // Bold from the selection's menu: drawn in the field, «**» only in what goes
      await tester.enterText(find.byKey(const ValueKey('composer-field')), 'Мій перший коментар');
      await tester.pump();
      final input = tester.widget<EditableText>(find.descendant(of: find.byKey(const ValueKey('composer-field')), matching: find.byType(EditableText)));
      input.controller.selection = const TextSelection(baseOffset: 4, extentOffset: 10);
      tester.state<EditableTextState>(find.descendant(of: find.byKey(const ValueKey('composer-field')), matching: find.byType(EditableText))).showToolbar();
      await load(tester, rounds: 3);
      await tester.tap(find.byKey(const ValueKey('menu-format')));
      await load(tester, rounds: 2);
      await tester.tap(find.byKey(const ValueKey('menu-bold')));
      await load(tester, rounds: 2);
      expect(input.controller.text, 'Мій перший коментар');
      final bold = input.controller.buildTextSpan(context: tester.element(find.byKey(const ValueKey('composer-field'))), withComposing: false);
      expect(bold.children!.whereType<TextSpan>().where((x) => x.style?.fontWeight == FontWeight.w700).map((x) => x.text), ['перший']);
      await tester.tap(find.byKey(const ValueKey('composer-send')));
      await load(tester, rounds: 8);
      expect(miki.comments.values.where((c) => c['author'] == me.uid), hasLength(1));
      // Editing it without changing a word leaves no «змінено»; a changed word does
      final mine = miki.comments.values.firstWhere((c) => c['author'] == me.uid);
      Future<void> edit(String? text) async {
        await tester.longPress(find.byKey(ValueKey('comment-m:${mine['id']}')), warnIfMissed: false);
        await load(tester, rounds: 4);
        await tester.tap(find.text('Редагувати'));
        await load(tester, rounds: 3);
        if (text != null) await tester.enterText(find.byKey(const ValueKey('composer-field')), text);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('composer-send')));
        await load(tester, rounds: 6);
      }

      await edit(null);
      expect(mine['editedAt'], isNull);
      expect(find.textContaining('змінено', findRichText: true), findsNothing);
      await edit('Мій перший коментар ');
      expect(mine['editedAt'], isNull, reason: 'the same words with a space');
      await edit('Мій перший коментар!');
      expect(mine['text'], 'Мій **перший** коментар!', reason: 'the bold kept through the edit');
      expect(mine['editedAt'], isNotNull);
      expect(find.textContaining('змінено', findRichText: true), findsOneWidget);
      // The branch opens; an answer to a reply keeps the quote
      await tester.ensureVisible(find.byKey(ValueKey('branch-m:$top')));
      await tester.tap(find.byKey(ValueKey('branch-m:$top')));
      await load(tester, rounds: 6);
      final reply = miki.comments.values.firstWhere((c) => c['parent'] == top)['id'];
      await tester.ensureVisible(find.byKey(ValueKey('reply-m:$reply')));
      await tester.tap(find.byKey(ValueKey('reply-m:$reply')));
      await load(tester, rounds: 4);
      expect(find.text('Відповідь для Бджілка'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('composer-field')), 'Тримай!');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('composer-send')));
      await load(tester, rounds: 8);
      expect(find.byKey(ValueKey('quote-$reply')), findsOneWidget);
      // A sticker: the picker, the search by words, then a comment of the sticker alone
      final pack = miki.addPack('Фрірен', items: [['привіт', 'махає'], ['плаче']]);
      await tester.tap(find.byKey(const ValueKey('composer-sticker')));
      await load(tester, rounds: 6);
      expect(find.byKey(ValueKey('picker-item-${pack}i0')), findsOneWidget);
      await tester.enterText(find.descendant(of: find.byKey(const ValueKey('picker-search')), matching: find.byType(TextField)), 'плач');
      await load(tester, rounds: 3);
      expect(find.byKey(ValueKey('picker-item-${pack}i0')), findsNothing);
      await tester.tap(find.byKey(ValueKey('picker-item-${pack}i1')));
      await load(tester, rounds: 6);
      expect(find.byKey(const ValueKey('composer-media')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('composer-send')));
      await load(tester, rounds: 8);
      expect(miki.comments.values.where((c) => c['media'] != null), hasLength(1));
      expect(find.byKey(const ValueKey('comment-media')), findsWidgets);
      // A long press: «Не подобається» (comments have no reactions: they are kept for messages and chats)
      await tester.ensureVisible(find.byKey(ValueKey('comment-m:$top')));
      await tester.longPress(find.byKey(ValueKey('comment-m:$top')), warnIfMissed: false);
      await load(tester, rounds: 4);
      expect(find.text('🔥'), findsNothing);
      await tester.tap(find.text('Не подобається'));
      await load(tester, rounds: 6);
      expect(miki.votesBy[top]?[me.uid], -1);
      // The heart is the upvote (it replaces the downvote)
      await tester.ensureVisible(find.byKey(ValueKey('vote-up-$top')));
      await tester.tap(find.byKey(ValueKey('vote-up-$top')));
      await load(tester, rounds: 6);
      expect(miki.votesBy[top]?[me.uid], 1);
      // Answering Hikka without its permission: a Miki Miki reply under it
      await tester.ensureVisible(find.byKey(const ValueKey('reply-h:0b6c4d2e-1f3a-4b5c-8d9e-0f1a2b3c4d5e')));
      await tester.tap(find.byKey(const ValueKey('reply-h:0b6c4d2e-1f3a-4b5c-8d9e-0f1a2b3c4d5e')));
      await load(tester, rounds: 4);
      expect(find.textContaining('у Miki Miki (увійдіть у Hikka', findRichText: true), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('composer-field')), 'Підтримую');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('composer-send')));
      await load(tester, rounds: 8);
      expect(miki.comments.values.any((c) => c['parent'] == 'hk:0b6c4d2e-1f3a-4b5c-8d9e-0f1a2b3c4d5e'), isTrue);
      expect(account.hikkaWritten, isEmpty);
      expect(find.text('Коментарі: 8'), findsOneWidget, reason: 'the sheet\'s title');
      // Back to the top of the list (a pull down there would close the sheet)
      tester.widget<Scrollable>(find.descendant(of: find.byKey(const ValueKey('comments-sheet')), matching: find.byType(Scrollable)).first).controller!.jumpTo(0);
      await load(tester, rounds: 6);
      await shot(tester, 'miki_comments_open_narrow');
      // A tall picture of the sheet for the review (not a check)
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(const Size(420, 1500));
      await load(tester, rounds: 6);
      await shot(tester, 'miki_comments_open_tall');
      await tester.tap(find.byKey(const ValueKey('comments-close')));
      await load(tester, rounds: 6);
      expect(find.byKey(const ValueKey('comments-title')), findsNothing, reason: 'the cross closes the sheet');
      expect(tester.takeException(), isNull);
    });

    testWidgets('адмін: набори стікерів і ґіфок — створити, завантажити, дати слова, сховати', (tester) async {
      AppPlatform.debugMobile = true;
      signIn();
      final me = await mikiMe(tester);
      miki.users[me.uid]!['role'] = 'admin';
      await tester.runAsync(() => MikiAccount.instance.refresh());
      MikiMediaAdminPage.debugPickFiles = () async => [Uint8List.fromList(List.filled(300, 7)), Uint8List.fromList(List.filled(300, 9))];
      addTearDown(() => MikiMediaAdminPage.debugPickFiles = null);
      await openTab(tester, MainTab.profile, size: kNarrow);
      HikkaNav.instance.openMikiMedia();
      await load(tester, rounds: 8);
      await tester.enterText(find.descendant(of: find.byKey(const ValueKey('media-new-title')), matching: find.byType(TextField)), 'Реакції Фрірен');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('media-new-gif')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('media-new-save')));
      await load(tester, rounds: 8);
      final id = miki.mediaPacks.keys.single;
      expect(miki.mediaPacks[id]!['kind'], 'gif');
      await tester.ensureVisible(find.byKey(ValueKey('media-upload-$id')));
      await tester.tap(find.byKey(ValueKey('media-upload-$id')));
      await load(tester, rounds: 10);
      expect(miki.mediaPacks[id]!['items'] as List, hasLength(2), reason: 'several files at once');
      expect(find.text('без слів'), findsNWidgets(2));
      await tester.tap(find.byKey(ValueKey('media-item-${id}i0')));
      await load(tester, rounds: 4);
      await tester.enterText(find.descendant(of: find.byKey(const ValueKey('media-tags')), matching: find.byType(TextField)), 'Привіт, махає');
      await tester.tap(find.byKey(const ValueKey('media-tags-save')));
      await load(tester, rounds: 8);
      expect(((miki.mediaPacks[id]!['items'] as List).first as Map)['tags'], ['привіт', 'махає']);
      await shot(tester, 'miki_media_admin_narrow');
      await tester.tap(find.byKey(ValueKey('media-pack-hide-$id')));
      await load(tester, rounds: 6);
      expect(miki.mediaPacks[id]!['active'], isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ПК: власний профіль', (tester) async {
      signIn();
      await mikiMe(tester);
      await openTab(tester, MainTab.profile);
      await load(tester, rounds: 10);
      expect(tester.takeException(), isNull);
      await shot(tester, 'miki_profile_desktop');
    });

    // Not a check: with PREVIEW=1 COVER=<4:5 jpg> AVATAR=<jpg> it draws the own profile with real pictures on a PC
    // and a phone into test/preview/miki_profile_{desktop,narrow}.png (and the guest page on a PC)
    testWidgets('прев\'ю з картинками (PREVIEW=1)', (tester) async {
      final e = Platform.environment;
      if (e['PREVIEW'] != '1') return;
      final cover = File(e['COVER']!).readAsBytesSync();
      final avatar = File(e['AVATAR']!).readAsBytesSync();
      HikkaImageStore.instance = HikkaImageStore(dir: env.imageDir, fetcher: (url) async => url.contains('cover-') ? cover : (url.contains('avatar-') ? avatar : fakePng(url)));
      await openTab(tester, MainTab.profile);
      await load(tester, rounds: 6);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('preview/miki_guest_desktop.png'));
      signIn();
      final me = await mikiMe(tester);
      miki.users[me.uid]!['avatar'] = 'https://firebasestorage.googleapis.com/v0/b/x/o/profiles%2F${me.uid}%2Favatar-1.webp?alt=media';
      miki.users[me.uid]!['cover'] = 'https://firebasestorage.googleapis.com/v0/b/x/o/profiles%2F${me.uid}%2Fcover-1.webp?alt=media';
      await tester.runAsync(() => MikiAccount.instance.refresh());
      for (final (size, name) in [(kDesktop, 'desktop'), (const Size(1600, 900), 'desktop_wide'), (kNarrow, 'narrow')]) {
        AppPlatform.debugMobile = size == kNarrow;
        await openTab(tester, MainTab.profile, size: size);
        await load(tester, rounds: 14);
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('preview/miki_profile_$name.png'));
      }
      AppPlatform.debugMobile = false;
      await openTab(tester, MainTab.profile);
      HikkaNav.instance.openMikiEdit();
      await load(tester, rounds: 10);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('preview/miki_edit_desktop.png'));
    });

    testWidgets('лише Hikka: пропозиція акаунта Miki Miki над профілем', (tester) async {
      AppPlatform.debugMobile = true;
      signIn();
      await openTab(tester, MainTab.profile, size: kNarrow);
      expect(find.byKey(const ValueKey('profile-miki-invite')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('invite-miki-open')));
      await load(tester, rounds: 4);
      expect(find.byKey(const ValueKey('invite-form')), findsOneWidget, reason: 'the form opens in place, no window');
    });
  });

  group('сторінка аніме: «Мій список»', () {
    Future<void> openAnime(WidgetTester tester) async {
      await openTab(tester, MainTab.home);
      HikkaNav.instance.openAnime(frieren);
      await load(tester, rounds: 16);
      expect(tester.takeException(), isNull);
    }

    testWidgets('гість: закладка «Додати в список» веде до входу', (tester) async {
      await openAnime(tester);
      expect(find.byTooltip('Додати в список'), findsOneWidget);
      await tester.tap(find.byTooltip('Додати в список'));
      await load(tester, rounds: 6);
      expect(find.text('Вхід у Hikka'), findsOneWidget);
      await tester.tap(find.text('Скасувати'));
      await load(tester, rounds: 4);
    });

    Finder status(String name) => find.byKey(ValueKey('list-status-$name'));
    Finder score(int n) => find.byKey(ValueKey('list-score-$n'));
    Future<void> close(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Закрити').last);
      await load(tester, rounds: 8);
    }

    testWidgets('шторка «Мій список»: статус, серії кроками, оцінка, серце, видалення — усе діє одразу, без «Зберегти»', (tester) async {
      signIn();
      account.mine.clear();
      account.favourites.clear();
      await openAnime(tester);

      expect(find.byTooltip('Додати в список'), findsOneWidget);
      await shot(tester, 'anime_my_list_empty_desktop');
      await tester.tap(find.byTooltip('Додати в список'));
      await load(tester, rounds: 12);
      expect(find.text('Мій список'), findsOneWidget, reason: 'одна шторка замість меню й вікна');
      Finder inSheet(String text) => find.descendant(of: find.byType(HikkaListSheetBody), matching: find.text(text));
      expect(inSheet('Статус'), findsOneWidget);
      expect(inSheet('Серії'), findsNothing, reason: 'запису ще немає: лічильник і оцінка з’являються після статусу');
      expect(find.text('Видалити зі списку'), findsNothing);
      expect(find.text('Зберегти'), findsNothing);
      await tester.tap(status('watching'));
      await load(tester, rounds: 10);
      expect(account.mine[frieren]?['status'], 'watching');
      expect(inSheet('Серії'), findsOneWidget, reason: 'шторка лишається відкритою й показує перегляд');
      expect(find.text('Переглянуто 0 з 28'), findsOneWidget);
      await shot(tester, 'anime_my_list_sheet_desktop');

      // Episodes by steps: saved together a moment after the last tap
      await tester.tap(find.bySemanticsLabel('Більше серій'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Більше серій'));
      await tester.pump();
      expect(find.text('Переглянуто 2 з 28'), findsOneWidget);
      expect(account.mine[frieren]?['episodes'], 0, reason: 'ще не збережено');
      await load(tester, rounds: 14);
      expect(account.mine[frieren]?['episodes'], 2);

      // Score: a plate; the same plate again clears it
      await tester.tap(score(8));
      await load(tester, rounds: 10);
      expect(account.mine[frieren]?['score'], 8);
      expect(account.mine[frieren]?['status'], 'watching', reason: 'оцінка не чіпає статус');
      expect(find.text('Оцінка: 8'), findsOneWidget);

      // Favorite is a switch in the same sheet
      await tester.tap(find.text('В улюблене'));
      await load(tester, rounds: 6);
      expect(account.favourites, contains(frieren));
      await tester.tap(find.text('В улюблене'));
      await load(tester, rounds: 6);
      expect(account.favourites, isEmpty);

      // "Переглянуто" tops up the counter to the end
      await tester.tap(status('completed'));
      await load(tester, rounds: 10);
      expect(account.mine[frieren]?['status'], 'completed');
      expect(account.mine[frieren]?['episodes'], 28);
      await close(tester);
      expect(find.byTooltip('У списку: Переглянуто'), findsOneWidget, reason: 'закладка показує статус');

      // Remove: the sheet closes, the bookmark is empty again
      await tester.tap(find.byTooltip('У списку: Переглянуто'));
      await load(tester, rounds: 12);
      await tester.ensureVisible(find.text('Видалити зі списку'));
      await tester.tap(find.text('Видалити зі списку'));
      await load(tester, rounds: 12);
      expect(account.mine.containsKey(frieren), isFalse);
      expect(find.text('Мій список'), findsNothing);
      expect(find.byTooltip('Додати в список'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('уже в списку: закладка показує статус, у шторці — оцінка', (tester) async {
      signIn();
      await openAnime(tester);
      expect(find.byTooltip('У списку: Переглянуто'), findsOneWidget);
      expect(find.byTooltip('Додати в список'), findsNothing);
      await tester.tap(find.byTooltip('У списку: Переглянуто'));
      await load(tester, rounds: 12);
      expect(find.text('Оцінка: 9'), findsOneWidget);
      final plate = tester.widget<AppPlate>(score(9));
      expect(plate.selected, isTrue);
    });

    testWidgets('збій мережі при виборі статусу: запису немає, пояснення в шторці; потім спрацьовує', (tester) async {
      signIn();
      account.mine.clear();
      await openAnime(tester);
      await tester.tap(find.byTooltip('Додати в список'));
      await load(tester, rounds: 12);
      env.server.offline = true;
      await tester.tap(status('planned'));
      await load(tester, rounds: 10);
      expect(account.mine, isEmpty);
      expect(find.byTooltip('Додати в список'), findsOneWidget);
      env.server.offline = false;
      await tester.tap(status('planned'));
      await load(tester, rounds: 10);
      expect(account.mine[frieren]?['status'], 'planned');
      expect(tester.takeException(), isNull);
    });
  });
}
