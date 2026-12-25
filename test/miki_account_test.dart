import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/models/miki_profile_models.dart';
import 'package:miki_miki/services/backend_client.dart';
import 'package:miki_miki/services/google_native.dart';
import 'package:miki_miki/services/miki_account.dart';

import 'support/miki_fakes.dart';

void main() {
  late FakeMikiServer server;
  late Map<String, dynamic> backendStore;
  late BackendClient backend;
  late Map<String, dynamic> accountStore;
  final opened = <String>[];

  MikiAccount account({
    Duration poll = const Duration(milliseconds: 5),
    Duration timeout = const Duration(seconds: 2),
    String hikka = '',
    Future<String> Function(String clientId)? picker,
  }) =>
      MikiAccount(
        backend: () => backend,
        load: () => accountStore,
        save: (d) => accountStore = Map.of(d),
        urlOpener: (u) async {
          opened.add(u);
          return true;
        },
        hikkaToken: () => hikka,
        nativeGoogle: picker,
        googlePoll: poll,
        googleTimeout: timeout,
      );

  setUp(() {
    server = FakeMikiServer();
    backendStore = {};
    backend = server.client(store: backendStore);
    accountStore = {};
    opened.clear();
  });

  group('the account', () {
    test('sign up, then the profile is remembered for the next start (offline too)', () async {
      final a = account();
      expect(a.signedIn, isFalse);
      expect(await a.signUp(' Zeddy@Example.com ', 'longenough1'), isTrue);
      expect(a.me!.handle, 'zeddy');
      expect(a.email, 'zeddy@example.com');
      expect(a.verified, isFalse);
      final again = account();
      expect(again.me!.uid, a.me!.uid, reason: 'read from the store');
      expect(backendStore['signedIn'], isTrue);
    });

    test('errors in words; nothing changes', () async {
      final a = account();
      expect(await a.signUp('zeddy@example.com', 'short'), isFalse);
      expect(a.error, 'Пароль має бути щонайменше 8 символів.');
      await a.signUp('zeddy@example.com', 'longenough1');
      await a.signOut();
      expect(a.signedIn, isFalse);
      expect(await a.signIn('zeddy@example.com', 'wrong'), isFalse);
      expect(a.error, 'Неправильна пошта або пароль.');
      expect(await a.signUp('zeddy@example.com', 'longenough1'), isFalse);
      expect(a.error, contains('вже зареєстрована'));
      expect(await a.signIn('zeddy@example.com', 'longenough1'), isTrue);
      expect(a.error, isNull);
    });

    test('a 401 about who is signed in keeps the session; only a refused session is replaced', () async {
      final a = account();
      await a.signUp('zeddy@example.com', 'longenough1');
      final sid = backendStore['session'];
      await a.signOut();
      // signed out: the social function answers 401 signed_out — the same session stays
      final (status, j) = await backend.social('follow', {'uid': 'x'});
      expect((status, j['error']), (401, 'signed_out'));
      expect(backendStore['session'], sid);
      // the server forgot the session: a new one
      server.sessions.remove(sid);
      expect((await backend.account('me')).$1, 200);
      expect(backendStore['session'], isNot(sid));
    });

    test('a signed-in session is not replaced on the local clock: the server prolongs it', () async {
      final a = account();
      await a.signUp('zeddy@example.com', 'longenough1');
      final sid = backendStore['session'];
      backendStore['expires'] = DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch;
      final fresh = server.client(store: backendStore);
      expect(await fresh.ensureSession(), sid, reason: 'less than a day left, but somebody is signed in on it');
      await fresh.account('me');
      expect(backendStore['expires'], greaterThan(DateTime.now().add(const Duration(days: 29)).millisecondsSinceEpoch));
    });

    test('Google: the browser opens, the app waits for the server; cancelling stops waiting', () async {
      final a = account();
      final done = a.signInWithGoogle();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(opened.single, startsWith('https://accounts.google.com/'));
      expect(a.waitingGoogle, isTrue);
      server.completeGoogle('liken@gmail.com');
      expect(await done, isTrue);
      expect(a.me!.handle, 'liken');
      expect(a.verified, isTrue);
      expect(a.waitingGoogle, isFalse);

      await a.signOut();
      final b = account();
      final waiting = b.signInWithGoogle();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      b.cancelGoogle();
      expect(await waiting, isFalse);
      expect(b.waitingGoogle, isFalse);
      expect(b.error, isNull, reason: 'cancelled is not an error');
    });

    test('Google на Android: системний вибір акаунта, без браузера', () async {
      final asked = <String>[];
      final a = account(picker: (client) async {
        asked.add(client);
        return '$client|liken@gmail.com';
      });
      expect(await a.signInWithGoogle(), isTrue);
      expect(asked, ['web-client.apps.googleusercontent.com'], reason: 'the token is asked for the server\'s web client');
      expect(opened, isEmpty, reason: 'no browser');
      expect(a.me!.handle, 'liken');
      expect(a.waitingGoogle, isFalse);
    });

    test('Google на Android: закрили вибір — ні помилки, ні браузера', () async {
      final a = account(picker: (_) async => throw const GoogleNativeException(GoogleNativeFailure.cancelled, 'canceled'));
      expect(await a.signInWithGoogle(), isFalse);
      expect(a.error, isNull);
      expect(opened, isEmpty);
      expect(a.signedIn, isFalse);
    });

    test('Google на Android: вибір недоступний або старий сервер — браузер', () async {
      final a = account(picker: (_) async => throw const GoogleNativeException(GoogleNativeFailure.unavailable, 'providerConfigurationError'));
      final done = a.signInWithGoogle();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(opened.single, startsWith('https://accounts.google.com/'));
      server.completeGoogle('liken@gmail.com');
      expect(await done, isTrue);

      await a.signOut();
      opened.clear();
      server.googleOnDevice = false;
      var asked = false;
      final b = account(picker: (_) async {
        asked = true;
        return 'x';
      });
      final again = b.signInWithGoogle();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(asked, isFalse, reason: 'the server cannot check a token yet');
      expect(opened.single, startsWith('https://accounts.google.com/'));
      server.completeGoogle('liken@gmail.com');
      expect(await again, isTrue);
    });

    test('Google на Android: токен не для нашого клієнта — помилка', () async {
      final a = account(picker: (_) async => 'other-client|liken@gmail.com');
      expect(await a.signInWithGoogle(), isFalse);
      expect(a.error, contains('Google не підтвердив'));
      expect(opened, isEmpty);
    });

    test('Google: nobody signed in in time', () async {
      final a = account(timeout: const Duration(milliseconds: 40));
      expect(await a.signInWithGoogle(), isFalse);
      expect(a.error, contains('не завершено'));
    });

    test('the server without the new functions yet (404): said so, nothing lost', () async {
      final a = account();
      await a.signUp('zeddy@example.com', 'longenough1');
      server.forceStatus = 404;
      await a.refresh();
      expect(a.signedIn, isTrue, reason: 'the last known stays');
      expect(await a.updateProfile(name: 'X'), isFalse);
      expect(a.error, 'Сервер Miki Miki ще не оновлено для акаунтів.');
    });
  });

  group('the own profile', () {
    test('name, about, links, nickname; a taken nickname in words', () async {
      final a = account();
      await a.signUp('zeddy@example.com', 'longenough1');
      server.addUser('taken');
      expect(await a.updateProfile(name: 'Zeddy', bio: 'Про мене', links: const [MikiLink(title: 'GitHub', url: 'https://github.com/x')]), isTrue);
      expect(a.me!.name, 'Zeddy');
      expect(a.me!.links.single.title, 'GitHub');
      expect(await a.updateProfile(handle: 'Taken'), isFalse);
      expect(a.error, 'Цей нік уже зайнятий.');
      final uid = a.me!.uid;
      expect(await a.updateProfile(handle: 'zeddy.coder'), isTrue);
      expect(a.me!.handle, 'zeddy.coder');
      expect(a.me!.uid, uid, reason: 'the id stays');
      final old = await MikiSocial(backend: () => backend).profile(handle: 'zeddy');
      expect(old.user.uid, uid, reason: 'the old nickname leads to the same person');
    });

    test('pictures: sent with the crop; too big refused before sending', () async {
      final a = account();
      await a.signUp('zeddy@example.com', 'longenough1');
      expect(await a.setImage(MikiImageKind.avatar, Uint8List.fromList(List.filled(500, 7)), crop: const Rect.fromLTWH(0.1, 0, 0.5, 1)), isTrue);
      expect(a.me!.avatar, contains('avatar-1.webp'));
      expect(await a.setImage(MikiImageKind.cover, Uint8List(9 * 1024 * 1024)), isFalse);
      expect(a.error, contains('8 МБ'));
      expect(server.imageCalls, 1);
      expect(await a.removeImage(MikiImageKind.avatar), isTrue);
      expect(a.me!.avatar, isNull);
    });

    test('import from Hikka needs its sign-in', () async {
      var a = account();
      await a.signUp('zeddy@example.com', 'longenough1');
      expect(await a.importHikka(), isFalse);
      expect(a.error, 'Спершу увійдіть в акаунт Hikka.');
      a = account(hikka: 'hikka-token-xxxxxxxxxx');
      expect(await a.importHikka(), isTrue);
      expect(a.me!.hikka, 'ZEDDY');
    });
  });

  group('follows', () {
    test('by id; counters; lists know whom I follow; a new nickname shows at once', () async {
      final a = account();
      await a.signUp('zeddy@example.com', 'longenough1');
      final social = MikiSocial(backend: () => backend);
      final other = server.addUser('bee', name: 'Бджілка');
      final view = await social.profile(handle: 'bee');
      expect(view.youFollow, isFalse);
      final after = await social.setFollow(other, true);
      expect(after.followers, 1);
      final followers = await social.followers(other);
      expect(followers.items.single.uid, a.me!.uid);
      final following = await social.following(a.me!.uid);
      expect(following.items.single.displayName, 'Бджілка');
      expect(following.items.single.youFollow, isTrue);
      server.users[other]!['handle'] = 'bee2';
      expect((await social.following(a.me!.uid)).items.single.handle, 'bee2');
      expect((await social.setFollow(other, false)).followers, 0);
    });

    test('pages of 30, newest first', () async {
      final a = account();
      await a.signUp('zeddy@example.com', 'longenough1');
      final me = a.me!.uid;
      for (var i = 0; i < 45; i++) {
        server.follow(server.addUser('f$i'), me);
      }
      final social = MikiSocial(backend: () => backend);
      final first = await social.followers(me);
      expect(first.items.length, 30);
      expect(first.items.first.handle, 'f44');
      final second = await social.followers(me, after: first.next);
      expect(second.items.length, 15);
      expect(second.next, isNull);
    });

    test('signed out: following is refused in words', () async {
      final other = server.addUser('bee');
      final social = MikiSocial(backend: () => backend);
      await expectLater(social.setFollow(other, true), throwsA(isA<MikiError>().having((e) => e.text, 'text', 'Спершу увійдіть в акаунт Miki Miki.')));
    });
  });
}
