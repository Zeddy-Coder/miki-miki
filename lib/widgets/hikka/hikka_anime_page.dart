import 'dart:math' as math;
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../models/hikka_models.dart';
import '../../services/app_log.dart';
import '../../services/hikka_api.dart';
import '../../services/hikka_franchise.dart';
import '../../services/hikka_nav.dart';
import '../../services/hikka_prefs.dart';
import '../../services/songs/song_service.dart';
import '../../services/songs/theme_songs.dart';
import '../../services/ui_theme_service.dart';
import '../app_animation_kit.dart';
import '../app_ui_kit.dart';
import '../design_kit.dart' show AppLineRow;
import '../settings_kit.dart';
import '../song_card.dart' show MusicAppBadge;
import 'hikka_banner.dart';
import 'hikka_cards.dart';
import 'hikka_common.dart';
import 'hikka_markdown_view.dart';
import 'hikka_my_list_bar.dart';
import 'hikka_page_kit.dart';
import 'hikka_shelf.dart';
import 'hikka_watch_dialogs.dart';
import 'hikka_watch_section.dart';
import '../miki/miki_comments_ui.dart';
import '../../services/miki_comments.dart';
import '../app_hover.dart';

/// Anime page: the header (from the list data, immediately), description, information, characters, franchise,
/// recommendations, authors, links, videos and music. Full data loads separately.
class HikkaAnimePage extends StatefulWidget {
  final HikkaRoute route;
  final double scale;
  final double bottomInset;

  const HikkaAnimePage({super.key, required this.route, required this.scale, this.bottomInset = 0});

  @override
  State<HikkaAnimePage> createState() => _HikkaAnimePageState();
}

class _HikkaAnimePageState extends State<HikkaAnimePage> {
  late final ScrollController _scroll = AppSmoothScrollController(initialScrollOffset: widget.route.scroll);
  HikkaAnime? _full;
  Object? _error;
  int _generation = 0;

  HikkaRoute get _route => widget.route;
  HikkaAnime? get _seed => _route.seed is HikkaAnime ? _route.seed as HikkaAnime : null;

  bool get _revealed => _route.memo['revealed'] == true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_saveScroll);
    final cached = _route.memo['anime'];
    if (cached is HikkaAnime) {
      _full = cached;
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_saveScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _saveScroll() {
    if (_scroll.hasClients) _route.scroll = _scroll.offset;
  }

  void _load() {
    final gen = ++_generation;
    HikkaApi.instance.anime(_route.slug).then<void>((a) {
      if (!mounted || gen != _generation) return;
      _route.memo['anime'] = a;
      setState(() {
        _full = a;
        _error = null;
      });
    }, onError: (Object e) {
      if (!mounted || gen != _generation) return;
      setState(() => _error = e);
    });
  }

  void _retry() {
    setState(() => _error = null);
    _load();
  }

  void _toggle(String key) => setState(() => _route.memo[key] = _route.memo[key] != true);

  /// Two columns (PC, a phone on its side) or the phone's single column: decided by the page width on each build
  bool _wideLayout = false;

  // ── Header ──────────────────────────────────────────────────────────────────

  double get _scale => widget.scale;

  Widget _poster(HikkaAnime a) => HikkaPoster(url: a.image, malId: a.malId, scale: _scale, radius: 12, icon: Symbols.movie_rounded);

  Widget _titleBlock(HikkaAnime a, {required bool wide, bool compact = false}) {
    final scale = _scale;
    final lang = HikkaPrefs.instance.titleLang;
    final prefs = HikkaPrefs.instance;
    final second = prefs.showSecondary ? a.secondaryTitle(lang, prefs.secondaryLang) : null;
    final meta = [a.typeLabel, a.seasonLabel, a.episodesLabel].where((s) => s.isNotEmpty).join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(a.title(lang), style: hikkaStyle((wide ? 24 : (compact ? 22 : 19)) * scale, weight: FontWeight.bold, height: 1.2)),
        if (second != null)
          Padding(
            padding: EdgeInsets.only(top: 6 * scale),
            child: Text(second, maxLines: 2, overflow: TextOverflow.ellipsis, style: hikkaStyle(12.5 * scale, color: uiTheme.textMuted, height: 1.35)),
          ),
        if (compact && a.isAdult) ...[SizedBox(height: 8 * scale), HikkaPill(text: '18+', scale: scale * 1.1, background: const Color(0xE6C62828))],
        if (!compact) SizedBox(height: 10 * scale),
        if (!compact) Wrap(
          spacing: 8 * scale,
          runSpacing: 6 * scale,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (a.statusLabel.isNotEmpty) HikkaChip(label: a.statusLabel, scale: scale, highlight: a.isOngoing),
            if (a.isAdult) HikkaPill(text: '18+', scale: scale * 1.1, background: const Color(0xE6C62828)),
            if (meta.isNotEmpty) Text(meta, style: hikkaStyle(12.5 * scale, color: uiTheme.textMuted)),
          ],
        ),
      ],
    );
  }

  Widget _genres(HikkaAnime a) {
    final adult = HikkaPrefs.instance.allowAdult;
    final genres = a.genres.where((g) => adult || !g.isExplicit).toList();
    if (genres.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(bottom: 14 * _scale),
      child: Wrap(
        spacing: 8 * _scale,
        runSpacing: 8 * _scale,
        children: [
          for (final g in genres)
            HikkaChip(
              label: g.name,
              scale: _scale,
              // MoonAnime's genres are not Hikka's: no catalog behind them
              onTap: a.isMoon ? null : () => HikkaNav.instance.openCatalog(HikkaSearchFilters(genres: {g.slug})),
            ),
        ],
      ),
    );
  }

  Widget _scoreTile(String label, double score, int votes) {
    final scale = _scale;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(Symbols.star_rounded, color: const Color(0xFFFFC23D), size: 18 * scale, fill: 1),
        SizedBox(width: 4 * scale),
        Text(score.toStringAsFixed(2), style: hikkaStyle(14 * scale, weight: FontWeight.bold)),
        SizedBox(width: 6 * scale),
        Text('$label · ${HikkaText.count(votes)}', style: hikkaStyle(11 * scale, color: uiTheme.textDarkMuted)),
      ],
    );
  }

  Widget _scores(HikkaAnime a) {
    final tiles = <Widget>[
      if (a.hasScore) _scoreTile('MAL', a.score, a.scoredBy),
      if (a.nativeScore > 0 && a.nativeScoredBy > 0) _scoreTile('Hikka', a.nativeScore, a.nativeScoredBy),
    ];
    if (tiles.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(bottom: 12 * _scale),
      child: Wrap(spacing: 18 * _scale, runSpacing: 6 * _scale, children: tiles),
    );
  }

  /// Phone description: a heading and [HikkaSynopsis] (four lines fading out, «Читати далі ⌄»); the opened state lives
  /// in the route, so coming back shows the same view
  Widget _phoneSynopsis(HikkaAnime a) {
    final scale = _scale;
    final text = a.synopsis;
    return Padding(
      padding: EdgeInsets.only(top: 13 * scale),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Опис', style: hikkaStyle(15 * scale, weight: FontWeight.bold)),
          SizedBox(height: 6 * scale),
          if (text == null)
            Text('Опису поки немає.', style: hikkaStyle(13 * scale, color: uiTheme.textMuted, height: 1.5))
          else
            HikkaSynopsis(
              source: text,
              scale: scale,
              open: _route.memo['synopsis'] == true,
              onOpen: (v) => _route.memo['synopsis'] = v,
            ),
          if (text != null && a.synopsisUa == null)
            Padding(
              padding: EdgeInsets.only(top: 6 * scale),
              child: Text('Опис англійською: українського поки немає.', style: hikkaStyle(11.5 * scale, color: uiTheme.textDarkMuted)),
            ),
        ],
      ),
    );
  }

  Widget _synopsis(HikkaAnime a) {
    final scale = _scale;
    final text = a.synopsis;
    // As wide as the "Дивитись" block above it: across a whole wide window a line ran to some two hundred letters
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: hikkaReadableWidth(scale)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Опис', style: hikkaStyle(13.5 * scale, weight: FontWeight.bold)),
          SizedBox(height: 8 * scale),
          if (text == null)
            Text('Опису поки немає.', style: hikkaStyle(13 * scale, color: uiTheme.textMuted))
          else ...[
            HikkaSynopsis(
              source: text,
              scale: scale,
              fontSize: 13.5,
              lines: 5,
              open: _route.memo['synopsis'] == true,
              onOpen: (v) => _route.memo['synopsis'] = v,
            ),
            if (a.synopsisUa == null)
              Padding(
                padding: EdgeInsets.only(top: 6 * scale),
                child: Text('Опис англійською: українського поки немає.', style: hikkaStyle(11.5 * scale, color: uiTheme.textDarkMuted)),
              ),
          ],
        ],
      ),
    );
  }

  String _scoreLine(double score, int votes) =>
      '${score.toStringAsFixed(2)} · ${HikkaText.count(votes)} ${HikkaText.plural(votes, 'оцінка', 'оцінки', 'оцінок')}';

  List<List<(String, String)>> _infoGroups(HikkaAnime a, {bool scores = false}) => [
        if (scores && (a.hasScore || (a.nativeScore > 0 && a.nativeScoredBy > 0)))
          [
            if (a.hasScore) ('Оцінка MAL', _scoreLine(a.score, a.scoredBy)),
            if (a.nativeScore > 0 && a.nativeScoredBy > 0) ('Оцінка Hikka', _scoreLine(a.nativeScore, a.nativeScoredBy)),
          ],
        [('Тип', a.typeLabel), ('Статус', a.statusLabel), ('Сезон', a.seasonLabel)],
        [('Серії', a.episodesLabel), ('Тривалість', a.durationLabel)],
        [
          ('Рейтинг', a.rating == null ? '' : HikkaText.rating(a.rating!)),
          (a.studios.length > 1 ? 'Студії' : 'Студія', a.studios.map((s) => s.name).join(', ')),
        ],
      ];

  Widget _info(HikkaAnime a, {bool scores = false}) => HikkaInfoTable(
        scale: _scale,
        groups: _infoGroups(a, scores: scores),
        pills: const {'Статус'},
        logos: {
          (a.studios.length > 1 ? 'Студії' : 'Студія'): [
            for (final c in a.studios)
              if (c.image != null)
                (c.image!, () => HikkaNav.instance.openCatalog(HikkaSearchFilters(studios: {c.slug}, studioNames: {c.slug: c.name}))),
          ],
        },
        icons: const {
          'Оцінка MAL': Symbols.star_rounded,
          'Оцінка Hikka': Symbols.star_rounded,
          'Тип': Symbols.play_arrow_rounded,
          'Статус': Symbols.donut_large_rounded,
          'Сезон': Symbols.calendar_month_rounded,
          'Серії': Symbols.tag_rounded,
          'Тривалість': Symbols.schedule_rounded,
          'Рейтинг': Symbols.shield_rounded,
          'Студія': Symbols.apartment_rounded,
          'Студії': Symbols.apartment_rounded,
        },
      );

  /// The "Опис" block; until full data arrives, an indicator or an error
  List<Widget> _details({required bool wide}) {
    final scale = _scale;
    final a = _full;
    if (a == null) {
      return [
        _error != null
            ? HikkaErrorView(scale: scale, error: _error!, onRetry: _retry)
            : HikkaLoading(scale: scale, height: 140),
      ];
    }
    return [wide ? _synopsis(a) : _phoneSynopsis(a)];
  }

  Widget _gate(HikkaAnime a) {
    final scale = _scale;
    return AppCard(
      scale: scale,
      radius: 12,
      padding: EdgeInsets.all(18 * scale),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Symbols.lock_rounded, color: uiTheme.textMuted, size: 22 * scale, weight: 300),
              SizedBox(width: 10 * scale),
              Expanded(child: Text('Контент 18+ прихований', style: hikkaStyle(14 * scale, weight: FontWeight.bold))),
            ],
          ),
          SizedBox(height: 8 * scale),
          Text(
            'Це аніме позначене як 18+. Показ такого контенту вимкнено в налаштуваннях каталогу.',
            style: hikkaStyle(12.5 * scale, color: uiTheme.textMuted, height: 1.4),
          ),
          SizedBox(height: 14 * scale),
          AppSecondaryButton(
            scale: scale,
            expand: false,
            icon: Symbols.visibility_rounded,
            label: 'Показати цю сторінку',
            onTap: () => _toggle('revealed'),
          ),
        ],
      ),
    );
  }

  /// The "Мій список" bookmark button on the banner (status, episodes, score, favorite in its menu)
  Widget _myList(HikkaAnime a) => a.isMoon ? const SizedBox.shrink() : HikkaMyListBar(key: ValueKey('mylist-${a.slug}'), anime: a, scale: _scale);

  /// "Дивитись" right under the header (the page sets the margins itself, so 0 here); on a phone the description follows
  /// it closely, as in the design
  Widget _watch({required bool wide}) {
    final f = _full;
    if (f == null) return const SizedBox.shrink();
    return HikkaWatchSection(key: ValueKey('watch-${_route.id}'), anime: f, route: _route, scale: _scale, pad: 0, bottom: wide ? 22 : 0);
  }

  /// Extra room at the top when the banner goes under the status bar: the bar itself and the row for the "Back" button
  double get _upper => HikkaNav.immersive(widget.route) ? MediaQuery.paddingOf(context).top + 48 * _scale : 0;

  Widget _top(HikkaAnime a, {required bool wide, required bool gated}) {
    final scale = _scale;
    final up = _upper;
    if (gated) {
      return Padding(
        padding: EdgeInsets.only(top: up),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(a.title(HikkaPrefs.instance.titleLang), style: hikkaStyle((wide ? 24 : 19) * scale, weight: FontWeight.bold, height: 1.2)),
          SizedBox(height: 16 * scale),
          _gate(a),
        ],
        ),
      );
    }
    final posterW = hikkaHeaderPosterWidth(scale, wide: wide);
    final shown = _full ?? a;
    final pad = HikkaLayout.sidePad(context, scale);
    if (wide) {
      // The banner only under the poster and title (down to the scores row), not under the whole header: to the screen edges and a bit higher, under the bar
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: -pad,
            right: -pad,
            top: -(4 * scale + 6 * scale),
            height: posterW / 0.7 + 16 * scale - 4 * scale + up + 6 * scale + 4 * scale,
            child: HikkaTitleBackdrop(anime: shown),
          ),
          Padding(
            padding: EdgeInsets.only(top: up),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: posterW,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _poster(shown),
                      if (_full != null) ...[SizedBox(height: 16 * scale), _info(_full!)],
                    ],
                  ),
                ),
                SizedBox(width: 28 * scale),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _titleBlock(shown, wide: true),
                      SizedBox(height: 14 * scale),
                      _scores(shown),
                      _watch(wide: true),
                      _genres(shown),
                      ..._details(wide: true),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // The "Мій список" bookmark in the top right corner of the banner (level with the floating "Назад" on a phone)
          _bookmark(shown, pad),
        ],
      );
    }
    return _phoneTop(shown, pad);
  }

  /// The poster's width on a phone, of the screen's
  static const double phonePosterShare = 0.34;

  /// The phone banner's proportions once its picture is decoded: kept with the route, so coming back to the page does
  /// not move the header again
  double? get _bannerAspect => _route.memo['bannerAspect'] as double?;

  void _onBannerAspect(double aspect) {
    if (!mounted || _route.memo['bannerAspect'] == aspect) return;
    setState(() => _route.memo['bannerAspect'] = aspect);
  }

  /// Phone: the banner whole under the status bar, across the screen at its own proportions, its blurred continuation
  /// below it ([HikkaTitleBackdrop.whole]); the poster on its lower edge (never higher than just under the bar), "Назад"
  /// and the list bookmark on its corners; under it the title, the second title, genres, the main button with its
  /// one-line summary and the description. Everything on the banner is measured from the top of the screen. Until the
  /// picture is decoded the poster stands just under the bar; then the header slides to the picture's proportions
  Widget _phoneTop(HikkaAnime shown, double pad) {
    final scale = _scale;
    final status = HikkaNav.immersive(widget.route) ? MediaQuery.paddingOf(context).top : 0.0;
    final origin = _origin;
    final lang = HikkaPrefs.instance.titleLang;
    final prefs = HikkaPrefs.instance;
    final second = prefs.showSecondary ? shown.secondaryTitle(lang, prefs.secondaryLang) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(builder: (context, box) {
          // The banner goes to the screen's edges
          final width = box.maxWidth + 2 * pad;
          // A third of the screen (176 dp on a 520 dp phone), at least the old 128: a big poster on the banner's edge
          // hides the seam of its blurred continuation
          final posterW = (width * phonePosterShare).clamp(128 * scale, 200 * scale).toDouble();
          final posterH = posterW * 180 / 128;
          final aspect = _bannerAspect;
          final picture = aspect == null ? 0.0 : width / aspect;
          final posterTop = math.max(status + 24 * scale, picture - posterH * 0.55);
          // The continuation sinks into the page by the poster's lower edge
          final bannerBottom = math.max(status + 120 * scale, posterTop + posterH);
          return Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedPositioned(
                duration: AppAnim.slow,
                curve: AppAnim.easeOut,
                left: -pad,
                right: -pad,
                top: -origin,
                height: bannerBottom,
                child: HikkaTitleBackdrop(anime: shown, whole: true, veil: status, onAspect: _onBannerAspect),
              ),
              AnimatedPadding(
                duration: AppAnim.slow,
                curve: AppAnim.easeOut,
                padding: EdgeInsets.only(top: math.max(0.0, posterTop - origin)),
                child: Center(
                  child: SizedBox(
                    width: posterW,
                    child: HikkaPoster(url: shown.image, malId: shown.malId, scale: scale, radius: 16, aspect: 128 / 180, icon: Symbols.movie_rounded),
                  ),
                ),
              ),
              _bookmark(shown, pad),
            ],
          );
        }),
        SizedBox(height: 14 * scale),
        Text(shown.title(lang), style: hikkaStyle(21 * scale, weight: FontWeight.bold, height: 1.2)),
        if (second != null)
          Padding(
            padding: EdgeInsets.only(top: 2 * scale),
            child: Text(second, maxLines: 2, overflow: TextOverflow.ellipsis, style: hikkaStyle(13 * scale, color: uiTheme.textMuted, height: 1.3)),
          ),
        if (shown.isAdult) ...[SizedBox(height: 8 * scale), HikkaPill(text: '18+', scale: scale * 1.1, background: const Color(0xE6C62828))],
        _phoneGenres(shown),
        SizedBox(height: 16 * scale),
        _watch(wide: false),
        ..._details(wide: false),
      ],
    );
  }

  /// Where the page column starts on the screen: the frame's padding and ours
  double get _origin => 6 * _scale + AppHeaderInset.of(context) + 4 * _scale;

  /// The list bookmark in the banner's top right corner: the same circle as the floating "Назад" opposite, at the same height
  Widget _bookmark(HikkaAnime shown, double pad) => Positioned(
        right: floatingButtonInset(context, _scale) - pad,
        top: math.max(0.0, floatingButtonTop(context, _scale) - _origin),
        child: _myList(shown),
      );

  /// Phone genres: soft plates in one row that scrolls sideways; a tap opens the catalog with the genre
  Widget _phoneGenres(HikkaAnime a) {
    final scale = _scale;
    final adult = HikkaPrefs.instance.allowAdult;
    final genres = a.genres.where((g) => adult || !g.isExplicit).toList();
    if (genres.isEmpty) return const SizedBox.shrink();
    final r = uiTheme.borderRadius(16 * scale);
    return Padding(
      padding: EdgeInsets.only(top: 10 * scale),
      child: SizedBox(
        height: 32 * scale,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          itemCount: genres.length,
          separatorBuilder: (_, __) => SizedBox(width: 8 * scale),
          itemBuilder: (_, i) => Semantics(
            button: true,
            label: genres[i].name,
            child: Material(
              color: uiTheme.bgElevated,
              shape: RoundedRectangleBorder(borderRadius: r),
              child: InkWell(
                borderRadius: r,
                splashColor: Colors.transparent,
                highlightColor: uiTheme.touchHighlight,
                hoverColor: Colors.transparent,
                onTap: a.isMoon ? null : () => HikkaNav.instance.openCatalog(HikkaSearchFilters(genres: {genres[i].slug})),
                child: AppHover(radius: r, child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 13 * scale),
                  child: Center(
                    widthFactor: 1,
                    child: Text(genres[i].name, style: hikkaStyle(12.5 * scale, color: Color.lerp(uiTheme.textMuted, uiTheme.textSecondary, 0.5))),
                  ),
                )),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── Sections under the header ──────────────────────────────────────────────

  /// "Автори": a shelf of portraits, the role above the name
  Widget _staff(HikkaAnime a, double pad) {
    final scale = _scale;
    return HikkaShelfAsync<HikkaStaff>(
      scale: scale,
      pad: pad,
      title: 'Автори',
      titleSize: _headSize,
      calm: !_wideLayout,
      token: _route.id,
      load: () async => (await HikkaApi.instance.animeStaff(a.slug, size: 30)).items,
      onMore: () => HikkaNav.instance.openAnimeStaff(a.slug, seed: a),
      itemBuilder: (context, st) => HikkaPersonCard(person: st.person, scale: scale, caption: st.rolesLabel),
    );
  }

  Widget _links(HikkaAnime a, double pad) {
    final scale = _scale;
    final usable = [for (final l in a.external) if (l.url.isNotEmpty && l.type != 'read') l];
    if (usable.isEmpty) return const SizedBox.shrink();
    // First "Де дивитися", then the rest
    usable.sort((x, y) => (y.isWatch ? 1 : 0).compareTo(x.isWatch ? 1 : 0));
    // The links themselves are built only when the window opens: the page keeps a single button
    return Padding(
      padding: EdgeInsets.fromLTRB(pad, 0, pad, 22 * scale),
      child: Align(
        alignment: Alignment.centerLeft,
        child: AppSecondaryButton(
          scale: scale,
          expand: false,
          icon: Symbols.link_rounded,
          label: 'Посилання · ${usable.length}',
          onTap: () => unawaited(AppDialogs.show<void>(
            context,
            builder: (_) => HikkaLinksDialog(links: usable, scale: scale),
          )),
        ),
      ),
    );
  }

  Widget _videos(HikkaAnime a, double pad) {
    final scale = _scale;
    final videos = [for (final v in a.videos) if (v.url.isNotEmpty) v];
    if (videos.isEmpty) return const SizedBox.shrink();
    return HikkaSection(
      scale: scale,
      pad: pad,
      title: 'Відео',
      titleSize: _headSize,
      child: Wrap(
        spacing: 8 * scale,
        runSpacing: 8 * scale,
        children: [
          for (final v in videos.take(8))
            HikkaChip(
              label: v.title ?? (v.type == 'video_music' ? 'Музичне відео' : 'Трейлер'),
              scale: scale,
              icon: Symbols.smart_display_rounded,
              onTap: () => HikkaNav.instance.openLink(v.url),
            ),
        ],
      ),
    );
  }

  /// "Музика": a shelf of square tiles "Опенінґ 1 / title / performer" with the songs' covers; a tap shows where to
  /// listen to the song
  Widget _ost(HikkaAnime a, double pad) {
    final scale = _scale;
    final items = [...a.ost]..sort((x, y) {
        if (x.isOpening != y.isOpening) return x.isOpening ? -1 : 1;
        return x.index.compareTo(y.index);
      });
    if (items.isEmpty) return const SizedBox.shrink();
    return HikkaShelf(
      scale: scale,
      pad: pad,
      title: 'Музика',
      titleSize: _headSize,
      count: items.length,
      cardWidth: HikkaShelfMetrics.cardWidth(scale),
      cardHeight: HikkaShelfMetrics.cardWidth(scale) + 92 * scale,
      itemBuilder: (context, i) => _OstCard(
        ost: items[i],
        all: a.ost,
        malId: a.malId,
        works: [for (final n in [a.titleNative, a.titleJa, a.titleEn]) if (n != null && n.trim().isNotEmpty) n.trim()],
        scale: scale,
      ),
    );
  }

  /// Section headings: larger on the phone layout, as in its design
  double get _headSize => _wideLayout ? 13.5 : 15;

  /// The phone's "Інформація": what the header there does not show (the scores among it), under "Персонажі"
  Widget _phoneInfo(HikkaAnime a, double pad) {
    final scale = _scale;
    return Padding(
      padding: EdgeInsets.fromLTRB(pad, 0, pad, 22 * scale),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSectionHeader(scale: scale, title: 'Інформація', titleSize: _headSize),
          SizedBox(height: 10 * scale),
          _info(a, scores: true),
        ],
      ),
    );
  }

  List<Widget> _sections(HikkaAnime a, double pad) {
    final scale = _scale;
    final api = HikkaApi.instance;
    final adult = HikkaPrefs.instance.allowAdult;
    final id = _route.id;
    final wide = _wideLayout;
    bool visible(HikkaAnime x) => adult || !x.isAdult;
    // Phone: small portraits with only the name, as in the design
    final castW = 84 * scale;
    final castH = 118 * scale + 5 * scale + 12 * scale * 1.2 + 2;

    // Comments: the route keeps the feed (and whether it is open) while the page is in the stack
    final kept = _route.memo['comments'];
    final comments = kept is TitleComments && kept.anime.slug == a.slug ? kept : TitleComments(a);
    _route.memo['comments'] = comments;
    final commentsTile = HikkaLazy(
      height: 150 * scale,
      builder: (_) => MikiCommentsSection(
        feed: comments,
        scale: scale,
        pad: pad,
        open: _route.memo['commentsOpen'] == true,
        onOpen: (v) => _route.memo['commentsOpen'] = v,
      ),
    );
    // A MoonAnime title: Hikka's characters, staff, franchise and recommendations are not for it
    if (a.isMoon) return [commentsTile];
    return [
      commentsTile,
      HikkaLazy(height: (wide ? HikkaShelfMetrics.height(context, scale) : castH) + 70 * scale, builder: (_) => HikkaShelfAsync<HikkaCharacterRole>(
        scale: scale,
        pad: pad,
        title: 'Персонажі',
        titleSize: _headSize,
        calm: !_wideLayout,
        token: id,
        cardWidth: wide ? null : castW,
        cardHeight: wide ? null : castH,
        gap: wide ? 12 : 10,
        load: () async => (await api.animeCharacters(a.slug, size: 20)).items,
        onMore: () => HikkaNav.instance.openAnimeCharacters(a.slug, seed: a),
        itemBuilder: (context, r) => HikkaCharacterCard(
          character: r.character,
          scale: scale,
          plain: !wide,
          caption: r.main ? 'Головний' : 'Другорядний',
        ),
      )),
      if (!wide) _phoneInfo(a, pad),
      if (a.hasFranchise)
        HikkaLazy(height: HikkaShelfMetrics.height(context, scale) + 70 * scale, builder: (_) => HikkaShelfAsync<FranchiseDirect>(
          scale: scale,
          pad: pad,
          title: 'Франшиза',
          subtitle: 'Пов’язані тайтли',
          titleSize: _headSize,
          calm: !_wideLayout,
          token: id,
          load: () async {
            final model = FranchiseModel.build(await api.franchise(a.slug), a.slug);
            if (model == null) return const [];
            final direct = model.direct.where((d) => visible(d.node.anime)).toList();
            if (direct.isNotEmpty) return direct;
            // There are no direct relations: we show the rest of the franchise in release order
            return [
              for (final n in model.nodes)
                if (n.id != model.current.id && visible(n.anime)) FranchiseDirect(n, model.relationText(n), n.group),
            ];
          },
          onMore: () => HikkaNav.instance.openFranchise(a.slug, seed: a),
          itemBuilder: (context, d) => HikkaAnimeCard(anime: d.node.anime, scale: scale, caption: d.label),
        )),
      HikkaLazy(height: HikkaShelfMetrics.height(context, scale) + 70 * scale, builder: (_) => _staff(a, pad)),
      // Built when near: its tiles look for the songs' covers
      if (a.ost.isNotEmpty)
        HikkaLazy(height: HikkaShelfMetrics.cardWidth(scale) + 92 * scale + 70 * scale, builder: (_) => _ost(a, pad)),
      HikkaLazy(
        height: HikkaShelfMetrics.height(context, scale) + 70 * scale,
        builder: (_) =>
        HikkaShelfAsync<HikkaAnime>(
        scale: scale,
        pad: pad,
        title: 'Рекомендації',
        subtitle: 'Схоже на це аніме',
        titleSize: _headSize,
        calm: !_wideLayout,
        token: id,
        load: () async => (await api.recommendations(a.slug, size: 20, allowAdult: adult)).items,
        itemBuilder: (context, x) => HikkaAnimeCard(anime: x, scale: scale),
      )),
      _links(a, pad),
      _videos(a, pad),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final scale = _scale;
    final a = _full ?? _seed;
    if (a == null) {
      // The page was opened by a link: there is no header data yet
      return _error != null ? HikkaErrorView(scale: scale, error: _error!, onRetry: _retry) : HikkaLoading(scale: scale, height: 320);
    }
    final pad = HikkaLayout.sidePad(context, scale);
    final gated = a.isAdult && !HikkaPrefs.instance.allowAdult && !_revealed;
    final full = _full;

    return LayoutBuilder(
      builder: (context, c) {
        final wide = _wideLayout = math.min(c.maxWidth, HikkaLayout.maxContent(scale)) >= hikkaWideBreakpoint;
        final page = HikkaPageFrame(
          scale: scale,
          controller: _scroll,
          bottomInset: widget.bottomInset,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 4 * scale, pad, (wide || gated ? 22 : 16) * scale),
              child: _top(a, wide: wide, gated: gated),
            ),
            if (!gated && full != null) ..._sections(full, pad),
          ],
        );
        // The phone layout is drawn with the same font as the design (Arial, and Liberation Sans where there is none)
        return wide ? page : SettingsFont(child: page);
      },
    );
  }
}

/// The "Посилання" window: first "Де дивитися", then the rest. The content is built only on opening.
class HikkaLinksDialog extends StatelessWidget {
  final List<HikkaLink> links;
  final double scale;

  const HikkaLinksDialog({super.key, required this.links, required this.scale});

  @override
  Widget build(BuildContext context) {
    return WatchDialogFrame(
      scale: scale,
      title: 'Посилання',
      icon: Symbols.link_rounded,
      body: Wrap(
        spacing: 8 * scale,
        runSpacing: 8 * scale,
        children: [
          for (final l in links)
            HikkaChip(
              label: l.text.isEmpty ? (Uri.tryParse(l.url)?.host ?? l.url) : l.text,
              scale: scale,
              icon: l.isWatch ? Symbols.play_circle_rounded : Symbols.open_in_new_rounded,
              onTap: () => HikkaNav.instance.openLink(l.url),
            ),
        ],
      ),
    );
  }
}

/// An opening or ending tile: the song's cover (when it is found; a note until then), which one it is, the title and
/// the performer. A tap shows where to listen to it ([HikkaSongDialog])
class _OstCard extends StatefulWidget {
  final HikkaOst ost;

  /// The title's songs, its MyAnimeList id and names: what the song is looked up by (`SongService.hikkaSong`, `artOf`)
  final List<HikkaOst> all;
  final int malId;
  final List<String> works;
  final double scale;

  const _OstCard({required this.ost, required this.scale, this.all = const [], this.malId = 0, this.works = const []});

  @override
  State<_OstCard> createState() => _OstCardState();
}

class _OstCardState extends State<_OstCard> {
  /// The song to look for (null: Hikka gives no title)
  ThemeSong? _song;
  SongArt? _art;

  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void didUpdateWidget(_OstCard old) {
    super.didUpdateWidget(old);
    if (old.ost != widget.ost) _find();
  }

  /// The tile shows Hikka's song at once; then the same with what AnimeThemes and MyAnimeList know (Hikka cuts the
  /// artist to the first word), and its cover when it comes (the lookups are remembered on disk, as the player's)
  void _find() {
    final ost = widget.ost;
    _song = songOfHikka(ost);
    _art = null;
    if (_song == null) return;
    unawaited(() async {
      final song = await SongService.instance.hikkaSong(ost, all: widget.all, malId: widget.malId).catchError((Object _) => _song);
      if (!mounted || !identical(widget.ost, ost) || song == null) return;
      setState(() => _song = song);
      final art = await SongService.instance.artOf(song, works: widget.works).catchError((Object _) => null);
      if (mounted && identical(_song, song) && art != null) setState(() => _art = art);
    }());
  }

  String get _kind => '${widget.ost.isOpening ? 'Опенінґ' : 'Ендінґ'}${widget.ost.index > 0 ? ' ${widget.ost.index}' : ''}';

  void _open() {
    final song = _song;
    if (song == null) return;
    unawaited(AppDialogs.show<void>(
      context,
      builder: (_) => HikkaSongDialog(song: song, label: _kind, art: _art, works: widget.works, scale: widget.scale),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final ost = widget.ost;
    final scale = widget.scale;
    final kind = _kind;
    final song = _song;
    final name = song != null
        ? [song.title, if (song.artist.isNotEmpty) song.artist].join(' — ')
        : [if (ost.title != null) ost.title!, if (ost.author != null) ost.author!].join(' — ');
    final r = uiTheme.borderRadius(12 * scale);
    return Semantics(
      button: _song != null,
      label: name.isEmpty ? kind : '$kind. $name',
      excludeSemantics: true,
      child: InkWell(
        onTap: _song == null ? null : _open,
        borderRadius: r,
        splashColor: Colors.transparent,
        highlightColor: uiTheme.touchHighlight,
        hoverColor: Colors.transparent,
        // The cover zooms in and brightens (HikkaPoster), as the other cards' posters
        child: AppHover(
          overlay: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              HikkaPoster(url: _art?.cover, scale: scale, aspect: 1, radius: 12, icon: Symbols.library_music_rounded),
              SizedBox(height: 7 * scale),
              Text(kind, maxLines: 1, overflow: TextOverflow.ellipsis, style: hikkaStyle(11 * scale, color: uiTheme.textMuted, height: 1.25)),
              SizedBox(height: 2 * scale),
              Text(name, maxLines: 3, overflow: TextOverflow.ellipsis, style: hikkaStyle(12.5 * scale, weight: FontWeight.w600, height: 1.25)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A song of the title («Опенінґ 1»): its cover, title and performer, and where to listen to it — Spotify, YouTube Music,
/// Apple Music, YouTube: the song itself where its link is known, else a search there
class HikkaSongDialog extends StatefulWidget {
  final ThemeSong song;

  /// Which one it is, as its tile says
  final String label;
  final SongArt? art;

  /// The title's names (`SongService.artOf`)
  final List<String> works;
  final double scale;

  const HikkaSongDialog({super.key, required this.song, required this.label, required this.scale, this.art, this.works = const []});

  @override
  State<HikkaSongDialog> createState() => _HikkaSongDialogState();
}

class _HikkaSongDialogState extends State<HikkaSongDialog> {
  late SongArt? _art = widget.art;

  @override
  void initState() {
    super.initState();
    // Opened before the tile's cover came: the lookup under way is shared, a finished one is remembered
    if (_art == null) {
      unawaited(SongService.instance.artOf(widget.song, works: widget.works).catchError((Object _) => null).then((art) {
        if (mounted && art != null) setState(() => _art = art);
      }));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.song;
    final scale = widget.scale;
    final art = _art;
    return WatchDialogFrame(
      scale: scale,
      title: widget.label,
      icon: Symbols.library_music_rounded,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(
                width: 84 * scale,
                child: HikkaPoster(url: art?.cover, scale: scale, aspect: 1, radius: 12, icon: Symbols.library_music_rounded),
              ),
              SizedBox(width: 14 * scale),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: hikkaStyle(17 * scale, weight: FontWeight.w700, height: 1.25)),
                    if (s.native != null && s.native != s.title) ...[
                      SizedBox(height: 2 * scale),
                      Text(s.native!, maxLines: 1, overflow: TextOverflow.ellipsis, style: hikkaStyle(13 * scale, color: uiTheme.textMuted, height: 1.3)),
                    ],
                    if (s.artists.isNotEmpty) ...[
                      SizedBox(height: 4 * scale),
                      Text(s.artist, maxLines: 2, overflow: TextOverflow.ellipsis, style: hikkaStyle(14 * scale, color: uiTheme.textSecondary, height: 1.3)),
                    ],
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: 10 * scale),
          for (final l in SongService.linksFor(s, art: art))
            AppLineRow(
              key: ValueKey('song-link-${l.app.name}'),
              scale: scale,
              inset: 0,
              leading: MusicAppBadge(app: l.app, size: 24 * scale),
              title: musicAppName(l.app),
              value: !l.direct ? 'пошук' : (l.app == MusicApp.youtube ? 'кліп' : 'пісня'),
              onTap: () {
                AppLog.i('дія', 'пісня тайтлу: ${musicAppName(l.app)} (${l.direct ? 'посилання' : 'пошук'})');
                unawaited(HikkaNav.instance.openLink(l.url));
              },
            ),
        ],
      ),
    );
  }
}
