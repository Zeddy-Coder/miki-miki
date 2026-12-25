// Miki Miki's open base of skip segments (`/api/v1/skips`, backend `open.ts`), as one more base beside AniSkip and
// Anime Skip — and the way back: what people mark by hand and what listening is sure of goes there, for other players
// too. A title is `mal:<id>`, or `moon:<id>` for a MoonAnime title Hikka does not have.

import 'dart:async';

import '../app_log.dart';
import '../backend_client.dart';
import '../miki_account.dart';
import '../storage_service.dart';
import 'aniskip.dart';

/// The base's call: (method, path, body, write) → (status, answer); tests put their own
typedef MikiOpenCall = Future<(int, Map<String, dynamic>)> Function(String method, String path, Object? body, bool write);

class MikiSkips {
  static MikiSkips instance = MikiSkips();

  final MikiOpenCall _call;
  final bool Function() _signedIn;
  final DateTime Function() _now;

  MikiSkips({MikiOpenCall? call, bool Function()? signedIn, DateTime Function()? now})
      : _call = call ?? ((m, p, b, w) => BackendClient.instance.open(m, p, body: b, write: w)),
        _signedIn = signedIn ?? (() => MikiAccount.instance.signedIn),
        _now = now ?? DateTime.now;

  static const Duration _fresh = Duration(minutes: 10);
  final Map<String, (DateTime, List<AniSkipTime>)> _cache = {};

  /// Whether what the app learns goes to the base («Ділитися таймкодами», on by default)
  static bool get shareOn => StorageService.getSection('miki_skips')['share'] != false;
  static set shareOn(bool v) => StorageService.saveSection('miki_skips', {...StorageService.getSection('miki_skips'), 'share': v});

  static String _kind(SkipKind k) => switch (k) {
        SkipKind.op => 'op',
        SkipKind.ed => 'ed',
        SkipKind.mixedOp => 'mixed-op',
        SkipKind.mixedEd => 'mixed-ed',
        SkipKind.recap => 'recap',
      };

  /// The segments of an episode as AniSkip's times (`mk:<id>`); null — the base could not be reached. [team]: the dub
  /// played — where the base has this dub's own segment of a kind for a video this long, other dubs' ones as long are
  /// left out (two dubs' videos may be as long, and their openings in different places)
  Future<List<AniSkipTime>?> times(String title, int episode, double duration, {String? team}) async {
    final dub = (team ?? '').trim();
    final key = '$title/$episode/${duration.round()}/$dub';
    final kept = _cache[key];
    if (kept != null && _now().difference(kept.$1) < _fresh) return kept.$2;
    try {
      final query = [if (duration > 0) 'duration=${duration.toStringAsFixed(0)}', if (dub.isNotEmpty) 'team=${Uri.encodeQueryComponent(dub)}'];
      final (status, j) = await _call('GET', 'skips/${Uri.encodeComponent(title)}/$episode${query.isEmpty ? '' : '?${query.join('&')}'}', null, false);
      if (status != 200) return kept?.$2;
      final out = <AniSkipTime>[];
      String norm(Object? t) => '${t ?? ''}'.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
      // The kinds the played dub has a segment of for this video (the base puts those first)
      final ownKinds = <String>{
        for (final r in (j['results'] is List ? j['results'] as List : const []))
          if (r is Map && dub.isNotEmpty && r['fits'] == true && norm(r['team']) == norm(dub) && ((r['votes'] as num?) ?? 0) > -5) '${r['skipType']}',
      };
      for (final r in (j['results'] is List ? j['results'] as List : const [])) {
        if (r is! Map) continue;
        if (ownKinds.contains('${r['skipType']}') && r['fits'] == true && norm(r['team']) != norm(dub)) continue;
        final kind = AniSkipTime.kindOf('${r['skipType']}');
        final iv = r['interval'];
        if (kind == null || iv is! Map) continue;
        final s = (iv['startTime'] as num?)?.toDouble();
        final e = (iv['endTime'] as num?)?.toDouble();
        if (s == null || e == null || e <= s) continue;
        // Disputed by enough of those who watched this very version: not used (the base hides those itself, at −5)
        final votes = ((r['votes'] as num?) ?? 0).toInt();
        if (votes <= -5) continue;
        // Skipped by itself only when locked, or confirmed by two and undisputed; else the button only
        final trusted = r['locked'] == true || (votes >= 2 && r['disputed'] != true);
        out.add(AniSkipTime(kind, s, e, (r['episodeLength'] as num?)?.toDouble() ?? 0, id: 'mk:${r['skipId']}', trusted: trusted));
      }
      _cache[key] = (_now(), out);
      return out;
    } catch (e) {
      AppLog.w('пропуск', 'Miki Miki: $e');
      return kept?.$2;
    }
  }

  /// Shares a segment of an episode the app is sure of (marked by hand, heard by listening): only a person signed into
  /// Miki Miki with sharing on; the same segment already there counts as a confirmation. Never throws
  Future<bool> share(String title, int episode, SkipKind kind, double start, double end, double duration, {String? team}) async {
    if (!shareOn || !_signedIn() || end - start < 1 || duration <= 0) return false;
    try {
      final (status, j) = await _call('POST', 'skips/${Uri.encodeComponent(title)}/$episode', {
        'type': _kind(kind),
        'start': double.parse(start.toStringAsFixed(2)),
        'end': double.parse(end.toStringAsFixed(2)),
        'duration': double.parse(duration.toStringAsFixed(2)),
        if (team != null && team.isNotEmpty) 'team': team,
      }, true);
      final ok = status == 200 || status == 201;
      AppLog.i('пропуск', 'Miki Miki ${ok ? (j['merged'] == true ? 'підтверджено' : 'додано') : 'не прийняла ($status ${j['error'] ?? ''})'}: $title/$episode ${_kind(kind)} ${start.toStringAsFixed(1)}–${end.toStringAsFixed(1)}');
      _cache.removeWhere((k, _) => k.startsWith('$title/$episode/'));
      return ok;
    } catch (e) {
      AppLog.w('пропуск', 'Miki Miki: $e');
      return false;
    }
  }
}

/// The base's title of a store key: `hikka:<slug>` → `mal:<id>` ([mal] — its MAL id), `moon:<id>` as it is
String? mikiTitleOf(String animeKey, int? mal) {
  if (animeKey.startsWith('moon:')) return animeKey;
  return mal != null && mal > 0 ? 'mal:$mal' : null;
}
