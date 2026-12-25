import 'dart:async';

import 'app_log.dart';
import 'app_updater.dart';
import 'hikka_api.dart';
import 'hikka_auth.dart';
import 'hikka_nav.dart';
import 'quick_play.dart';

/// `miki://open/…` links that open the app from outside (a browser, a message, another app).
///
/// Supported:
/// - `miki://open`: just open the app (the page redirects here after Hikka sign-in);
/// - `miki://open/anime/<slug>`, `/character/<slug>`, `/collection/<id>`, `/article/<slug>`: open a page;
/// - `miki://open/update`: the "Доступне оновлення" window (a tap on a "new version" notification);
/// - `miki://open/notifications`: the "Сповіщення" page (a tap on an announcement);
/// - `miki://open/downloads`: the "Завантаження" page (a tap on the downloads' notification);
/// - `miki://open/watch/<slug>?ep=<n>&t=<seconds>&team=<dub>`: the title page, and episode n playing from that moment
///   in that dub (else the default one); the control desk's review opens disputed times so;
/// - `miki://open/auth?reference=<code>`: finish Hikka sign-in, but only while a sign-in is actually in progress
///   (a foreign link cannot silently sign you in to someone else's account).
class DeepLinks {
  DeepLinks._();

  static const String scheme = 'miki';
  static const String host = 'open';

  static final RegExp _id = RegExp(r'^[A-Za-z0-9._\-]{1,160}$');

  /// Shareable link to a title page
  static String anime(String slug) => '$scheme://$host/anime/$slug';

  /// A moment of an episode
  static String watch(String slug, int ep, {double? at, String? team}) => Uri(
        scheme: scheme,
        host: host,
        pathSegments: ['watch', slug],
        queryParameters: {'ep': '$ep', if (at != null) 't': at.toStringAsFixed(1), if (team != null && team.isNotEmpty) 'team': team},
      ).toString();

  /// Plays the moment (tests replace it)
  static Future<bool> Function(String slug, int ep, Duration? at, String? team) playAt = _playAt;

  static Future<bool> _playAt(String slug, int ep, Duration? at, String? team) async {
    try {
      final anime = await HikkaApi.instance.anime(slug);
      return await QuickPlay.at(anime, ep: ep, team: team, startAt: at);
    } catch (e) {
      AppLog.w('посилання', 'серію не відкрито: $e');
      return false;
    }
  }

  /// Handles a link. `true`: recognized and executed (or it is just an open), `false`: ignored.
  static bool handle(String link, {HikkaNav? nav, HikkaAuth? auth, AppUpdater? updater}) {
    final uri = Uri.tryParse(link.trim());
    if (uri == null || uri.scheme != scheme || uri.host != host) return false;
    AppLog.i('посилання', 'відкриваю ${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}');
    final seg = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (seg.isEmpty) return true;

    final n = nav ?? HikkaNav.instance;
    switch (seg.first) {
      case 'auth':
        final a = auth ?? HikkaAuth.instance;
        final ref = uri.queryParameters['reference'] ?? uri.queryParameters['request_reference'];
        if (ref == null || ref.isEmpty || a.phase != HikkaAuthPhase.waiting) {
          AppLog.w('посилання', 'код входу проігноровано: вхід не очікується');
          return false;
        }
        return a.submit(ref);
      case 'update':
        (updater ?? AppUpdater.instance).requestPrompt();
        return true;
      case 'notifications':
        n.openNotifications();
        return true;
      case 'downloads':
        n.openDownloads();
        return true;
      case 'watch':
        final ep = int.tryParse(uri.queryParameters['ep'] ?? '');
        if (seg.length < 2 || !_id.hasMatch(seg[1]) || ep == null || ep < 0 || ep > 5000) return false;
        final t = double.tryParse(uri.queryParameters['t'] ?? '');
        final at = t == null || t < 0 || t > 20000 ? null : Duration(milliseconds: (t * 1000).round());
        // The page first (it stays if the episode can't be played), then the episode over it
        n.openAnime(seg[1]);
        unawaited(playAt(seg[1], ep, at, uri.queryParameters['team']));
        return true;
      case 'anime' || 'character' || 'collection' || 'article':
        if (seg.length < 2 || !_id.hasMatch(seg[1])) return false;
        final id = seg[1];
        switch (seg.first) {
          case 'anime':
            n.openAnime(id);
          case 'character':
            n.openCharacter(id);
          case 'collection':
            n.openCollection(id);
          default:
            n.openArticle(id);
        }
        return true;
    }
    return false;
  }
}
