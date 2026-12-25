import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/services/backend_client.dart';
import 'package:miki_miki/services/source_prefs.dart';
import 'package:miki_miki/services/storage_service.dart';

import 'support/hikka_account_fakes.dart';

void main() {
  backendFallbackTests();
  backendGuideTests();
  late FakeBackend fake;
  late Map<String, dynamic> store;
  late BackendClient client;

  setUp(() {
    fake = FakeBackend();
    store = {};
    client = fake.client(store: store);
  });

  test('сесія створюється один раз і зберігається; одночасні виклики ділять один запит', () async {
    final a = await Future.wait([client.ensureSession(), client.ensureSession()]);
    expect(a[0], a[1]);
    expect(fake.calls, ['POST session']);
    await client.ensureSession();
    expect(fake.calls, ['POST session'], reason: 'діюча сесія не оновлюється');
    expect(store['session'], isNotEmpty);
  });

  test('сесія зі сховища використовується після перезапуску', () async {
    await client.ensureSession();
    final again = fake.client(store: store);
    await again.ensureSession();
    expect(fake.calls.where((c) => c == 'POST session'), hasLength(1));
  });

  test('обмін коду Hikka: надсилається лише код і сесія, повертається відповідь сервера', () async {
    final (status, body) = await client.hikkaToken('ref-12345678');
    expect(status, 200);
    expect(body['secret'], 'tok-ui');
    expect(fake.exchanges.single, {'request_reference': 'ref-12345678'});
    expect(fake.sessions.single, 'a' * 48);
  });

  test('сесію не створено: помилка бекенду', () async {
    fake.sessionStatus = 500;
    await expectLater(client.hikkaToken('ref-12345678'), throwsA(isA<BackendException>()));
  });

  test('ключ Moon: завантажується й запамʼятовується; при збої лишається збережений', () async {
    expect(client.cachedMoonKey, isEmpty);
    fake.moonKey = 'server-key';
    expect(await client.refreshMoonKey(), 'server-key');
    expect(store['moon_key'], 'server-key');
    fake.configStatus = 500;
    expect(await client.refreshMoonKey(), 'server-key', reason: 'збій бекенду ключ не стирає');
  });

  test('банери: бекенд повертає адреси й колір; «немає» — окремо; збій — null', () async {
    fake.bannersAnswer = {
      '5': {'url': 'https://image.tmdb.org/t/p/w1280/a.jpg', 'color': 0xFF336699},
      '6': null,
    };
    final out = await client.banners([
      {'mal': 5, 'titles': ['A']},
      {'mal': 6, 'titles': ['B']},
    ]);
    expect(out![5], ('https://image.tmdb.org/t/p/w1280/a.jpg', 0xFF336699));
    expect(out[6], (null, null));
    expect(fake.bannerRequests.single, [5, 6]);
    fake.bannersStatus = 500;
    expect(await client.banners([{'mal': 7, 'titles': ['C']}]), isNull, reason: 'бекенд недоступний — застосунок шукає сам');
    expect(await client.banners(const []), isEmpty);
  });

  test('ключ TMDB: приходить із бекенду разом із конфігом; власний ключ має перевагу', () async {
    BackendClient.instance = client;
    final own = StorageService.getTmdbKey();
    addTearDown(() => StorageService.saveTmdbKey(own));
    StorageService.saveTmdbKey('');
    expect(BackendClient.effectiveTmdbKey(), isEmpty);
    fake.moonKey = 'm';
    fake.tmdbKey = 'eyJserver';
    await client.refreshMoonKey();
    expect(store['tmdb_key'], 'eyJserver');
    expect(BackendClient.effectiveTmdbKey(), 'eyJserver');
    StorageService.saveTmdbKey('mine');
    expect(BackendClient.effectiveTmdbKey(), 'mine');
  });

  test('ключ для Moon: власний > з бекенду; вбудованого немає', () async {
    BackendClient.instance = client;
    final prefs = SourcePrefs.instance;
    final own = prefs.moonKey;
    addTearDown(() => prefs.moonKey = own);
    prefs.moonKey = '';
    expect(prefs.effectiveMoonKey, isEmpty);
    fake.moonKey = 'server-key';
    await client.refreshMoonKey();
    expect(prefs.effectiveMoonKey, 'server-key');
    prefs.moonKey = 'my-key';
    expect(prefs.effectiveMoonKey, 'my-key');
  });
}

void backendGuideTests() {
  test('гід по серіях MoonAnime: GET guide?mal= із сесією; функції ще нема (404) — більше не питаємо', () async {
    final calls = <(String, String?)>[];
    var deployed = true;
    final c = BackendClient(
      load: () => {},
      save: (_) {},
      transport: (method, url, headers, body) async {
        calls.add((url, headers['x-session']));
        if (url.endsWith('/session')) return (200, '{"session":"${'a' * 48}","expires":${DateTime.now().millisecondsSinceEpoch + 30 * 24 * 3600 * 1000}}');
        if (!deployed) return (404, '<html>Page not found</html>');
        return (200, '{"mal":61316,"eps":{"2":{"t":"Подолати піщаний час","d":1420}}}');
      },
    );
    final g = (await c.guide(61316))!;
    expect((g['eps'] as Map)['2'], {'t': 'Подолати піщаний час', 'd': 1420});
    expect(calls.last, ('https://europe-west1-miki-miki-729d9.cloudfunctions.net/guide?mal=61316', 'a' * 48));
    deployed = false;
    expect(await c.guide(61316), isNull);
    final n = calls.length;
    expect(await c.guide(52991), isNull);
    expect(calls, hasLength(n), reason: 'функції нема — до перезапуску не питаємо');
    expect(BackendClient.hostingOrigin, 'https://miki-miki-729d9.web.app');
  });
}

void backendFallbackTests() {
  test('основна адреса не резолвиться — запит іде через запасну й запамʼятовується', () async {
    final calls = <String>[];
    final store = <String, dynamic>{};
    final c = BackendClient(
      load: () => store,
      save: (d) => store..clear()..addAll(d),
      transport: (method, url, headers, body) async {
        calls.add(url);
        if (url.contains('cloudfunctions.net')) throw const BackendException('немає зʼєднання з бекендом: Failed host lookup');
        if (url.endsWith('/session')) return (200, '{"session":"${'a' * 48}","expires":${DateTime.now().millisecondsSinceEpoch + 30 * 24 * 3600 * 1000}}');
        return (200, '{"moonKey":"k"}');
      },
    );
    expect(await c.refreshMoonKey(), 'k');
    expect(calls.first, contains('cloudfunctions.net/session'));
    expect(calls.any((u) => u.startsWith('https://miki-miki-729d9.web.app/api/session')), isTrue);
    calls.clear();
    await c.refreshMoonKey();
    expect(calls.every((u) => u.contains('web.app')), isTrue, reason: 'далі одразу запасна адреса, без повторних невдач');
  });

  test('відповідь сервера (навіть помилка) запасну адресу не вмикає', () async {
    var n = 0;
    final c = BackendClient(
      load: () => {},
      save: (_) {},
      transport: (method, url, headers, body) async {
        n++;
        return (500, '{}');
      },
    );
    await expectLater(c.ensureSession(), throwsA(isA<BackendException>()));
    expect(n, 1);
  });

  // After DoH the TCP connection goes to an address the app found itself; https must still be TLS with the real host
  // (SNI, certificate). A bare socket sent plain HTTP to port 443: «Broken pipe» on every request (b131 on LTE)
  test('запит через адресу з DoH: TLS з справжнім іменем хоста', () async {
    final ctx = SecurityContext()
      ..useCertificateChain('test/data/tls/cert.pem')
      ..usePrivateKey('test/data/tls/key.pem');
    final server = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, ctx);
    String? host;
    server.listen((r) {
      host = r.headers.host;
      r.response
        ..statusCode = 200
        ..write('{"ok":true}');
      r.response.close();
    });
    try {
      final trust = SecurityContext()..setTrustedCertificates('test/data/tls/cert.pem');
      final (status, body) = await BackendClient.debugRequestVia('https://backend.test:${server.port}/session', '127.0.0.1', context: trust);
      expect(status, 200);
      expect(body, '{"ok":true}');
      expect(host, 'backend.test', reason: 'the request is for the real host, only the address is the found one');
      // A certificate for another name is refused: the address is replaced, the check is not
      await expectLater(BackendClient.debugRequestVia('https://other.test:${server.port}/session', '127.0.0.1', context: trust), throwsA(isA<BackendException>()));
    } finally {
      await server.close(force: true);
    }
  });
}
