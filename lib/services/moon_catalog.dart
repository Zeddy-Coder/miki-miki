// MoonAnime titles that Hikka does not have (no MyAnimeList id: «Аватар: Останній захисник», «Євобуд»…). The list
// and each title with its episodes come from the backend (`moon`: the Premium key stays on the server). In the app such
// a title is a [HikkaAnime] with the slug `moon-<id>`: the anime page, «Дивитись» and the player work with it as
// with any other, and the parts that only Hikka has (lists, characters, franchise…) step aside ([HikkaAnime.isMoon]).

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/hikka_models.dart';
import '../models/source_models.dart';
import 'app_log.dart';
import 'backend_client.dart';
import 'sources/anime_source.dart';
import 'sources/extractors.dart';
import 'sources/source_http.dart';
import 'storage_service.dart';

/// A title of the list (a shelf, a search result)
class MoonExtra {
  final int id;
  final String title;
  final String original;
  final int? year;
  final String poster;
  final int? episodes;
  final int? total;
  final String kind;
  final List<String> genres;
  final String age;

  const MoonExtra({
    required this.id,
    required this.title,
    this.original = '',
    this.year,
    this.poster = '',
    this.episodes,
    this.total,
    this.kind = '',
    this.genres = const [],
    this.age = '',
  });

  String get slug => '$moonSlugPrefix$id';

  factory MoonExtra.fromJson(Map<String, dynamic> j) => MoonExtra(
        id: _int(j['id']) ?? 0,
        title: _str(j['title']),
        original: _str(j['original']),
        year: _int(j['year']),
        poster: _str(j['poster']),
        episodes: _int(j['episodes']),
        total: _int(j['total']),
        kind: _str(j['kind']),
        genres: [for (final g in (j['genres'] is List ? j['genres'] as List : const [])) if (g is String && g.trim().isNotEmpty) g.trim()],
        age: _str(j['age']),
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'original': original,
        'year': year,
        'poster': poster,
        'episodes': episodes,
        'total': total,
        'kind': kind,
        'genres': genres,
        'age': age,
      };

  /// What the shelves and the page show before the title itself comes
  HikkaAnime toAnime({String? description, List<String> synonyms = const [], List<String> studios = const [], bool ongoing = false}) => HikkaAnime(
        slug: slug,
        titleUa: title.isEmpty ? null : title,
        titleEn: original.isEmpty ? null : original,
        mediaType: switch (kind.toLowerCase()) {
          'movie' => 'movie',
          'ova' => 'ova',
          'ona' => 'ona',
          'special' => 'special',
          _ => 'tv',
        },
        status: ongoing ? 'ongoing' : 'finished',
        year: year,
        episodesReleased: episodes,
        episodesTotal: total,
        image: poster.isEmpty ? null : poster,
        translatedUa: true,
        genres: [for (final g in genres) HikkaGenre(slug: g.toLowerCase(), nameUa: g)],
        synopsisUa: description,
        synonyms: synonyms,
        studios: [for (final s in studios) HikkaCompany(slug: s.toLowerCase(), name: s)],
      );

  /// Whether the title answers [query] (its names, case and «ʼ» ignored)
  bool matches(String query) {
    final q = _fold(query);
    if (q.length < 2) return false;
    return _fold(title).contains(q) || _fold(original).contains(q);
  }
}

/// An episode of a dub: opened by its slug through MoonAnime's player
class MoonVideo {
  final String slug;
  final int season;
  final int episode;
  final String studio;
  final bool sub;
  final String? title;

  const MoonVideo({required this.slug, required this.season, required this.episode, required this.studio, this.sub = false, this.title});

  factory MoonVideo.fromJson(Map<String, dynamic> j) => MoonVideo(
        slug: _str(j['slug']),
        season: _int(j['season']) ?? 1,
        episode: _int(j['episode']) ?? 0,
        studio: _str(j['studio']).isEmpty ? 'MoonAnime' : _str(j['studio']),
        sub: j['sub'] == true,
        title: _str(j['title']).isEmpty ? null : _str(j['title']),
      );

  /// The address of MoonAnime's player: [MoonExtractor] takes the stream from it (or by the slug through the Premium API)
  String get playerUrl => 'https://moonanime.art/iframe/$slug/';
}

/// A title with its description and episodes
class MoonTitle {
  final MoonExtra base;
  final String description;
  final List<String> synonyms;
  final List<String> studios;
  final bool ongoing;
  final List<MoonVideo> videos;

  const MoonTitle({required this.base, this.description = '', this.synonyms = const [], this.studios = const [], this.ongoing = false, this.videos = const []});

  factory MoonTitle.fromJson(Map<String, dynamic> j) => MoonTitle(
        base: MoonExtra.fromJson(j),
        description: _str(j['description']),
        synonyms: [for (final s in (j['synonyms'] is List ? j['synonyms'] as List : const [])) if (s is String && s.trim().isNotEmpty) s.trim()],
        studios: [for (final s in (j['studios'] is List ? j['studios'] as List : const [])) if (s is String && s.trim().isNotEmpty) s.trim()],
        ongoing: j['ongoing'] == true,
        videos: [
          for (final v in (j['videos'] is List ? j['videos'] as List : const []))
            if (v is Map && _str(v['slug']).isNotEmpty) MoonVideo.fromJson(Map<String, dynamic>.from(v)),
        ],
      );

  HikkaAnime toAnime() => base.toAnime(description: description.isEmpty ? null : description, synonyms: synonyms, studios: studios, ongoing: ongoing);
}

const String moonSlugPrefix = 'moon-';

/// The MoonAnime id of a `moon-<id>` slug; null for Hikka's
int? moonIdOf(String slug) => slug.startsWith(moonSlugPrefix) ? int.tryParse(slug.substring(moonSlugPrefix.length)) : null;

/// The list of titles and the titles themselves; the list is kept on the device (it shows at once, then refreshes)
class MoonCatalog extends ChangeNotifier {
  static MoonCatalog instance = MoonCatalog();

  /// The backend's `moon` (tests put their own)
  final Future<(int, Map<String, dynamic>)> Function(String action, Map<String, Object?> fields) _call;

  MoonCatalog({Future<(int, Map<String, dynamic>)> Function(String action, Map<String, Object?> fields)? call})
      : _call = call ?? ((a, f) => BackendClient.instance.moon(a, f));

  static const String _section = 'moon_catalog';
  static const Duration _fresh = Duration(hours: 1);
  static const Duration _titleFresh = Duration(minutes: 30);

  List<MoonExtra>? _extras;
  DateTime? _extrasAt;
  Future<List<MoonExtra>>? _loading;
  final Map<int, (DateTime, MoonTitle)> _titles = {};

  /// What is known now (from the device too), without asking
  List<MoonExtra> get cached {
    if (_extras == null) {
      final saved = StorageService.getSection(_section)['extras'];
      if (saved is List) {
        _extras = [for (final x in saved) if (x is Map) MoonExtra.fromJson(Map<String, dynamic>.from(x))];
      }
    }
    return _extras ?? const [];
  }

  /// The titles; asks the server when the list is older than an hour. A failure leaves what was known
  Future<List<MoonExtra>> extras({bool refresh = false}) {
    final at = _extrasAt;
    if (!refresh && at != null && DateTime.now().difference(at) < _fresh) return Future.value(cached);
    return _loading ??= () async {
      try {
        final (status, j) = await _call('extras', const {});
        final items = j['items'];
        if (status == 200 && items is List) {
          _extras = [for (final x in items) if (x is Map) MoonExtra.fromJson(Map<String, dynamic>.from(x))]..removeWhere((x) => x.id <= 0 || x.title.isEmpty);
          _extrasAt = DateTime.now();
          StorageService.saveSection(_section, {'extras': [for (final x in _extras!) x.toJson()]});
          notifyListeners();
        } else {
          AppLog.w('moon', 'список: $status ${j['error'] ?? ''}');
        }
      } catch (e) {
        AppLog.w('moon', 'список: $e');
      } finally {
        _loading = null;
      }
      return cached;
    }();
  }

  /// Titles of the list whose names answer [query]
  List<MoonExtra> search(String query) => [for (final x in cached) if (x.matches(query)) x];

  /// The title with its episodes (kept half an hour)
  Future<MoonTitle> title(int id, {bool refresh = false}) async {
    final kept = _titles[id];
    if (!refresh && kept != null && DateTime.now().difference(kept.$1) < _titleFresh) return kept.$2;
    final (status, j) = await _call('title', {'id': id});
    final t = j['title'];
    if (status == 200 && t is Map) {
      final title = MoonTitle.fromJson(Map<String, dynamic>.from(t));
      _titles[id] = (DateTime.now(), title);
      return title;
    }
    if (kept != null) return kept.$2;
    throw SourceException(status == 404 ? SourceErrorKind.notFound : SourceErrorKind.server, status == 404 ? 'MoonAnime: тайтл не знайдено' : 'MoonAnime зараз не відповідає');
  }

  final Map<int, (DateTime, MoonTitle?)> _byMal = {};

  /// A Hikka title on MoonAnime, by its MyAnimeList id (kept half an hour); null when MoonAnime does not have it or
  /// does not answer: what it adds is extra
  Future<MoonTitle?> byMal(int mal) async {
    final kept = _byMal[mal];
    if (kept != null && DateTime.now().difference(kept.$1) < _titleFresh) return kept.$2;
    try {
      final (status, j) = await _call('mal', {'mal': mal});
      final t = j['title'];
      final title = status == 200 && t is Map ? MoonTitle.fromJson(Map<String, dynamic>.from(t)) : null;
      if (status == 200 || status == 404) _byMal[mal] = (DateTime.now(), title);
      return title ?? kept?.$2;
    } catch (_) {
      return kept?.$2;
    }
  }

  @visibleForTesting
  void reset() {
    _extras = null;
    _extrasAt = null;
    _titles.clear();
    _byMal.clear();
  }
}

/// MoonAnime as a watch source for its own titles (`moon-<id>`): a dub — a studio, an episode — MoonAnime's player.
/// It is not searched for Hikka's titles: those have their sources
class MoonSource extends AnimeSource {
  final SourceHttp http;
  final MoonCatalog Function() catalog;

  MoonSource({SourceHttp? http, MoonCatalog Function()? catalog})
      : http = http ?? SourceHttp(),
        catalog = catalog ?? (() => MoonCatalog.instance);

  static const String sourceId = 'moonanime';

  @override
  String get id => sourceId;
  @override
  String get name => 'MoonAnime';
  @override
  String get lang => 'uk';
  @override
  String get baseUrl => 'https://moonanime.art';
  @override
  bool get supportsLatest => false;
  @override
  String get about => 'Тайтли, яких немає на Hikka';

  @override
  Future<SAnimePage> popular(int page) async => SAnimePage([for (final x in await catalog().extras()) _anime(x)], false);
  @override
  Future<SAnimePage> latest(int page) => popular(page);
  @override
  Future<SAnimePage> search(int page, String query) async => SAnimePage([for (final x in catalog().search(query)) _anime(x)], false);

  SAnime _anime(MoonExtra x) => SAnime(url: '${x.id}', title: x.title, originalTitle: x.original, thumbnailUrl: x.poster, genres: x.genres, year: x.year);

  @override
  Future<SAnime> details(SAnime anime) async {
    final t = await catalog().title(int.parse(anime.url));
    return SAnime(url: anime.url, title: t.base.title, originalTitle: t.base.original, thumbnailUrl: t.base.poster, description: t.description, genres: t.base.genres, year: t.base.year);
  }

  @override
  Future<List<SEpisode>> episodes(SAnime anime) async {
    final t = await catalog().title(int.parse(anime.url));
    final seasons = {for (final v in t.videos) v.season};
    final out = [
      for (final v in t.videos)
        SEpisode(
          url: v.playerUrl,
          name: seasons.length > 1 ? 'Сезон ${v.season} · Серія ${v.episode}' : 'Серія ${v.episode}',
          number: v.episode.toDouble(),
          season: seasons.length > 1 ? v.season : null,
          voice: v.sub ? '${v.studio} (суб.)' : v.studio,
          data: encodeEmbeds([EmbedLink('moon', v.playerUrl)], extra: {if (v.title != null) 't': v.title}),
        ),
    ];
    out.sort((a, b) {
      final s = (a.season ?? 0).compareTo(b.season ?? 0);
      return s != 0 ? s : (a.number ?? 0).compareTo(b.number ?? 0);
    });
    return out;
  }

  @override
  Future<List<Video>> videos(SEpisode episode) => videosOfEpisode(http, episode, referer: '$baseUrl/');

  @override
  Future<List<Hoster>> hosters(SEpisode episode) async => hostersFor(episode);

  @override
  Future<List<Video>> hosterVideos(Hoster hoster) => hosterVideosOf(http, hoster, referer: '$baseUrl/');

  @override
  String animeWebUrl(SAnime anime) => 'https://moonanime.net/title/${anime.url}';
}

String _str(Object? v) => v is String ? v.trim() : '';
int? _int(Object? v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);
String _fold(String s) => s.toLowerCase().replaceAll(RegExp(r"[ʼ'’`\-:.,!?«»\s]+"), ' ').trim();
