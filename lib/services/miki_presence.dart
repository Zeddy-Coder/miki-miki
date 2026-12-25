// «Online» and what plays now, for the people who may see it (tools/backend/social.ts: presence.ping / presence.off).
// While the app is on screen and somebody is signed in to Miki Miki, it pings once a [MikiPresenceService.every]; the
// player nudges it at once when playing starts or stops or the episode changes (not more often than [minGap]).
// Leaving the app or signing out says «offline» at once. Local files are never told: only site episodes of a title.

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../models/miki_profile_models.dart';
import 'app_log.dart';
import 'miki_account.dart';

class MikiPresenceService with WidgetsBindingObserver {
  static MikiPresenceService instance = MikiPresenceService();

  final MikiAccount Function() _account;
  final MikiSocial Function() _social;
  final DateTime Function() _now;

  /// How often «online» is renewed (the server keeps it for 150 s)
  final Duration every;

  /// The nearest a nudge may follow the last ping
  final Duration minGap;

  MikiPresenceService({
    MikiAccount Function()? account,
    MikiSocial Function()? social,
    DateTime Function()? now,
    this.every = const Duration(seconds: 60),
    this.minGap = const Duration(seconds: 15),
  })  : _account = account ?? (() => MikiAccount.instance),
        _social = social ?? (() => MikiSocial.instance),
        _now = now ?? DateTime.now;

  /// What plays now (the player sets it); null — nothing to tell
  MikiActivity? Function()? source;

  Timer? _timer;
  Timer? _soon;
  DateTime? _last;
  bool _started = false;
  bool _bound = false;
  bool _foreground = true;
  bool _online = false;
  String? _uid;

  /// Starts following the account and the app's state (once, at start)
  void start() {
    if (_started) return;
    _started = true;
    _bound = true;
    WidgetsBinding.instance.addObserver(this);
    _account().addListener(_sync);
    _sync();
  }

  @visibleForTesting
  void startWithoutBinding() {
    if (_started) return;
    _started = true;
    _account().addListener(_sync);
    _sync();
  }

  void stop() {
    if (!_started) return;
    _started = false;
    if (_bound) WidgetsBinding.instance.removeObserver(this);
    _bound = false;
    _account().removeListener(_sync);
    _cancel();
  }

  bool get _should => _started && _foreground && _account().signedIn;

  void _sync() {
    final uid = _account().me?.uid;
    if (_should) {
      if (!_online || uid != _uid) {
        _uid = uid;
        unawaited(_ping());
      }
      _timer ??= Timer.periodic(every, (_) => unawaited(_ping()));
    } else {
      _cancel();
      // Signing out tells the server itself (MikiAccount.signOut); leaving the app — here
      if (_online && _account().signedIn) unawaited(_off());
      _online = false;
    }
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _soon?.cancel();
    _soon = null;
  }

  /// Something changed in the player: tell it soon (at once, unless the last ping was a moment ago)
  void nudge() {
    if (!_should) return;
    final last = _last;
    final wait = last == null ? Duration.zero : minGap - _now().difference(last);
    if (wait <= Duration.zero) {
      unawaited(_ping());
    } else {
      _soon ??= Timer(wait, () {
        _soon = null;
        unawaited(_ping());
      });
    }
  }

  MikiActivity? _activity() {
    try {
      return source?.call();
    } catch (e) {
      AppLog.w('акаунт', 'активність: $e');
      return null;
    }
  }

  Future<void> _ping() async {
    if (!_should) return;
    _last = _now();
    _online = true;
    try {
      await _social().ping(_activity());
    } catch (e) {
      // Not worth the person's attention: the next minute tries again
      if (AppLog.on) AppLog.d('акаунт', 'статус: $e');
    }
  }

  Future<void> _off() async {
    try {
      await _social().offline();
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    if (fg == _foreground) return;
    _foreground = fg;
    _sync();
  }
}
