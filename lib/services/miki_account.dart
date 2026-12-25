// The Miki Miki account (e-mail + password, Google) and profiles with follows — through our backend
// (tools/backend/account.ts, social.ts). The sign-in lives in the backend session (`BackendClient`): the app never holds
// a password or a Firebase token; a session somebody signed in on is kept until the server lets it go.
import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import '../models/miki_profile_models.dart';
import 'app_log.dart';
import 'backend_client.dart';
import 'google_native.dart';
import 'hikka_auth.dart';
import 'storage_service.dart';
import 'system_controls.dart';
import '../utils/platform_info.dart';

/// What went wrong, in words for the person (the server's code → Ukrainian)
String mikiErrorText(String? code, {int? status}) => switch (code) {
      'email_taken' => 'Ця пошта вже зареєстрована. Увійдіть або скиньте пароль.',
      'bad_email' => 'Перевірте адресу пошти.',
      'weak_password' => 'Пароль має бути щонайменше 8 символів.',
      'bad_credentials' => 'Неправильна пошта або пароль.',
      'too_many' || 'slow_down' => 'Забагато спроб. Зачекайте кілька хвилин.',
      'disabled' => 'Цей акаунт вимкнено.',
      'provider_off' => 'Цей спосіб входу ще не ввімкнено на сервері.',
      'handle_taken' => 'Цей нік уже зайнятий.',
      'handle_bad' => 'Нік: від 3 до 20 латинських літер, цифр, «_» чи «.».',
      'handle_soon' => 'Нік можна змінювати раз на 14 днів.',
      'bad_links' => 'Посилання мають починатися з https://.',
      'bad_image' => 'Це не схоже на картинку, або вона більша за 8 МБ.',
      'image_too_big' => 'Завелика анімація: до 1000 кадрів і до 200 мільйонів пікселів у всіх кадрах разом (для 640×640 — до 480 кадрів).',
      'signed_out' => 'Спершу увійдіть в акаунт Miki Miki.',
      'no_hikka_token' || 'bad_hikka_token' => 'Спершу увійдіть в акаунт Hikka.',
      'not_found' => status == 404 ? 'Не знайдено.' : 'Не знайдено.',
      'offline' => 'Немає зʼєднання із сервером Miki Miki.',
      'not_deployed' => 'Сервер Miki Miki ще не оновлено для акаунтів.',
      'google_timeout' => 'Вхід через Google не завершено. Спробуйте ще раз.',
      'bad_google' => 'Google не підтвердив вхід. Спробуйте ще раз.',
      _ => 'Не вдалося. Спробуйте ще раз.',
    };

/// The answer's error code: the server's `error`, or what the status says
String _codeOf(int status, Map<String, dynamic> j) {
  final e = j['error'];
  if (e is String && e.isNotEmpty) return e;
  if (status == 404) return 'not_deployed';
  return 'failed';
}

/// A picture of a profile
enum MikiImageKind { avatar, cover }

/// The signed-in Miki Miki account (ChangeNotifier): who it is, signing in and out, the profile's own changes
class MikiAccount extends ChangeNotifier {
  static MikiAccount instance = MikiAccount();
  static const String section = 'miki_account';

  final BackendClient Function() _backend;
  final SectionLoader _load;
  final SectionSaver _save;
  final Future<bool> Function(String url) _openUrl;
  final String Function() _hikkaToken;

  /// A Google ID token for the given web client from the system account picker (Android); null — only the browser
  final Future<String> Function(String clientId)? _nativeGoogle;

  /// How often and how long `me` is asked while the person signs in with Google in the browser
  final Duration googlePoll;
  final Duration googleTimeout;

  MikiAccount({
    BackendClient Function()? backend,
    SectionLoader? load,
    SectionSaver? save,
    Future<bool> Function(String url)? urlOpener,
    String Function()? hikkaToken,
    Future<String> Function(String clientId)? nativeGoogle,
    this.googlePoll = const Duration(seconds: 2),
    this.googleTimeout = const Duration(minutes: 5),
  })  : _backend = backend ?? (() => BackendClient.instance),
        _load = load ?? (() => StorageService.getSection(section)),
        _save = save ?? ((d) => StorageService.saveSection(section, d)),
        _openUrl = urlOpener ?? SystemControls.openUrl,
        _hikkaToken = hikkaToken ?? (() => HikkaAuth.instance.token),
        _nativeGoogle = nativeGoogle ?? (AppPlatform.isAndroid ? GoogleNative.idToken : null) {
    final raw = _load();
    if (raw['me'] is Map) {
      _me = MikiUser.fromJson(raw['me'] as Map);
      _email = raw['email'] as String?;
      _verified = raw['verified'] == true;
    }
  }

  MikiUser? _me;
  String? _email;
  bool _verified = false;
  bool _busy = false;
  bool _waitingGoogle = false;
  String? _error;
  int _googleRun = 0;

  /// Who is signed in (the last known, also offline); null — nobody
  MikiUser? get me => _me;
  bool get signedIn => _me != null;
  String? get email => _email;

  /// Whether the e-mail is confirmed (Google's always is)
  bool get verified => _verified;
  bool get busy => _busy;

  /// Waiting for the browser: the person signs in with Google there
  bool get waitingGoogle => _waitingGoogle;

  /// The last error in words (null — none)
  String? get error => _error;

  void _set({MikiUser? me, bool clear = false, String? email, bool? verified}) {
    if (clear) {
      _me = null;
      _email = null;
      _verified = false;
    } else {
      if (me != null) _me = me;
      if (email != null) _email = email;
      if (verified != null) _verified = verified;
    }
    _save({if (_me != null) 'me': _me!.toJson(), if (_email != null) 'email': _email, 'verified': _verified});
    notifyListeners();
  }

  bool _took(int status, Map<String, dynamic> j) {
    if (status == 200 && j['user'] is Map) {
      _set(me: MikiUser.fromJson(j['user'] as Map), email: j['email'] as String?, verified: j['verified'] == true);
      return true;
    }
    if (status == 200 && j.containsKey('user')) {
      _set(clear: true);
      return true;
    }
    return false;
  }

  Future<T> _run<T>(Future<T> Function() body, T failed, {bool quiet = false}) async {
    if (!quiet) {
      _busy = true;
      _error = null;
      notifyListeners();
    }
    try {
      return await body();
    } on BackendException catch (e) {
      AppLog.w('акаунт', e.message);
      _error = mikiErrorText(e.status == null ? 'offline' : 'failed');
      return failed;
    } finally {
      if (!quiet) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  bool _fail(int status, Map<String, dynamic> j) {
    final code = _codeOf(status, j);
    _error = mikiErrorText(code, status: status);
    AppLog.w('акаунт', 'відповідь $status: $code');
    return false;
  }

  /// Asks the server who is signed in (at start, after Google); keeps the last known when it cannot be reached
  Future<void> refresh() => _run(() async {
        final (status, j) = await _backend().account('me');
        if (!_took(status, j) && status != 404) AppLog.w('акаунт', 'me: $status');
      }, null, quiet: true);

  Future<bool> signIn(String email, String password) => _run(() async {
        final (status, j) = await _backend().account('signIn', {'email': email.trim(), 'password': password});
        if (_took(status, j)) {
          AppLog.i('акаунт', 'вхід поштою');
          return true;
        }
        return _fail(status, j);
      }, false);

  Future<bool> signUp(String email, String password) => _run(() async {
        final (status, j) = await _backend().account('signUp', {'email': email.trim(), 'password': password});
        if (_took(status, j)) {
          AppLog.i('акаунт', 'реєстрація поштою');
          return true;
        }
        return _fail(status, j);
      }, false);

  /// A letter to reset the password (the answer is the same whether such an account exists or not)
  Future<bool> resetPassword(String email) => _run(() async {
        final (status, j) = await _backend().account('resetPassword', {'email': email.trim()});
        return status == 200 ? true : _fail(status, j);
      }, false);

  /// Google. On Android — the system account picker, no browser (when it cannot be used here: the browser after all).
  /// Elsewhere the browser opens Google's page; meanwhile the server is asked who is signed in, until somebody is or
  /// [googleTimeout] passes. [cancelGoogle] stops waiting
  Future<bool> signInWithGoogle() async {
    final pick = _nativeGoogle;
    if (pick != null) {
      final done = await _googleOnDevice(pick);
      if (done != null) return done;
      AppLog.i('акаунт', 'Google на пристрої недоступний — через браузер');
    }
    return _googleInBrowser();
  }

  /// true / false — signed in or not (cancelled: no error); null — the picker cannot be used, the browser should be
  Future<bool?> _googleOnDevice(Future<String> Function(String clientId) pick) => _run<bool?>(() async {
        final (cs, cj) = await _backend().account('google.config');
        final clientId = cj['clientId'];
        if (cs != 200 || clientId is! String || clientId.isEmpty) {
          AppLog.w('акаунт', 'google.config: $cs');
          return null;
        }
        final String token;
        try {
          token = await pick(clientId);
        } on GoogleNativeException catch (e) {
          return e.failure == GoogleNativeFailure.cancelled ? false : null;
        }
        final (status, j) = await _backend().account('google.idToken', {'idToken': token});
        if (_took(status, j)) {
          AppLog.i('акаунт', 'вхід через Google на пристрої');
          return true;
        }
        return _fail(status, j);
      }, false);

  Future<bool> _googleInBrowser() async {
    final run = ++_googleRun;
    final started = await _run(() async {
      final (status, j) = await _backend().account('google.start');
      final url = j['url'];
      if (status != 200 || url is! String) return _fail(status, j);
      if (!await _openUrl(url)) {
        _error = 'Не вдалося відкрити браузер.';
        return false;
      }
      return true;
    }, false);
    if (!started || run != _googleRun) return false;
    _waitingGoogle = true;
    notifyListeners();
    final until = DateTime.now().add(googleTimeout);
    try {
      while (run == _googleRun && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(googlePoll);
        if (run != _googleRun) return false;
        try {
          final (status, j) = await _backend().account('me');
          if (status == 200 && j['user'] is Map) {
            _took(status, j);
            AppLog.i('акаунт', 'вхід через Google');
            return true;
          }
        } on BackendException catch (e) {
          AppLog.w('акаунт', 'очікування Google: ${e.message}');
        }
      }
      if (run == _googleRun) _error = mikiErrorText('google_timeout');
      return false;
    } finally {
      if (run == _googleRun) {
        _waitingGoogle = false;
        notifyListeners();
      }
    }
  }

  void cancelGoogle() {
    _googleRun++;
    if (_waitingGoogle) {
      _waitingGoogle = false;
      notifyListeners();
    }
  }

  Future<void> signOut() => _run(() async {
        try {
          // Offline at once (else «online» would stay for a couple of minutes)
          try {
            await _backend().social('presence.off');
          } catch (_) {}
          await _backend().account('signOut');
        } finally {
          _set(clear: true);
          AppLog.i('акаунт', 'вихід');
        }
      }, null);

  // ── The own profile ─────────────────────────────────────────────────────────

  bool _tookUser(int status, Map<String, dynamic> j) {
    if (status == 200 && j['user'] is Map) {
      _set(me: MikiUser.fromJson(j['user'] as Map));
      return true;
    }
    return _fail(status, j);
  }

  /// Changes what is given; the nickname is checked by the server (free, allowed, not too often)
  Future<bool> updateProfile({String? name, String? bio, List<MikiLink>? links, String? handle, MikiPresenceVisibility? presenceVisibility}) => _run(() async {
        final (status, j) = await _backend().social('profile.update', {
          if (presenceVisibility != null) 'presenceVisibility': presenceVisibility.name,
          if (name != null) 'name': name,
          if (bio != null) 'bio': bio,
          if (links != null) 'links': [for (final l in links) l.toJson()],
          if (handle != null) 'handle': handle.trim().toLowerCase(),
        });
        return _tookUser(status, j);
      }, false);

  /// A new avatar or cover: [bytes] of a JPEG/PNG/WebP/GIF (up to 8 MB), [crop] — the part to keep (0…1 of the picture)
  Future<bool> setImage(MikiImageKind kind, Uint8List bytes, {Rect? crop}) => _run(() async {
        if (bytes.length > 8 * 1024 * 1024) return _fail(413, const {'error': 'bad_image'});
        final (status, j) = await _backend().social('profile.image', {
          'kind': kind.name,
          'data': base64Encode(bytes),
          if (crop != null) 'crop': {'x': crop.left, 'y': crop.top, 'w': crop.width, 'h': crop.height},
        });
        return _tookUser(status, j);
      }, false);

  Future<bool> removeImage(MikiImageKind kind) => _run(() async {
        final (status, j) = await _backend().social('profile.image', {'kind': kind.name, 'remove': true});
        return _tookUser(status, j);
      }, false);

  /// Copies avatar, cover, about and links from the signed-in Hikka account (once; then they are ours)
  Future<bool> importHikka() => _run(() async {
        final token = _hikkaToken();
        if (token.isEmpty) return _fail(401, const {'error': 'no_hikka_token'});
        final (status, j) = await _backend().social('profile.importHikka', const {}, token);
        return _tookUser(status, j);
      }, false);

  /// After following somebody: the own counter as the server has it (asked quietly)
  void noteFollowing(int delta) {
    final me = _me;
    if (me == null) return;
    _set(me: me.copyWith(following: (me.following + delta).clamp(0, 1 << 30)));
  }
}

/// Other people's profiles and follows (by id)
class MikiSocial {
  static MikiSocial instance = MikiSocial();

  final BackendClient Function() _backend;

  MikiSocial({BackendClient Function()? backend}) : _backend = backend ?? (() => BackendClient.instance);

  /// Somebody's profile by nickname (an old one, changed within 30 days, leads to the same person) or by id
  Future<MikiProfileView> profile({String? handle, String? uid}) async {
    final (status, j) = await _backend().social('profile.get', {if (uid != null) 'uid': uid, if (handle != null) 'handle': handle});
    if (status != 200 || j['user'] is! Map) throw MikiError(_codeOf(status, j), status);
    return MikiProfileView(MikiUser.fromJson(j['user'] as Map), youFollow: j['youFollow'] == true, followsYou: j['followsYou'] == true);
  }

  /// Follows or stops following [uid]; returns their profile with the new counters
  Future<MikiUser> setFollow(String uid, bool follow) async {
    final (status, j) = await _backend().social(follow ? 'follow' : 'unfollow', {'uid': uid});
    if (status != 200 || j['user'] is! Map) throw MikiError(_codeOf(status, j), status);
    return MikiUser.fromJson(j['user'] as Map);
  }

  Future<MikiPage> followers(String uid, {int? after}) => _page('followers', uid, after);
  Future<MikiPage> following(String uid, {int? after}) => _page('following', uid, after);

  Future<MikiPage> _page(String action, String uid, int? after) async {
    final (status, j) = await _backend().social(action, {'uid': uid, if (after != null) 'after': after});
    if (status != 200 || j['items'] is! List) throw MikiError(_codeOf(status, j), status);
    return MikiPage([for (final x in j['items'] as List) if (x is Map) MikiUserCard.fromJson(x)], (j['next'] as num?)?.toInt());
  }

  /// «Online» for a couple of minutes, with what plays now ([activity] null — nothing)
  Future<void> ping(MikiActivity? activity) async {
    final (status, j) = await _backend().social('presence.ping', {'activity': activity?.toPing()});
    if (status != 200) throw MikiError(_codeOf(status, j), status);
  }

  /// Offline at once (the app closes, the account signs out)
  Future<void> offline() async {
    final (status, j) = await _backend().social('presence.off');
    if (status != 200) throw MikiError(_codeOf(status, j), status);
  }

  /// People by the start of their nickname or name
  Future<List<MikiUserCard>> search(String q) async {
    final (status, j) = await _backend().social('search', {'q': q});
    if (status != 200 || j['items'] is! List) throw MikiError(_codeOf(status, j), status);
    return [for (final x in j['items'] as List) if (x is Map) MikiUserCard.fromJson(x)];
  }
}

/// A refused request of [MikiSocial]: [code] as the server said it, [text] — in words
class MikiError implements Exception {
  final String code;
  final int status;
  const MikiError(this.code, this.status);

  String get text => mikiErrorText(code, status: status);

  @override
  String toString() => 'MikiError($status, $code)';
}
