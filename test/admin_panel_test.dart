import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/models/miki_profile_models.dart';
import 'package:miki_miki/services/admin_api.dart';
import 'package:miki_miki/services/backend_client.dart';
import 'package:miki_miki/services/hikka_api.dart';
import 'package:miki_miki/services/hikka_auth.dart';
import 'package:miki_miki/services/hikka_nav.dart';
import 'package:miki_miki/utils/app_clock.dart';
import 'package:miki_miki/widgets/hikka/hikka_admin_page.dart';

import 'support/hikka_account_fakes.dart';

/// The backend's `admin` function: who asks (by the Hikka token), how many devices, sending and the log
class FakeAdminServer {
  String username = 'ZEDDY';
  int devices = 12;
  int followers = 3;

  /// Every answer with this status (403 — not an admin, 404 — the function is not deployed)
  int? forced;
  String forcedError = 'not_admin';

  final List<Map<String, dynamic>> requests = [];
  final List<String?> tokens = [];
  final List<Map<String, dynamic>> log = [];

  /// The open base's keys: {id, name, scopes, disabled}
  final List<Map<String, dynamic>> keys = [
    {'id': '0123456789abcdef', 'name': 'Other Player', 'scopes': ['read', 'write'], 'disabled': false, 'usedAt': 1765990000000},
  ];

  /// Miki Miki's people by uid: {uid, handle, name, role?}
  final Map<String, Map<String, dynamic>> users = {
    'u-zeddy-0001': {'uid': 'u-zeddy-0001', 'handle': 'zeddy', 'name': 'Zeddy', 'role': 'admin'},
    'u-olena-0002': {'uid': 'u-olena-0002', 'handle': 'olena', 'name': 'Олена'},
  };

  BackendClient client() {
    final store = <String, dynamic>{};
    return BackendClient(
      load: () => store,
      save: (d) => store
        ..clear()
        ..addAll(d),
      fallbackBase: null,
      transport: (method, url, headers, body) async {
        final name = Uri.parse(url).path.split('/').last;
        if (name == 'session') {
          return (200, jsonEncode({'session': 'a' * 48, 'expires': DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch}));
        }
        if (name != 'admin') return (404, '{}');
        tokens.add(headers['x-hikka-auth']);
        final b = jsonDecode(body!) as Map<String, dynamic>;
        requests.add(b);
        final f = forced;
        if (f != null) return (f, jsonEncode({'error': forcedError}));
        switch (b['action']) {
          case 'whoami':
            return (200, jsonEncode({'admin': true, 'username': username, 'devices': devices}));
          case 'push.count':
            return (200, jsonEncode({'devices': b['target'] == 'all' ? devices : followers}));
          case 'push.send':
            final n = b['target'] == 'all' ? devices : followers;
            log.insert(0, {
              ...b,
              'at': DateTime(2026, 11, 4, 11, 30).millisecondsSinceEpoch,
              'by': username,
              'devices': n,
              'sent': n - 1,
              'failed': 1,
            });
            return (200, jsonEncode({'devices': n, 'sent': n - 1, 'failed': 1}));
          case 'apikey.list':
            return (200, jsonEncode({'items': keys}));
          case 'apikey.create':
            final k = {'id': 'fedcba9876543210', 'name': b['name'], 'scopes': ['read', ...(b['scopes'] as List)], 'disabled': false};
            keys.insert(0, k);
            return (200, jsonEncode({...k, 'key': 'mk_${'a' * 48}'}));
          case 'apikey.disable':
            keys.firstWhere((k) => k['id'] == b['id'])['disabled'] = b['disabled'];
            return (200, jsonEncode({'ok': true}));
          case 'role.list':
            return (200, jsonEncode({'items': [for (final u in users.values) if (u['role'] != null) u]}));
          case 'role.set':
            final u = users[b['uid']];
            if (u == null) return (404, jsonEncode({'error': 'not_found'}));
            u['role'] = b['role'];
            return (200, jsonEncode({'user': u}));
          case 'push.history':
            return (200, jsonEncode({'items': log}));
        }
        return (400, jsonEncode({'error': 'bad_action'}));
      },
    );
  }
}

HikkaAuth signedIn(String username) => HikkaAuth(
      api: HikkaApi(sender: (r) async => HikkaResponse(404, '{}'), retryDelay: Duration.zero),
      load: () => {'token': 'tok-admin', 'me': {...kMe, 'username': username}},
      save: (_) {},
      loopbackFactory: () async => null,
    );

void main() {
  setUp(() => AppClock.now = () => DateTime(2026, 11, 4, 12));
  tearDown(() => AppClock.now = DateTime.now);

  test('панель бачить лише ZEDDY (без огляду на регістр) і лише після входу', () {
    expect(AdminApi.isAdminName('ZEDDY'), isTrue);
    expect(AdminApi.isAdminName(' zeddy '), isTrue);
    expect(AdminApi.isAdminName('tester'), isFalse);
    expect(AdminApi(auth: () => signedIn('ZEDDY')).visible, isTrue);
    expect(AdminApi(auth: () => signedIn('tester')).visible, isFalse);
    final guest = HikkaAuth(api: HikkaApi(sender: (r) async => HikkaResponse(404, '{}')), load: () => {}, save: (_) {});
    expect(AdminApi(auth: () => guest).visible, isFalse);
  });

  test('тайтл: slug або посилання hikka.io', () {
    expect(AdminApi.slugOf('sousou-no-frieren-ad4e3e'), 'sousou-no-frieren-ad4e3e');
    expect(AdminApi.slugOf(' https://hikka.io/anime/sousou-no-frieren-ad4e3e?tab=1 '), 'sousou-no-frieren-ad4e3e');
    expect(AdminApi.slugOf('a b'), isNull);
    expect(AdminApi.slugOf('../etc'), isNull, reason: 'крапка й дефіс дозволені, але не слеш');
    expect(AdminApi.slugOf(''), isNull);
  });

  test('що йде на сервер: оновлення без тайтла, «кому» за тайтлом', () {
    const update = AdminPush(type: AdminPushType.update, title: ' Вийшла 1.2 ', body: 'Тисніть', slug: 'x');
    expect(update.toJson(), {'type': 'update', 'title': 'Вийшла 1.2', 'body': 'Тисніть', 'target': 'all'});
    const news = AdminPush(type: AdminPushType.news, title: 'T', body: 'B', slug: 'frieren', audienceSlug: 'frieren', image: 'https://i/p.jpg');
    expect(news.toJson(), {'type': 'news', 'title': 'T', 'body': 'B', 'target': 'slug:frieren', 'slug': 'frieren', 'image': 'https://i/p.jpg'});
  });

  test('відповіді сервера — словами; токен Hikka йде в заголовку', () async {
    final server = FakeAdminServer();
    final api = AdminApi(backend: server.client, auth: () => signedIn('ZEDDY'));
    expect(await api.whoami(), ('ZEDDY', 12));
    expect(server.tokens.single, 'tok-admin');
    expect(await api.count(audienceSlug: 'frieren'), 3);
    expect(server.requests.last, {'action': 'push.count', 'target': 'slug:frieren'});

    server.forced = 403;
    await expectLater(api.whoami(), throwsA(isA<AdminException>().having((e) => e.message, 'message', contains('не має доступу'))));
    server.forced = 404;
    await expectLater(api.whoami(), throwsA(isA<AdminException>().having((e) => e.message, 'message', contains('admin.ts'))));
    expect(AdminApi.describe(400, 'slug_required'), contains('Нової серії'));
    expect(AdminApi.describe(429, null), contains('Зачекайте'));

    final guest = AdminApi(backend: server.client, auth: () => HikkaAuth(api: HikkaApi(sender: (r) async => HikkaResponse(404, '{}')), load: () => {}, save: (_) {}));
    await expectLater(guest.whoami(), throwsA(isA<AdminException>().having((e) => e.message, 'message', contains('Увійдіть'))));
  });

  test('ролі: список і надання — через admin', () async {
    final server = FakeAdminServer();
    final api = AdminApi(backend: server.client, auth: () => signedIn('ZEDDY'));
    final list = await api.roleList();
    expect([for (final u in list) (u.handle, u.role)], [('zeddy', MikiRole.admin)]);
    final olena = await api.roleSet('u-olena-0002', MikiRole.moderator);
    expect(olena.role, MikiRole.moderator);
    expect(server.requests.last, {'action': 'role.set', 'uid': 'u-olena-0002', 'role': 'moderator'});
    expect((await api.roleSet('u-olena-0002', null)).role, isNull);
    expect(server.requests.last['role'], isNull);
    await expectLater(api.roleSet('u-nobody-0003', MikiRole.admin), throwsA(isA<AdminException>().having((e) => e.message, 'message', contains('немає'))));
  });

  Future<FakeAdminServer> open(WidgetTester t, {FakeAdminServer? server}) async {
    final s = server ?? FakeAdminServer();
    final api = AdminApi(backend: s.client, auth: () => signedIn('ZEDDY'));
    t.view.physicalSize = const Size(900, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HikkaAdminPage(
          route: HikkaRoute(HikkaRouteKind.admin, 'admin'),
          scale: 1,
          api: api,
          debounce: Duration.zero,
          findPeople: (q) async => [
            for (final u in s.users.values)
              if ('${u['handle']} ${u['name']}'.toLowerCase().contains(q.toLowerCase())) MikiUserCard.fromJson(u),
          ],
        ),
      ),
    ));
    await t.pumpAndSettle();
    return s;
  }

  testWidgets('надсилання: перевірки, підтвердження, результат і журнал', (t) async {
    final server = await open(t);
    expect(find.textContaining('сповіщення отримують 12 пристроїв'), findsOneWidget);
    expect(find.text('Ще нічого не надсилали з панелі.'), findsOneWidget);

    // Empty form: nothing goes out, the reason is shown
    await t.tap(find.byKey(const ValueKey('admin-send')));
    await t.pumpAndSettle();
    expect(find.text('Напишіть заголовок.'), findsOneWidget);
    expect(server.requests.where((r) => r['action'] == 'push.send'), isEmpty);

    await t.enterText(find.descendant(of: find.byKey(const ValueKey('admin-title')), matching: find.byType(TextField)), 'Вийшла 1.2');
    await t.enterText(find.descendant(of: find.byKey(const ValueKey('admin-body')), matching: find.byType(TextField)), 'Нові списки й швидші сторінки');
    await t.pump();
    // The preview follows the text; the counter shows the length
    expect(find.descendant(of: find.byKey(const ValueKey('admin-preview')), matching: find.text('Вийшла 1.2')), findsOneWidget);
    expect(find.text('10/120'), findsOneWidget);

    // A title for the followers only
    await t.enterText(find.descendant(of: find.byKey(const ValueKey('admin-slug')), matching: find.byType(TextField)), 'https://hikka.io/anime/sousou-no-frieren-ad4e3e');
    await t.pump();
    expect(find.text('Дотик відкриє тайтл sousou-no-frieren-ad4e3e'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('admin-to-followers')));
    await t.pump();

    await t.tap(find.byKey(const ValueKey('admin-send')));
    await t.pumpAndSettle();
    expect(find.text('Надіслати сповіщення?'), findsOneWidget);
    expect(find.textContaining('отримають 3 пристрої'), findsOneWidget);
    await t.tap(find.text('Надіслати').last);
    await t.pumpAndSettle();

    final sent = server.requests.lastWhere((r) => r['action'] == 'push.send');
    expect(sent, {
      'action': 'push.send',
      'type': 'news',
      'title': 'Вийшла 1.2',
      'body': 'Нові списки й швидші сторінки',
      'target': 'slug:sousou-no-frieren-ad4e3e',
      'slug': 'sousou-no-frieren-ad4e3e',
    });
    expect(find.textContaining('Надіслано: 2 з 3'), findsOneWidget);
    // The text is cleared so it does not go twice; the log shows the send
    expect(find.text('0/120'), findsOneWidget);
    expect(find.textContaining('Новина · хто стежить за sousou-no-frieren-ad4e3e · отримали 2 з 3 · 4 листопада, 11:30'), findsOneWidget);
  });

  testWidgets('оновлення: без поля тайтла; «Нова серія» вимагає тайтл', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('admin-type-update')));
    await t.pump();
    expect(find.byKey(const ValueKey('admin-slug')), findsNothing);
    expect(find.text('Дотик відкриє вікно оновлення'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('admin-type-episode')));
    await t.pump();
    await t.enterText(find.descendant(of: find.byKey(const ValueKey('admin-title')), matching: find.byType(TextField)), 'Тест');
    await t.enterText(find.descendant(of: find.byKey(const ValueKey('admin-body')), matching: find.byType(TextField)), 'Серія 5');
    await t.tap(find.byKey(const ValueKey('admin-send')));
    await t.pumpAndSettle();
    expect(find.textContaining('потрібен тайтл'), findsOneWidget);
  });

  testWidgets('ключі відкритої бази: список, новий ключ показано раз, вимкнути', (t) async {
    final server = await open(t);
    final row = find.byKey(const ValueKey('apikey-0123456789abcdef'));
    await t.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
    expect(find.descendant(of: row, matching: find.textContaining('читання, запис')), findsOneWidget);
    // A new one: the name, moderation too
    await t.scrollUntilVisible(find.byKey(const ValueKey('apikey-create')), 200, scrollable: find.byType(Scrollable).first);
    await t.tap(find.byKey(const ValueKey('apikey-create')));
    await t.pumpAndSettle();
    expect(find.text('Назвіть сервіс, для якого ключ.'), findsOneWidget);
    await t.enterText(find.descendant(of: find.byKey(const ValueKey('apikey-name')), matching: find.byType(TextField)), 'Anime Player');
    await t.tap(find.byKey(const ValueKey('apikey-moderate')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('apikey-create')));
    await t.pumpAndSettle();
    expect(server.requests.last, {'action': 'apikey.create', 'name': 'Anime Player', 'scopes': ['write', 'moderate']});
    expect(find.text('mk_${'a' * 48}'), findsOneWidget);
    expect(find.byKey(const ValueKey('apikey-fedcba9876543210')), findsOneWidget);
    // Switched off
    await t.ensureVisible(row);
    await t.tap(row);
    await t.pumpAndSettle();
    expect(server.keys.firstWhere((k) => k['id'] == '0123456789abcdef')['disabled'], isTrue);
  });

  testWidgets('ролі: хто має, надати через пошук, змінити й зняти', (t) async {
    final server = await open(t);
    expect(find.byKey(const ValueKey('role-u-zeddy-0001')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('role-u-zeddy-0001')), matching: find.byTooltip(MikiRole.admin.tooltip)), findsOneWidget);

    await t.enterText(find.descendant(of: find.byKey(const ValueKey('role-find')), matching: find.byType(TextField)), 'оле');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('role-found-u-olena-0002')));
    await t.pumpAndSettle();
    expect(find.text('@olena'), findsWidgets);
    await t.tap(find.text('Модератор').last);
    await t.pumpAndSettle();
    expect(server.users['u-olena-0002']!['role'], 'moderator');
    // Now among the holders, after the admin
    final rows = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('role-u-'));
    expect([for (final e in rows.evaluate()) (e.widget.key as ValueKey<String>).value], ['role-u-zeddy-0001', 'role-u-olena-0002']);

    await t.tap(find.byKey(const ValueKey('role-u-olena-0002')));
    await t.pumpAndSettle();
    await t.tap(find.text('Зняти роль'));
    await t.pumpAndSettle();
    expect(server.users['u-olena-0002']!['role'], isNull);
    expect(find.byKey(const ValueKey('role-u-olena-0002')), findsNothing);
    // The search result stays, without the role
    expect(find.byKey(const ValueKey('role-found-u-olena-0002')), findsOneWidget);
  });

  testWidgets('чужий акаунт: лише пояснення, без форми', (t) async {
    await open(t, server: FakeAdminServer()..forced = 403);
    expect(find.text('Цей акаунт Hikka не має доступу до адмін-панелі.'), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-send')), findsNothing);
    expect(find.text('Спробувати ще'), findsOneWidget);
  });
}
