/// Skips for site episodes that came without times of their own: AniSkip's times moved onto our video, made exact by
/// what was learned of the dub, and by listening.
///
/// The player tells which episode plays ([SkipService.attach]); the plan for it is in [SkipService.current] and changes
/// when more is learned (listening found the opening, a correction by hand). Where it comes from, in order:
/// 1. the site's own times (Moon) — exact; compared with AniSkip's they teach the dub's start shift;
/// 2. what listening found in this very episode — the opening, the dub's intro, the ending;
/// 3. AniSkip's times moved by the dub's start shift (`SkipProfiles.shiftFor`: listening, the site, a correction);
/// 4. AniSkip's times made safe (`alignSkips`): a button only where every possible shift has the opening.
/// Listening (`_listen`) compares the first minutes of two episodes of the dub, and their last minutes where no base has
/// an ending (near the episode's end): on Wi-Fi, from downloads, or on mobile data when allowed — then only while the
/// player has enough of the video in hand.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../models/source_models.dart';
import '../app_log.dart';
import '../downloads/download_manager.dart';
import '../downloads/download_models.dart';
import '../hikka_api.dart';
import '../network_status.dart';
import '../source_prefs.dart';
import '../source_registry.dart';
import '../storage_service.dart';
import '../stream_resolver.dart';
import '../watch_models.dart';
import 'anime_skip.dart';
import 'aniskip.dart';
import 'miki_skips.dart';
import 'audio_print.dart';
import 'audio_probe.dart';
import 'skip_align.dart';
import 'skip_profiles.dart';

/// The episode the player opened
class SkipRequest {
  final String animeKey;
  final WatchGroup group;
  final int index;
  final String epKey;

  /// AniSkip's episode number (null: our numbering may not match MyAnimeList's — merged parts and the like)
  final int? number;

  /// Seconds
  final double duration;
  final Video video;

  /// The site's own times (Moon); empty when it gave none
  List<TimeStamp> get site => video.timestamps;

  const SkipRequest({
    required this.animeKey,
    required this.group,
    required this.index,
    required this.epKey,
    required this.number,
    required this.duration,
    required this.video,
  });

  String get key => '$animeKey#${group.id}#$epKey';
}

class SkipService {
  static SkipService instance = SkipService();

  final AniSkip _aniskip;
  final AnimeSkip _animeSkip;

  /// Miki Miki's open base: read first, and what is learned here goes to it ([MikiSkips.share])
  final MikiSkips _miki;
  final SkipProfiles _profiles;
  final PcmDecoder _decode;
  final Future<int?> Function(String animeKey) _malId;
  final Future<Video?> Function(String sourceId, SEpisode episode) _videoOf;
  final NetworkStatus Function() _network;
  final bool Function() _listenOn;
  final bool Function() _mobileOn;
  final String? _printsDir;

  /// Listening waits this long after the start (the player buffers first)
  final Duration listenDelay;

  /// How much of an episode's start (and of its end) is listened to (seconds)
  final double listenLength;

  /// The end is listened to this long before the episode ends (seconds): late enough not to spend anything on an episode
  /// left early, early enough to be heard before the ending comes
  final double endLead;

  /// On mobile data listening waits until the player has this much of the video in hand (seconds): its download must
  /// not hold up the episode itself
  final double aheadForMobile;

  /// Fingerprinting and comparing run here (an isolate in the app; at once in tests)
  final Future<R> Function<M, R>(R Function(M) fn, M message) _compute;

  SkipService({
    AniSkip? aniskip,
    AnimeSkip? animeSkip,
    MikiSkips? mikiSkips,
    SkipProfiles? profiles,
    PcmDecoder? decode,
    Future<int?> Function(String animeKey)? malId,
    Future<Video?> Function(String sourceId, SEpisode episode)? videoOf,
    NetworkStatus Function()? network,
    bool Function()? listenOn,
    bool Function()? mobileOn,
    String? printsDir,
    this.listenDelay = const Duration(seconds: 6),
    this.listenLength = 240,
    this.endLead = 480,
    this.aheadForMobile = 30,
    Future<R> Function<M, R>(R Function(M) fn, M message)? run,
  })  : _aniskip = aniskip ?? AniSkip.instance,
        _animeSkip = animeSkip ?? AnimeSkip.instance,
        _miki = mikiSkips ?? MikiSkips.instance,
        _profiles = profiles ?? SkipProfiles.instance,
        _decode = decode ?? AudioProbe.decode,
        _malId = malId ?? _hikkaMalId,
        _videoOf = videoOf ?? _siteVideo,
        _network = network ?? (() => NetworkStatus.instance),
        _listenOn = listenOn ?? StorageService.getListenForSkips,
        _mobileOn = mobileOn ?? StorageService.getListenOnMobile,
        _printsDir = printsDir,
        _compute = run ?? _isolate;

  static Future<R> _isolate<M, R>(R Function(M) fn, M message) => compute(fn, message);

  /// Heard stretches are used a little inside their edges (seconds): a skip lands a moment before the episode goes on
  static const double edgeIn = 0.2;
  static const double edgeOut = 0.4;

  /// Fingerprints kept on disk (60 KB each): the newest
  static const int keepPrints = 200;

  /// The plan of the episode playing now (null: nothing to skip, or nothing yet)
  final ValueNotifier<SkipPlan?> current = ValueNotifier<SkipPlan?>(null);

  SkipRequest? _req;
  Timer? _listenTimer;
  final Set<String> _listening = {};

  /// What of the current episode still waits for its moment: the start (after [listenDelay]) and the end (near the end)
  bool _startDue = false;
  bool _endDue = false;
  bool _delayed = false;

  /// The player's place and how much of the video it has loaded ahead of it ([progress]), seconds
  double _position = 0;
  double _ahead = 0;

  SkipRequest? get request => _req;

  // ── The player's episode ─────────────────────────────────────────────────

  /// The player opened [r]: its plan goes to [current] (the site's times at once; AniSkip's when they come)
  Future<void> attach(SkipRequest r) async {
    _req = r;
    _listenTimer?.cancel();
    _startDue = _endDue = _delayed = false;
    _position = _ahead = 0;
    if (r.site.isNotEmpty) {
      current.value = SkipPlan(key: r.key, stamps: r.site, source: 'сайт');
      unawaited(_learnFromSite(r));
      return;
    }
    current.value = null;
    await refresh();
    if (_req?.key != r.key) return;
    final why = _whyNotListen(r);
    if (why == null) {
      final (start, end) = _parts(r);
      _startDue = start;
      _endDue = end;
      final when = [
        if (_startDue) 'початок ${r.epKey} і сусідньої серії — за ${listenDelay.inSeconds} с',
        if (_endDue) '${_startDue ? 'кінець' : 'кінець ${r.epKey} і сусідньої серії'} — за ${(endLead / 60).round()} хв до кінця',
      ].join(', ');
      final wait = _patient(r) ? ' (мобільний інтернет: коли плеєр матиме ${aheadForMobile.round()} с наперед)' : '';
      AppLog.i('пропуск', 'аналіз звуку: слухатиму $when$wait');
      if (_startDue) {
        _listenTimer = Timer(listenDelay, () {
          _delayed = true;
          _maybeListen();
        });
      }
    } else if (why.isNotEmpty) {
      AppLog.i('пропуск', 'аналіз звуку: $why');
    }
  }

  /// The player left the episode
  void detach() {
    _req = null;
    _listenTimer?.cancel();
    _startDue = _endDue = false;
    current.value = null;
  }

  /// The player's [position] in the episode and how far it has the video loaded ([buffered]), seconds — every few
  /// seconds while it plays: the end is listened to near the end, and on mobile data only while the player is ahead
  void progress(double position, double buffered) {
    _position = position;
    _ahead = buffered - position;
    _maybeListen();
  }

  /// Listening that waits for its moment starts when it comes
  void _maybeListen() {
    final r = _req;
    if (r == null || (!_startDue && !_endDue)) return;
    if (_patient(r) && _ahead < aheadForMobile) return;
    if (_startDue && _delayed) {
      _startDue = false;
      unawaited(_listen(r, start: true, end: false));
    }
    if (_endDue && _position >= r.duration - endLead) {
      _endDue = false;
      unawaited(_listen(r, start: false, end: true));
    }
  }

  /// The last plan written to the log (a plan that did not change is not written again)
  String? _logged;

  /// Plans the current episode again (after something was learned)
  Future<void> refresh() async {
    final r = _req;
    if (r == null || r.site.isNotEmpty) return;
    final (plan, why) = await _plan(r);
    if (_req?.key != r.key) return;
    current.value = plan;
    final line = '${r.group.teamLabel} · ${r.epKey}, відео ${r.duration.round()} с; $why';
    if (line != _logged) AppLog.i('пропуск', _logged = line);
  }

  /// Moves the current episode's AniSkip times by [delta] seconds — for every episode of this dub
  Future<void> shiftBy(double delta) async {
    final r = _req;
    final plan = current.value;
    if (r == null || plan == null || plan.shift == null) return;
    final now = _profiles.userShift(r.animeKey, r.group) ?? plan.shift!.mid;
    _profiles.setUser(r.animeKey, r.group, double.parse((now + delta).toStringAsFixed(2)));
    AppLog.i('пропуск', 'зсув вручну: ${r.group.teamLabel} → ${(now + delta).toStringAsFixed(1)} с');
    await refresh();
  }

  /// The viewer marked where the current episode's opening starts ([position] s): AniSkip's opening moves there, and
  /// every time of this dub with it
  Future<void> openingAt(double position) async {
    final r = _req;
    final base = current.value?.opBase;
    if (r == null || base == null) return;
    _profiles.setUser(r.animeKey, r.group, double.parse((position - base).toStringAsFixed(2)));
    AppLog.i('пропуск', 'початок опенінґу вручну: ${r.group.teamLabel} ${r.epKey} → ${position.toStringAsFixed(1)} с');
    await refresh();
    // The opening as it now stands, marked by a person: for other players too
    final op = current.value?.stamps.where((s) => s.type == ChapterType.opening).firstOrNull;
    if (op != null && op.end - op.start >= 30) unawaited(_share(r, SkipKind.op, position, position + (op.end - op.start)));
  }

  /// Forgets the correction by hand
  Future<void> resetShift() async {
    final r = _req;
    if (r == null) return;
    _profiles.setUser(r.animeKey, r.group, null);
    await refresh();
  }

  // ── Planning ──────────────────────────────────────────────────────────────

  final Map<String, int?> _malIds = {};

  Future<int?> _mal(String animeKey) async {
    if (_malIds.containsKey(animeKey)) return _malIds[animeKey];
    final id = await _malId(animeKey).catchError((_) => null);
    if (id != null && id > 0) _malIds[animeKey] = id;
    return id;
  }

  static Future<int?> _hikkaMalId(String animeKey) => HikkaApi.instance.malIdOf(animeKey);

  /// The times of [r]: AniSkip's, and Anime Skip's where AniSkip has nothing that fits (`withFallback`); null — unknown
  /// numbering, no MAL id, or neither base could be reached with nothing remembered. And what both had, for the log
  Future<(List<AniSkipTime>?, String)> _timesOf(SkipRequest r) async {
    final n = r.number;
    if (n == null) return (null, 'AniSkip: номер серії невідомий');
    final mal = r.animeKey.startsWith('moon:') ? null : await _mal(r.animeKey);
    final title = mikiTitleOf(r.animeKey, mal);
    if (title == null) return (null, 'AniSkip: нема MAL id');
    String said(List<AniSkipTime>? t) => t == null ? 'недоступний' : describeTimes(t, r.duration);
    // Miki Miki's open base first (confirmed by people, other players too), then AniSkip, then Anime Skip
    final (m, a, b) = await (
      _miki.times(title, n, r.duration, team: r.group.teamLabel),
      mal == null ? Future<List<AniSkipTime>?>.value(null) : _aniskip.candidates(mal, n, r.duration),
      mal == null ? Future<List<AniSkipTime>?>.value(null) : _animeSkip.times(mal, n),
    ).wait;
    // The log as before for AniSkip and Anime Skip; Miki Miki's base — only when it answered
    final what = mal == null
        ? 'Miki Miki $title/$n: ${said(m)}'
        : 'AniSkip $mal/$n: ${said(a)}; Anime Skip: ${said(b)}${m == null ? '' : '; Miki Miki: ${said(m)}'}';
    if (m == null && a == null && b == null) return (null, what);
    return (withFallback(m ?? const [], withFallback(a ?? const [], b ?? const [], r.duration), r.duration), what);
  }

  /// What the app is sure of for [r] goes to Miki Miki's open base (by its own number only)
  Future<void> _share(SkipRequest r, SkipKind kind, double start, double end) async {
    final n = r.number;
    if (n == null || r.duration <= 0) return;
    final mal = r.animeKey.startsWith('moon:') ? null : await _mal(r.animeKey);
    final title = mikiTitleOf(r.animeKey, mal);
    if (title == null) return;
    await _miki.share(title, n, kind, start, end, r.duration, team: r.group.teamLabel);
  }

  Future<List<AniSkipTime>?> _times(SkipRequest r) async => (await _timesOf(r)).$1;

  /// The plan for [r] without the site's times: what listening found in this very episode, AniSkip's times moved by
  /// what is known of the dub, the dub's intro
  Future<SkipPlan?> planFor(SkipRequest r) async => (await _plan(r)).$1;

  /// [planFor] and, for the log, what AniSkip had and what came of it
  Future<(SkipPlan?, String)> _plan(SkipRequest r) async {
    final (fetched, asked) = await _timesOf(r);
    final times = fetched ?? const <AniSkipTime>[];
    final heard = _profiles.episode(r.animeKey, r.group, r.epKey);
    var known = _profiles.shiftFor(r.animeKey, r.group);
    final hint = _profiles.teamHint(r.group);
    // A correction by hand outweighs even listening (it may have caught another common stretch: a preview, a recap)
    final byHand = known?.source == 'user';
    final useHeard = heard != null && heard.hasOp && !byHand;
    // The opening heard in this very episode gives its own shift against AniSkip's opening
    if (useHeard) {
      final s = shiftFromOpening(times, r.duration, heard.opStart!, heard.opEnd! - heard.opStart!, expected: hint ?? 0);
      if (s != null) known = StartShift.exact(s.$1, 'audio');
    }
    final aligned = alignSkips(r.key, times, r.duration, known: known, expected: hint);
    final stamps = <TimeStamp>[...?aligned?.stamps];
    final bases = basesOf(times, r.duration);
    var source = aligned == null ? '' : bases;
    // The opening heard in this episode replaces AniSkip's (exact on this very video; a little inside its edges, so a
    // skip never lands in the episode itself)
    if (useHeard) {
      final (os, oe) = (heard.opStart!, heard.opEnd!);
      // A doubtful opening of the base («Заставка») goes too where the heard one covers it: the base was right after all
      stamps.removeWhere((s) => s.type == ChapterType.opening || s.type == ChapterType.mixedOp || (s.type == ChapterType.prologue && s.start < oe && s.end > os));
      stamps.add(TimeStamp(os + edgeIn, oe - edgeOut, 'Опенінґ', ChapterType.opening));
    }
    // The ending heard in this episode's last minutes (listened to only where no base had one)
    final useHeardEd = heard != null && heard.hasEd && !byHand;
    if (useHeardEd) {
      stamps.removeWhere((s) => s.type == ChapterType.ending);
      stamps.add(TimeStamp(heard.edStart! + edgeIn, heard.edEnd! - edgeOut, 'Ендінґ', ChapterType.ending));
    }
    if (useHeard || useHeardEd || (aligned != null && known?.source == 'audio')) {
      source = aligned == null ? 'аналіз звуку' : '$bases + аналіз звуку';
    }
    // The dub's own intro: exact when heard in this episode; from other episodes only as a button
    final intro = heard?.intro ?? _profiles.introFor(r.animeKey, r.group);
    if (intro != null && intro >= 1.5 && intro < r.duration / 4 && !stamps.any((s) => s.start < intro - 0.5)) {
      stamps.add(TimeStamp(0, intro - edgeOut, 'Заставка', ChapterType.other, heard?.intro != null));
    }
    if (stamps.isEmpty) return (null, '$asked → пропусків нема');
    stamps.sort((a, b) => a.start.compareTo(b.start));
    final plan = SkipPlan(key: r.key, stamps: stamps, shift: aligned?.shift, source: source, extra: aligned?.extra, opBase: aligned?.opBase);
    return (plan, '$asked → ${describePlan(plan)}${source.isEmpty ? '' : ' [$source]'}');
  }

  /// The site gave its own times: compared with AniSkip's opening they tell the dub's start shift (for its episodes
  /// that come without times, on other players too)
  Future<void> _learnFromSite(SkipRequest r) async {
    try {
      final siteOp = r.site.where((s) => s.type == ChapterType.opening || s.type == ChapterType.mixedOp).firstOrNull;
      if (siteOp == null) return;
      final times = await _times(r);
      if (times == null || times.isEmpty) return;
      // The same opening (its length), placed where the lengths allow
      final found = shiftFromOpening(times, r.duration, siteOp.start, siteOp.end - siteOp.start, lengthSlack: 4);
      if (found == null) return;
      final (shift, op) = found;
      // The site's times equal AniSkip's although our video is longer: likely copied, not measured
      final bounds = lengthShift(r.duration, op.episodeLength);
      if (shift.abs() < 0.3 && bounds.max - bounds.min > 3) return;
      _profiles.observe(r.animeKey, r.group, shift, 'site');
    } catch (e) {
      AppLog.d('пропуск', 'зсув із таймкодів сайту не визначено: $e');
    }
  }

  // ── Listening ─────────────────────────────────────────────────────────────

  /// Why [r] is not listened to (for the log; empty: nothing to learn, said nowhere); null — it is
  String? _whyNotListen(SkipRequest r) {
    if (!_listenOn()) return 'вимкнено в налаштуваннях';
    final (start, end) = _parts(r);
    if (!start && !end) return '';
    if (_canFetch(r.video.url)) return null;
    final net = _network();
    return net.allows(wifiOnly: false) ? 'лише через Wi-Fi чи для завантажених серій (зараз ${net.type.isEmpty ? 'лімітна мережа' : net.type})' : 'немає інтернету';
  }

  /// What of [r] is still worth listening to: the start (the opening, the dub's intro and shift) and the end (the
  /// ending, where no base has one: theirs are moved onto our video by the shift heard at the start)
  (bool, bool) _parts(SkipRequest r) {
    final heard = _profiles.episode(r.animeKey, r.group, r.epKey);
    final plan = current.value;
    var start = heard?.hasOp != true;
    // A doubtful opening of a base («Заставка», see `doubtfulOpening`) is checked by ear whatever else is known: the
    // episode's real opening may come after it, or there may be none
    final doubtful = plan?.stamps.any((t) => t.type == ChapterType.prologue) == true;
    // No base has the opening (only the ending, say): the start is listened to whatever is known of the times
    final hasOp = plan?.stamps.any((t) => t.type == ChapterType.opening || t.type == ChapterType.mixedOp) == true;
    // A base marked a version of this very length: its times are exact already
    if (!doubtful && hasOp && plan!.exact && plan.shift?.source == 'length') start = false;
    // The dub's shift was already heard (or set by hand), and a base has the opening: nothing more to learn
    final known = _profiles.shiftFor(r.animeKey, r.group);
    if (!doubtful && hasOp && known != null && known.exact && (known.source == 'audio' || known.source == 'user')) start = false;
    final end = heard?.hasEd != true && plan?.stamps.any((t) => t.type == ChapterType.ending) != true;
    return (start, end);
  }

  /// Downloaded files cost nothing; the network — Wi-Fi, or mobile data when the setting allows it
  bool _canFetch(String url) => !url.startsWith('http') || _network().allows(wifiOnly: !_mobileOn());

  /// Listening to [r] costs mobile data now: it waits until the player is ahead
  bool _patient(SkipRequest r) => r.video.url.startsWith('http') && _network().metered;

  static String _hash(String s) {
    var h = 0xcbf29ce484222325;
    for (final c in s.codeUnits) {
      h ^= c;
      h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return h.toUnsigned(64).toRadixString(16);
  }

  String get _dir => _printsDir ?? '${StorageService.appBasePath}${Platform.pathSeparator}skip_prints';

  /// The fingerprint of the episode's first minutes, or of its last ones ([end])
  File _printFile(String animeKey, WatchGroup g, String epKey, {bool end = false}) =>
      File('$_dir${Platform.pathSeparator}${_hash('$animeKey|${g.id}|$epKey${end ? '|end' : ''}')}.bin');

  Future<AudioPrint?> _storedPrint(String animeKey, WatchGroup g, String epKey, {bool end = false}) async {
    try {
      final f = _printFile(animeKey, g, epKey, end: end);
      if (!await f.exists()) return null;
      return AudioPrint.fromBytes(await f.readAsBytes());
    } catch (_) {
      return null;
    }
  }

  Future<AudioPrint?> _printOf(String animeKey, WatchGroup g, String epKey, Video v, {bool end = false}) async {
    final stored = await _storedPrint(animeKey, g, epKey, end: end);
    if (stored != null) return stored;
    if (!_canFetch(v.url)) return null;
    final pcm = await _decode(v.url, headers: v.headers, start: end ? -listenLength : 0, length: listenLength);
    if (pcm == null) return null;
    final print = await _compute(_printOf_, pcm);
    try {
      final f = _printFile(animeKey, g, epKey, end: end);
      await f.parent.create(recursive: true);
      await f.writeAsBytes(print.toBytes());
      await _prune(f.parent);
    } catch (_) {}
    return print;
  }

  /// Keeps the newest [keepPrints] fingerprints
  static Future<void> _prune(Directory dir) async {
    final files = [
      await for (final e in dir.list())
        if (e is File && e.path.endsWith('.bin')) e,
    ];
    if (files.length <= keepPrints) return;
    final dated = [for (final f in files) (f, (await f.stat()).modified)]..sort((a, b) => b.$2.compareTo(a.$2));
    for (final (f, _) in dated.skip(keepPrints)) {
      try {
        await f.delete();
      } catch (_) {}
    }
  }

  static AudioPrint _printOf_(Pcm pcm) => audioPrint(pcm.samples, offset: pcm.start);

  static List<PrintRun> _runsOf(List<AudioPrint> pair) => commonRuns(pair[0], pair[1]);

  /// The episode next to [r] that can be listened to, with the fingerprint of its start or its [end]: one heard already
  /// nearby first, then the next, the previous, the one after next (a downloaded copy before the site); not one of
  /// [skip] (compared already). [videos]: the neighbours' videos found in this listening
  Future<(String, AudioPrint)?> _neighbour(SkipRequest r, {bool end = false, Map<int, Future<Video?>>? videos, Set<String> skip = const {}}) async {
    final g = r.group;
    final keys = episodeKeysOf(g);
    // Already heard ones nearby first: they cost nothing (far ones may have another opening or ending)
    for (var d = 1; d <= 6; d++) {
      for (final i in [r.index + d, r.index - d]) {
        if (i < 0 || i >= keys.length || skip.contains(keys[i])) continue;
        final p = await _storedPrint(r.animeKey, g, keys[i], end: end);
        if (p != null) return (keys[i], p);
      }
    }
    for (final i in [r.index + 1, r.index - 1, r.index + 2]) {
      if (i < 0 || i >= g.episodes.length || i == r.index || skip.contains(keys[i])) continue;
      if (_req?.key != r.key) return null; // another episode opened meanwhile
      try {
        final v = await (videos ?? {}).putIfAbsent(i, () => _videoOf(g.sourceId, g.episodes[i]));
        if (v == null) continue;
        final p = await _printOf(r.animeKey, g, keys[i], v, end: end);
        if (p != null) return (keys[i], p);
      } catch (e) {
        AppLog.d('пропуск', 'сусідня серія для аналізу недоступна: $e');
      }
    }
    return null;
  }

  /// Listens to [r] and another episode of the dub: their first minutes ([start]) — the common opening on each
  /// timeline, the dub's intro, and from them the dub's start shift against AniSkip — and their last minutes ([end]) —
  /// the common ending. [pair]: the other episode's fingerprint of the start or of the end (a download's), else a
  /// neighbour's
  Future<void> _listen(SkipRequest r, {bool start = true, bool end = false, Future<(String, AudioPrint)?> Function(bool end)? pair}) async {
    final key = '${r.key}#${start ? 'start' : ''}${end ? 'end' : ''}';
    if (!_listening.add(key)) return;
    // The player's episode: listening stops when another one opens (a download is listened to to the end)
    bool gone() => pair == null && _req?.key != r.key;
    final videos = <int, Future<Video?>>{};
    Future<(String, AudioPrint)?> other(bool end, Set<String> skip) async {
      if (pair == null) return _neighbour(r, end: end, videos: videos, skip: skip);
      final p = await pair(end);
      return p == null || skip.contains(p.$1) ? null : p;
    }

    try {
      final times = await _times(r) ?? const <AniSkipTime>[];
      if (start) await _listenStart(r, times, other, gone);
      if (end && !gone()) await _listenEnd(r, other, gone);
      if (_req?.key == r.key) await refresh();
    } catch (e) {
      AppLog.w('пропуск', 'аналіз звуку не вдався: $e');
    } finally {
      _listening.remove(key);
    }
  }

  /// How many other episodes the start or the end is compared with at most: a neighbour without the song (the finale
  /// with no opening, an episode with an ending of its own) gives way to the next one
  static const int listenTries = 2;

  Future<void> _listenStart(SkipRequest r, List<AniSkipTime> times, Future<(String, AudioPrint)?> Function(bool end, Set<String> skip) other, bool Function() gone) async {
    final mine = await _printOf(r.animeKey, r.group, r.epKey, r.video);
    if (mine == null || gone()) return;
    final tried = <String>{};
    for (var attempt = 0; attempt < listenTries && !gone(); attempt++) {
      final o2 = await other(false, tried);
      if (o2 == null) {
        if (tried.isEmpty) AppLog.i('пропуск', 'аналіз звуку: немає другої серії для порівняння (${r.group.teamLabel})');
        return;
      }
      tried.add(o2.$1);
      final runs = await _compute(_runsOf, [mine, o2.$2]);
      final hint = _profiles.teamHint(r.group) ?? 0;
      final op = versionsOf(times, const [SkipKind.op, SkipKind.mixedOp], r.duration, expected: hint).firstOrNull;
      // A doubtful opening's length is no hint: it would turn the real, longer opening down
      final heard = listenRuns(runs, opLength: op == null || doubtfulOpening(op) ? null : op.length);
      AppLog.i('пропуск', 'аналіз звуку ${r.group.teamLabel} ${r.epKey}↔${o2.$1}: заставка ${heard.intro?.toStringAsFixed(1) ?? '—'} с, опенінґ ${heard.opening ?? '—'}');
      if (heard.opening == null && heard.intro == null) continue;
      final o = heard.opening;
      _profiles.saveEpisode(r.animeKey, r.group, r.epKey, EpisodeListen(opStart: o?.aStart, opEnd: o?.aEnd, intro: heard.intro));
      _profiles.saveEpisode(r.animeKey, r.group, o2.$1, EpisodeListen(opStart: o?.bStart, opEnd: o?.bEnd, intro: heard.intro));
      if (heard.intro != null) _profiles.setIntro(r.animeKey, r.group, heard.intro!);
      if (o == null) continue;
      unawaited(_share(r, SkipKind.op, o.aStart, o.aEnd));
      final shift = shiftFromOpening(times, r.duration, o.aStart, o.length, expected: hint);
      if (shift != null) _profiles.observe(r.animeKey, r.group, shift.$1, 'audio');
      return;
    }
  }

  /// The last minutes of [r] and of another episode: the ending they share (an episode with an ending of its own —
  /// another song, the opening's song at the end of the finale — has none in common with any, and no skip)
  Future<void> _listenEnd(SkipRequest r, Future<(String, AudioPrint)?> Function(bool end, Set<String> skip) other, bool Function() gone) async {
    final mine = await _printOf(r.animeKey, r.group, r.epKey, r.video, end: true);
    if (mine == null || gone()) return;
    final tried = <String>{};
    for (var attempt = 0; attempt < listenTries && !gone(); attempt++) {
      final o2 = await other(true, tried);
      if (o2 == null) {
        if (tried.isEmpty) AppLog.i('пропуск', 'аналіз звуку: немає другої серії для порівняння кінця (${r.group.teamLabel})');
        return;
      }
      tried.add(o2.$1);
      final ed = listenEnding(await _compute(_runsOf, [mine, o2.$2]));
      AppLog.i('пропуск', 'аналіз звуку ${r.group.teamLabel} ${r.epKey}↔${o2.$1}, кінець: ендінґ ${ed ?? '—'}');
      if (ed == null) continue;
      _profiles.saveEpisode(r.animeKey, r.group, r.epKey, EpisodeListen(edStart: ed.aStart, edEnd: ed.aEnd));
      unawaited(_share(r, SkipKind.ed, ed.aStart, ed.aEnd));
      _profiles.saveEpisode(r.animeKey, r.group, o2.$1, EpisodeListen(edStart: ed.bStart, edEnd: ed.bEnd));
      return;
    }
  }

  /// A download finished: AniSkip's times for it are fetched now (they are kept for watching offline), and with another
  /// downloaded episode of the dub ([dub]) both are listened to at once, the start and the end (local files cost nothing)
  Future<void> onDownloaded(DownloadItem item, {required Iterable<DownloadItem> dub, required Video? Function(DownloadItem) videoOf}) async {
    try {
      if (item.timestamps.isNotEmpty) return; // the site's own times came with it
      final v = videoOf(item);
      if (v == null) return;
      final n = item.episode.number;
      final number = n != null && n >= 1 && n == n.roundToDouble() && item.episode.season == null ? n.toInt() : null;
      // Only the dub's name and id matter here (what was learned is kept by them)
      final g = WatchGroup(id: item.groupId, sourceId: item.sourceId, label: item.groupLabel, isSub: item.isSub, episodes: const []);
      final r = SkipRequest(animeKey: item.animeKey, group: g, index: -1, epKey: item.epKey, number: number, duration: item.duration, video: v);
      final times = await _times(r) ?? const <AniSkipTime>[];
      if (!_listenOn()) return;
      // The start until its opening is heard; the end until its ending is, where no base has one
      final heard = _profiles.episode(item.animeKey, g, item.epKey);
      final start = heard?.hasOp != true;
      final end = heard?.hasEd != true && versionsOf(times, const [SkipKind.ed, SkipKind.mixedEd], r.duration).isEmpty;
      if (!start && !end) return;
      // The nearest other downloaded episode of the dub
      final others = [for (final o in dub) if (o.id != item.id && o.epKey != item.epKey && o.timestamps.isEmpty) o]
        ..sort((a, b) => (a.order - item.order).abs().compareTo((b.order - item.order).abs()));
      for (final o in others) {
        final ov = videoOf(o);
        if (ov == null) continue;
        await _listen(r, start: start, end: end, pair: (atEnd) async {
          final p = await _printOf(o.animeKey, g, o.epKey, ov, end: atEnd);
          return p == null ? null : (o.epKey, p);
        });
        return;
      }
    } catch (e) {
      AppLog.w('пропуск', 'завантажену серію не розібрано: $e');
    }
  }

  /// The real way to another episode's video: the downloaded copy, else the site (its lowest quality is enough)
  static Future<Video?> _siteVideo(String sourceId, SEpisode e) async {
    final dm = DownloadManager.instance;
    final local = dm.playable(sourceId, e);
    if (local != null) return dm.localVideo(local);
    final source = SourceRegistry.instance.byId(sourceId);
    if (source == null) return null;
    final res = await StreamResolver(maxHeight: () => 480, preferredHoster: () => SourcePrefs.instance.hoster).resolve(source, e);
    return res.video;
  }
}
