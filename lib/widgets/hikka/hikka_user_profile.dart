import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../models/hikka_models.dart';
import '../../models/hikka_profile_models.dart';
import '../../models/miki_profile_models.dart';
import '../../models/hikka_user_models.dart';
import '../../services/hikka_api.dart';
import '../../services/hikka_images.dart';
import '../../services/hikka_lists.dart';
import '../../services/hikka_nav.dart';
import '../miki/miki_presence_ui.dart';
import '../../services/miki_presence.dart';
import '../../services/hikka_prefs.dart';
import '../../services/ui_theme_service.dart';
import '../../utils/platform_info.dart';
import '../app_animation_kit.dart';
import '../app_tones.dart';
import '../app_ui_kit.dart';
import '../design_kit.dart';
import '../line_icons.dart';
import 'hikka_banner.dart' show HikkaExtendedPicture, HikkaTitleBackdrop;
import 'hikka_cards.dart';
import 'hikka_common.dart';
import 'hikka_community_cards.dart';
import 'hikka_my_list_bar.dart' show hikkaStatusColor;
import 'hikka_page_kit.dart';
import 'hikka_shelf.dart';
import '../../utils/app_clock.dart';
import '../app_hover.dart';

/// A Hikka user profile, a showcase: the card ([HikkaProfileCard]: a cover, the avatar, the name and role, followers,
/// the description and links, three numbers and the statuses), "Зараз дивлюсь", favorite anime and characters in a
/// row each, a year of "Активність", articles, collections and "Історія". On a wide window the card stands in a column
/// on the left with [extra] under it and the rest on the right; on a phone everything goes one after another and
/// [extra] closes the page. Returns the page blocks, to be put in [HikkaPageFrame].
///
/// [own] is one's own profile: the statuses and "Усі" lead to the "Списки" tab, and "Зараз дивлюсь" has "+1".
class HikkaUserProfile extends StatefulWidget {
  final String username;
  final HikkaUser? seed;
  final double scale;
  final bool own;

  /// Another value means load everything anew (page refresh)
  final Object? reloadKey;

  /// One's own profile: "Застосунок" and "Акаунт", built for the given row inset
  final List<Widget> Function(double inset)? extra;

  /// A Miki Miki profile: the card shows it (its pictures, about, links, followers — ours, not Hikka's); the rest of
  /// the showcase is [username]'s on Hikka (the linked account), or none when [username] is empty
  final MikiUser? miki;

  /// Under the card's links: «Редагувати профіль», «Стежити»…
  final Widget? action;

  /// In the card's top right corner: one's own profile puts the pencil of editing there
  final Widget? corner;

  const HikkaUserProfile({super.key, required this.username, required this.scale, this.seed, this.own = false, this.reloadKey, this.extra, this.miki, this.action, this.corner});

  /// From this width of the page the card stands in a column of its own on the left
  static double wideWidth(double scale) => 880 * (AppPlatform.isMobile ? 1.0 : scale);

  @override
  State<HikkaUserProfile> createState() => _HikkaUserProfileState();
}

/// Main profile data: the header and counters (loaded together, the rest in separate blocks)
class _Core {
  final HikkaUser user;
  final HikkaFollowStats follow;
  final HikkaWatchStats watch;
  final HikkaUserStats stats;

  const _Core(this.user, this.follow, this.watch, this.stats);
}

class _HikkaUserProfileState extends State<HikkaUserProfile> {
  _Core? _core;
  Object? _error;
  int _generation = 0;

  /// The favorites shelf and "Зараз дивлюсь" load beside the header: the card's cover needs them too
  Future<List<HikkaAnime>>? _favourites;
  Future<HikkaPage<HikkaWatchEntry>>? _watching;

  /// The card's cover for a person without a cover of their own: the first favorite, otherwise the title watched last
  HikkaAnime? _coverAnime;

  HikkaApi get _api => HikkaApi.instance;
  double get _scale => widget.scale;

  /// One's own Miki Miki card: «online» and what plays come from this device's player, not the server (the server
  /// tells others); looked at again every few seconds, so a pause or a new episode shows
  Timer? _ownTick;

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.own && widget.miki != null) {
      _ownTick = Timer.periodic(const Duration(seconds: 5), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _ownTick?.cancel();
    super.dispose();
  }

  /// Presence to draw: one's own — here and now; somebody's — as the server said
  MikiPresence? _presence(MikiUser? miki) {
    if (miki == null) return null;
    if (!widget.own) return miki.presence;
    return MikiPresence(online: true, activity: MikiPresenceService.instance.source?.call());
  }

  @override
  void didUpdateWidget(HikkaUserProfile old) {
    super.didUpdateWidget(old);
    if (old.username != widget.username || old.reloadKey != widget.reloadKey) _load();
  }

  void _load() {
    final gen = ++_generation;
    final name = widget.username;
    if (name.isEmpty) {
      // A Miki Miki profile with no Hikka account: only the card
      _core = null;
      _error = null;
      _favourites = null;
      _watching = null;
      _coverAnime = null;
      return;
    }
    // Without the profile header there is no page; counters are optional, a failure leaves zeros
    Future<T> soft<T>(Future<T> f, T fallback) => f.catchError((Object _) => fallback);
    final adult = HikkaPrefs.instance.allowAdult;
    final favourites = _api.favourites(name, size: 20).then((p) => [for (final a in p.items) if (adult || !a.isAdult) a]);
    final watching = _api.watchList(name, status: HikkaWatchStatus.watching, size: 4);
    _favourites = favourites;
    _watching = watching;
    _coverAnime = null;
    // Both are awaited, so the cover does not change under the eyes when the second answer comes
    Future.wait<Object?>([
      favourites.then<Object?>((v) => v, onError: (Object _) => null),
      watching.then<Object?>((v) => v, onError: (Object _) => null),
    ]).then((r) {
      if (!mounted || gen != _generation) return;
      final favs = r[0] as List<HikkaAnime>?;
      final now = r[1] as HikkaPage<HikkaWatchEntry>?;
      final pick = favs != null && favs.isNotEmpty ? favs.first : now?.items.map((e) => e.anime).whereType<HikkaAnime>().firstOrNull;
      if (pick != null) setState(() => _coverAnime = pick);
    });
    Future.wait<Object>([
      _api.user(name),
      soft(_api.followStats(name), const HikkaFollowStats()),
      soft(_api.watchStats(name), const HikkaWatchStats()),
      soft(_api.userStats(name), const HikkaUserStats()),
    ]).then<void>((r) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _core = _Core(r[0] as HikkaUser, r[1] as HikkaFollowStats, r[2] as HikkaWatchStats, r[3] as HikkaUserStats);
        _error = null;
      });
    }, onError: (Object e) {
      if (!mounted || gen != _generation) return;
      setState(() => _error = e);
    });
  }

  void _retry() => setState(() {
        _error = null;
        _load();
      });

  @override
  Widget build(BuildContext context) {
    final scale = _scale;
    final pad = HikkaLayout.sidePad(context, scale);
    final core = _core;
    final miki = widget.miki;
    final user = miki?.toCardUser() ?? core?.user ?? widget.seed;
    if (user == null) {
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: pad, vertical: 24 * scale),
        child: _error != null ? HikkaErrorView(scale: scale, error: _error!, onRetry: _retry) : HikkaLoading(scale: scale),
      );
    }
    final name = miki != null ? widget.username : (user.username.isNotEmpty ? user.username : widget.username);
    final token = '${widget.reloadKey}';
    final extra = widget.extra;

    Widget card({required bool wide}) => HikkaProfileCard(
          user: user,
          follow: miki != null ? HikkaFollowStats(followers: miki.followers, following: miki.following) : core?.follow,
          watch: core?.watch,
          coverAnime: _coverAnime,
          scale: scale,
          wide: wide,
          handle: miki?.handle,
          sincePrefix: miki != null ? 'У Miki Miki з' : 'На Hikka з',
          onFollowers: miki != null ? () => HikkaNav.instance.openMikiPeople(miki, following: false) : null,
          onFollowing: miki != null ? () => HikkaNav.instance.openMikiPeople(miki, following: true) : null,
          action: widget.action,
          corner: widget.corner,
          coverFill: miki != null,
          ring: mikiRingColor(_presence(miki)),
          onStatus: widget.own ? (s) => HikkaNav.instance.openLists(status: s) : null,
        );

    // What they watch now: its own banner under the card
    final activity = _presence(miki)?.activity;
    final banner = activity == null ? null : MikiPresenceBanner(activity: activity, scale: scale);

    // The showcase after the card; [p] is the side padding of its blocks (none in the right column of a wide window)
    List<Widget> showcase(double p, {required bool wide}) {
      if (name.isEmpty) return const [];
      if (core == null) {
        return [
          if (_error != null)
            Padding(
              padding: EdgeInsets.fromLTRB(p, 4 * scale, p, 16 * scale),
              child: HikkaErrorView(scale: scale, error: _error!, compact: true, onRetry: _retry),
            )
          else
            Padding(padding: EdgeInsets.symmetric(vertical: 24 * scale), child: HikkaLoading(scale: scale)),
        ];
      }
      return [
        _WatchingNow(
          key: ValueKey('watching-$name-$token'),
          load: () => _watching!,
          count: core.watch.of(HikkaWatchStatus.watching),
          scale: scale,
          pad: p,
          own: widget.own,
          columns: wide ? 2 : 1,
        ),
        if (core.stats.favouriteAnime > 0)
          HikkaShelfAsync<HikkaAnime>(
            scale: scale,
            pad: p,
            title: 'Улюблені аніме',
            subtitle: '${HikkaText.count(core.stats.favouriteAnime)} ${HikkaText.plural(core.stats.favouriteAnime, 'тайтл', 'тайтли', 'тайтлів')}',
            token: '$name-$token',
            onMore: widget.own ? () => HikkaNav.instance.openLists(favourites: true) : null,
            load: () => _favourites!,
            itemBuilder: (context, a) => HikkaAnimeCard(anime: a, scale: scale),
          ),
        if (core.stats.favouriteCharacters > 0)
          HikkaShelfAsync<HikkaCharacter>(
            scale: scale,
            pad: p,
            title: 'Улюблені персонажі',
            subtitle: '${HikkaText.count(core.stats.favouriteCharacters)} ${HikkaText.plural(core.stats.favouriteCharacters, 'персонаж', 'персонажі', 'персонажів')}',
            token: '$name-$token',
            load: () async => (await _api.favouriteCharacters(name, size: 20)).items,
            itemBuilder: (context, c) => HikkaCharacterCard(character: c, scale: scale),
          ),
        _ActivityCard(username: name, stats: core.stats, scale: scale, pad: p, token: token),
        _AuthoredList<HikkaArticle>(
          key: ValueKey('articles-$name-$token'),
          scale: scale,
          pad: p,
          title: 'Статті',
          words: const ('стаття', 'статті', 'статей'),
          load: () => _api.articles(author: name, size: 3),
          itemBuilder: (a) => HikkaArticleRow(article: a, scale: scale, pad: p),
        ),
        _AuthoredList<HikkaCollection>(
          key: ValueKey('collections-$name-$token'),
          scale: scale,
          pad: p,
          title: 'Колекції',
          words: const ('колекція', 'колекції', 'колекцій'),
          load: () => _api.collections(author: name, sort: 'new', size: 3, contentType: null, allowAdult: HikkaPrefs.instance.allowAdult),
          itemBuilder: (c) => HikkaCollectionRow(collection: c, scale: scale, pad: p),
        ),
        HikkaSection(
          scale: scale,
          pad: p,
          title: 'Історія',
          titleSize: 15,
          child: HikkaHistoryList(key: ValueKey('history-$name-$token'), username: name, scale: scale),
        ),
      ];
    }

    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < HikkaUserProfile.wideWidth(scale)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(padding: EdgeInsets.fromLTRB(pad, 6 * scale, pad, banner == null ? 22 * scale : 12 * scale), child: card(wide: false)),
              if (banner != null) Padding(padding: EdgeInsets.fromLTRB(pad, 0, pad, 22 * scale), child: banner),
              ...showcase(pad, wide: false),
              if (extra != null) ...extra(pad + 2 * scale),
            ],
          );
        }
        // A wide window: the card (and the app's own rows) in a column on the left, the showcase on the right
        return Padding(
          padding: EdgeInsets.fromLTRB(pad, 6 * scale, pad, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 372 * scale,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    card(wide: true),
                    if (banner != null) Padding(padding: EdgeInsets.only(top: 12 * scale), child: banner),
                    if (extra != null) ...extra(2 * scale),
                  ],
                ),
              ),
              SizedBox(width: 30 * scale),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: showcase(0, wide: true))),
            ],
          ),
        );
      },
    );
  }
}

// ── Card ──────────────────────────────────────────────────────────────────────

/// The profile card: a cover (the person's own from Hikka; without it the banner of [coverAnime], otherwise a soft
/// wash of the accent), the round avatar over its lower edge, the name with the grey role plate, "На Hikka з …" and the
/// followers, the description and links, all centered; under a line three numbers (titles in the lists, watched,
/// watch time) and [HikkaListSummary]. Until [watch] is known the card ends at the links.
/// [onStatus] is a tap on a status (one's own profile opens "Списки" there)
class HikkaProfileCard extends StatelessWidget {
  final HikkaUser user;
  final HikkaFollowStats? follow;
  final HikkaWatchStats? watch;
  final HikkaAnime? coverAnime;
  final double scale;

  /// The card in the left column of a wide window: a taller cover and a bigger avatar
  final bool wide;
  final void Function(HikkaWatchStatus status)? onStatus;

  /// A Miki Miki profile: «@nickname» under the name
  final String? handle;

  /// «На Hikka з» / «У Miki Miki з» + month and year
  final String sincePrefix;

  /// The followers' and following counters open their lists
  final VoidCallback? onFollowers;
  final VoidCallback? onFollowing;

  /// A button under the links (follow)
  final Widget? action;

  /// In the top right corner over the cover (one's own: the pencil of editing)
  final Widget? corner;

  /// A Miki Miki profile: its own banner (4:5) fills the whole card, sinking into the card's colour towards the bottom
  /// so the words over it stay readable; Hikka's 3:1 cover stays a strip at the top
  final bool coverFill;

  /// The avatar's ring (online / watching) and a line under the nickname (what they watch now)
  final Color? ring;
  final Widget? status;

  const HikkaProfileCard({
    super.key,
    required this.user,
    required this.scale,
    this.follow,
    this.watch,
    this.coverAnime,
    this.wide = false,
    this.onStatus,
    this.handle,
    this.sincePrefix = 'На Hikka з',
    this.onFollowers,
    this.onFollowing,
    this.action,
    this.corner,
    this.coverFill = false,
    this.ring,
    this.status,
  });

  /// Hikka's covers are 1500×500, so the cover keeps 3:1 across the card and the whole picture shows. A fixed 112 cut a
  /// phone's cover to about 4.3:1, and a fade over its lower two thirds hid much of the rest. Very wide cards (a narrow
  /// layout on a big window) stop at [maxCover] and crop a little
  static double coverHeight(double width, double scale) =>
      (width.isFinite && width > 0 ? width / 3 : 124 * scale).clamp(96 * scale, maxCover * scale).toDouble();

  static const double maxCover = 220;

  /// The cover's blurred continuation reaches down to this share of the card (at least to the name), its last faint
  /// tint fading out about the middle ([HikkaExtendedPicture.trail]): 55 dp under the picture ended in a step behind the
  /// avatar
  static const double coverReach = 0.62;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) => _card(box.maxWidth));

  Widget _card(double width) {
    final surface = uiTheme.bgSurface;
    final coverHeight = HikkaProfileCard.coverHeight(width, scale);
    // Miki Miki's own banner lies under the avatar too: a big avatar right on it, without a dark rim; Hikka's avatar
    // sits on the strip's edge, in a rim of the card's colour
    final avatar = (coverFill ? (wide ? 124 : 112) : (wide ? 104 : 86)) * scale;
    final ring = coverFill ? 0.0 : 4 * scale;
    final role = user.roleLabel;
    final f = follow;
    final w = watch;
    final since = user.created > 0 ? DateTime.fromMillisecondsSinceEpoch(user.created * 1000) : null;
    final bright = uiTheme.isLight ? uiTheme.textPrimary : const Color(0xFFDDDDDD);
    final grey = hikkaStyle(12.5 * scale, color: uiTheme.textMuted, height: 1.4);
    final about = user.description?.trim() ?? '';

    Widget number(String value, String label) => Expanded(
          child: Column(
            children: [
              Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: hikkaStyle(18 * scale, weight: FontWeight.bold)),
              SizedBox(height: 3 * scale),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: hikkaStyle(11.5 * scale, color: uiTheme.textMuted)),
            ],
          ),
        );

    // Under the cover, down to the name: the avatar sits there, on the cover's continuation
    final below = avatar / 2 + ring + 8 * scale;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: coverHeight + below),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 18 * scale),
          child: Column(
            children: [
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8 * scale,
                runSpacing: 4 * scale,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(user.username, textAlign: TextAlign.center, style: hikkaStyle((wide ? 24 : 22) * scale, weight: FontWeight.bold)),
                  if (role != null && user.role == 'admin')
                    // The administrator: just the shield in the accent, the word in its tooltip
                    Tooltip(
                      message: role,
                      child: Icon(Symbols.shield_person_rounded, key: const ValueKey('profile-role-admin'), size: (wide ? 22 : 20) * scale, fill: 1, color: uiTheme.accentColor),
                    )
                  else if (role != null)
                    Container(
                      height: 22 * scale,
                      padding: EdgeInsets.symmetric(horizontal: 8 * scale),
                      decoration: BoxDecoration(color: AppTones.plate, borderRadius: uiTheme.borderRadius(7 * scale)),
                      child: Center(widthFactor: 1, child: Text(role, style: hikkaStyle(11.5 * scale, color: AppTones.plateText))),
                    ),
                ],
              ),
              if (handle != null) ...[
                SizedBox(height: 2 * scale),
                Text('@$handle', key: const ValueKey('profile-handle'), textAlign: TextAlign.center, style: hikkaStyle(13.5 * scale, color: uiTheme.textMuted)),
              ],
              if (status != null) ...[
                SizedBox(height: 8 * scale),
                status!,
              ],
              if (since != null) ...[
                SizedBox(height: 5 * scale),
                Text('$sincePrefix ${HikkaText.monthsGenitive[since.month - 1]} ${since.year}', textAlign: TextAlign.center, style: grey),
              ],
              if (f != null && (onFollowers != null || onFollowing != null))
                Padding(
                  padding: EdgeInsets.only(top: 2 * scale),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _CountLink(
                        key: const ValueKey('profile-followers'),
                        scale: scale,
                        count: f.followers,
                        words: const ('стежить', 'стежать', 'стежать'),
                        onTap: onFollowers,
                      ),
                      Text(' · ', style: grey),
                      _CountLink(key: const ValueKey('profile-following'), scale: scale, count: f.following, words: const ('відстежує', 'відстежує', 'відстежує'), onTap: onFollowing),
                    ],
                  ),
                )
              else if (f != null)
                Text.rich(
                  TextSpan(
                    style: grey,
                    children: [
                      TextSpan(text: HikkaText.count(f.followers), style: TextStyle(color: bright, fontWeight: FontWeight.bold)),
                      TextSpan(text: ' ${HikkaText.plural(f.followers, 'стежить', 'стежать', 'стежать')} · '),
                      TextSpan(text: HikkaText.count(f.following), style: TextStyle(color: bright, fontWeight: FontWeight.bold)),
                      const TextSpan(text: ' відстежує'),
                    ],
                  ),
                  textAlign: TextAlign.center,
                ),
              if (about.isNotEmpty) ...[
                SizedBox(height: 10 * scale),
                Text(about, textAlign: TextAlign.center, style: hikkaStyle(13.5 * scale, color: uiTheme.textSecondary, height: 1.4)),
              ],
              if (user.links.isNotEmpty) ...[
                SizedBox(height: 12 * scale),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8 * scale,
                  runSpacing: 8 * scale,
                  children: [
                    for (final l in user.links)
                      AppPlate(
                        scale: scale,
                        label: l.label,
                        height: 34,
                        leading: (c) => LineIconView(l.icon == 'telegram' ? LineIcon.send : LineIcon.link, size: 16 * scale, color: c),
                        onTap: () => HikkaNav.instance.openLink(l.url),
                      ),
                  ],
                ),
              ],
              if (action != null) ...[
                SizedBox(height: 14 * scale),
                action!,
              ],
            ],
          ),
        ),
        if (w == null)
          SizedBox(height: 18 * scale)
        else ...[
          Padding(
            padding: EdgeInsets.fromLTRB(12 * scale, 18 * scale, 12 * scale, 0),
            child: DecoratedBox(
              decoration: BoxDecoration(border: Border(top: BorderSide(color: AppTones.track))),
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 14 * scale),
                child: Row(
                  children: [
                    number(HikkaText.count(w.total), 'у списку'),
                    number(HikkaText.count(w.of(HikkaWatchStatus.completed)), 'переглянуто'),
                    number(HikkaProfileText.watchTimeShort(w.duration), 'у перегляді'),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(14 * scale, 0, 14 * scale, 14 * scale),
            child: HikkaListSummary(stats: w, scale: scale, onStatus: onStatus),
          ),
        ],
      ],
    );
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(borderRadius: uiTheme.borderRadius(18 * scale), border: Border.all(color: uiTheme.borderSubtle)),
      child: ClipRRect(
        borderRadius: uiTheme.borderRadius(18 * scale),
        child: ColoredBox(
          color: surface,
          child: Stack(
            children: [
              if (coverFill && (user.cover ?? '').isNotEmpty)
                Positioned.fill(
                  child: LayoutBuilder(builder: (context, box) {
                    // Clear over the avatar, then sinking: the name and the numbers sit on the card's colour
                    final h = box.maxHeight <= 0 ? 1.0 : box.maxHeight;
                    final clear = (coverHeight / h).clamp(0.0, 0.6);
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        HikkaPoster(key: const ValueKey('profile-cover-fill'), url: user.cover, scale: scale, aspect: 4 / 5, radius: 0, border: false, icon: Symbols.image_rounded, alignment: Alignment.topCenter),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [surface.withValues(alpha: 0), surface.withValues(alpha: 0.55), surface.withValues(alpha: 0.86), surface.withValues(alpha: 0.95)],
                              stops: [clear * 0.55, clear + 0.08, math.min(clear + 0.36, 0.9), 1],
                            ),
                          ),
                        ),
                      ],
                    );
                  }),
                )
              else
              Positioned.fill(
                child: LayoutBuilder(builder: (context, box) {
                  final reach = math.max(coverHeight + below, box.maxHeight * HikkaProfileCard.coverReach);
                  return Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: double.infinity,
                      height: reach,
                      child: _ProfileCover(url: user.cover, anime: coverAnime, fadeTo: surface, picture: coverHeight),
                    ),
                  );
                }),
              ),
              content,
              Positioned(
                top: coverHeight - avatar / 2 - ring,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: EdgeInsets.all(ring),
                    decoration: ring > 0 ? BoxDecoration(color: surface, shape: BoxShape.circle) : null,
                    child: HikkaProfileAvatar(name: user.username, avatar: user.avatar, size: avatar, scale: scale, ring: this.ring, gap: !coverFill),
                  ),
                ),
              ),
              if (corner != null) Positioned(top: 6 * scale, right: 6 * scale, child: corner!),
            ],
          ),
        ),
      ),
    );
  }
}

/// «12 стежать» as a link: the number bright, the word grey; a tap opens the list
class _CountLink extends StatelessWidget {
  final double scale;
  final int count;
  final (String, String, String) words;
  final VoidCallback? onTap;

  const _CountLink({super.key, required this.scale, required this.count, required this.words, this.onTap});

  @override
  Widget build(BuildContext context) {
    final bright = uiTheme.isLight ? uiTheme.textPrimary : const Color(0xFFDDDDDD);
    final text = Text.rich(
      TextSpan(
        style: hikkaStyle(12.5 * scale, color: uiTheme.textMuted, height: 1.4),
        children: [
          TextSpan(text: HikkaText.count(count), style: TextStyle(color: bright, fontWeight: FontWeight.bold)),
          TextSpan(text: ' ${HikkaText.plural(count, words.$1, words.$2, words.$3)}'),
        ],
      ),
    );
    if (onTap == null) return text;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: uiTheme.borderRadius(8 * scale),
        child: Padding(padding: EdgeInsets.symmetric(horizontal: 4 * scale, vertical: 3 * scale), child: text),
      ),
    );
  }
}

/// The cover at the top of the card: the person's own picture whole, [picture] high (3:1 of the card), and below it,
/// behind the avatar and the name down to the box's end, its blurred continuation slowly sinking into [fadeTo]
/// ([HikkaExtendedPicture]). Without a picture of
/// their own, the banner of [anime] fills it all; under both a soft wash of the accent, so a card with neither is not a
/// grey slab
class _ProfileCover extends StatelessWidget {
  final String? url;
  final HikkaAnime? anime;
  final Color fadeTo;
  final double picture;

  const _ProfileCover({required this.url, required this.anime, required this.fadeTo, required this.picture});

  @override
  Widget build(BuildContext context) {
    final own = url != null && url!.isNotEmpty;
    final a = anime;
    final h = picture;
    return IgnorePointer(
      child: LayoutBuilder(builder: (context, box) {
        // Under the fade, everything ends where the card's colour already covers it all (see HikkaExtendedPicture)
        final end = (box.maxHeight - h) * 0.1;
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              bottom: end,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [uiTheme.accentColor.withValues(alpha: uiTheme.isLight ? 0.22 : 0.30), fadeTo],
                  ),
                ),
              ),
            ),
            if (own)
              HikkaExtendedPicture(
                picture: h,
                fadeTo: fadeTo,
                fade: HikkaExtendedPicture.trail(fadeTo),
                image: (w, ih) => SizedBox(
                  width: w,
                  height: ih,
                  child: Image(
                    key: ValueKey(url),
                    image: ResizeImage.resizeIfNeeded(HikkaImages.bucket(w, MediaQuery.devicePixelRatioOf(context)), null, HikkaImage(url!)),
                    fit: BoxFit.cover,
                    alignment: Alignment.center,
                    filterQuality: FilterQuality.medium,
                    gaplessPlayback: true,
                    frameBuilder: (context, child, frame, sync) => sync ? child : AppFade(opacity: frame == null ? 0 : 1, child: child),
                    errorBuilder: (context, error, stack) => const SizedBox.shrink(),
                  ),
                ),
              )
            else ...[
              if (a != null)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  bottom: end,
                  child: HikkaTitleBackdrop(key: ValueKey(a.malId), anime: a, soft: true, fadeTo: fadeTo),
                ),
              // The wash and the title's banner sink into the card as slowly as a cover's continuation
              Positioned(
                left: 0,
                right: 0,
                top: h,
                bottom: 0,
                child: DecoratedBox(decoration: BoxDecoration(gradient: HikkaExtendedPicture.trail(fadeTo))),
              ),
            ],
          ],
        );
      }),
    );
  }
}

/// A round avatar [size] across; without a picture, the first letter of the name on a gradient
/// A round avatar: the picture, or the name's first letter on a pink-violet wash (profiles, lists of people)
class HikkaProfileAvatar extends StatelessWidget {
  final String name;
  final String avatar;
  final double size;
  final double scale;

  /// A coloured ring around it (Miki Miki: online — green, watching — the accent); the picture shrinks inside, the
  /// size stays
  final Color? ring;

  /// A thin gap between the ring and the picture (lists); without it the ring hugs the picture (the profile card)
  final bool gap;

  const HikkaProfileAvatar({super.key, required this.name, required this.avatar, required this.size, required this.scale, this.ring, this.gap = true});

  @override
  Widget build(BuildContext context) {
    final r = ring;
    if (r == null) return _picture(size);
    final w = (size * 0.055).clamp(2.0 * scale, 4.0 * scale);
    final gap = this.gap ? (size * 0.04).clamp(1.5 * scale, 3.0 * scale) : 0.0;
    return Container(
      key: const ValueKey('avatar-ring'),
      width: size,
      height: size,
      padding: EdgeInsets.all(w + gap),
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: r, width: w)),
      child: _picture(size - 2 * (w + gap)),
    );
  }

  Widget _picture(double size) {
    final initial = name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
    return SizedBox.square(
      dimension: size,
      child: ClipOval(
        child: avatar.isEmpty
            ? DecoratedBox(
                decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFC9607A), Color(0xFF6A4AD0)])),
                child: Center(child: Text(initial, style: hikkaStyle(size * 0.38, weight: FontWeight.bold, color: Colors.white))),
              )
            : HikkaPoster(url: avatar, scale: scale, aspect: 1, radius: 0, border: false, icon: Symbols.person_rounded, alignment: Alignment.center),
      ),
    );
  }
}

// ── Statuses ─────────────────────────────────────────────────────────────────

/// The statuses in brief: a bar of their shares and under it each status that has titles, with its colour dot and
/// number. [onStatus] is a tap on a status (one's own profile opens "Списки" there)
class HikkaListSummary extends StatelessWidget {
  final HikkaWatchStats stats;
  final double scale;
  final void Function(HikkaWatchStatus status)? onStatus;

  const HikkaListSummary({super.key, required this.stats, required this.scale, this.onStatus});

  @override
  Widget build(BuildContext context) {
    final total = stats.total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(3 * scale),
          child: SizedBox(
            key: const ValueKey('list-bar'),
            height: 6 * scale,
            child: total <= 0
                ? ColoredBox(color: AppTones.track)
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final s in HikkaWatchStatus.values)
                        if (stats.of(s) > 0) Expanded(flex: stats.of(s), child: ColoredBox(color: hikkaStatusColor(s))),
                    ],
                  ),
          ),
        ),
        SizedBox(height: 6 * scale),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            for (final s in HikkaWatchStatus.values)
              if (stats.of(s) > 0) _StatusCount(key: ValueKey('list-row-${s.name}'), status: s, count: stats.of(s), scale: scale, onTap: onStatus),
          ],
        ),
      ],
    );
  }
}

class _StatusCount extends StatelessWidget {
  final HikkaWatchStatus status;
  final int count;
  final double scale;
  final void Function(HikkaWatchStatus status)? onTap;

  const _StatusCount({super.key, required this.status, required this.count, required this.scale, this.onTap});

  @override
  Widget build(BuildContext context) {
    final tap = onTap;
    final body = Padding(
      padding: EdgeInsets.symmetric(horizontal: 6 * scale, vertical: 5 * scale),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8 * scale, height: 8 * scale, decoration: BoxDecoration(color: hikkaStatusColor(status), shape: BoxShape.circle)),
          SizedBox(width: 5 * scale),
          Text(status.label, style: hikkaStyle(12 * scale, color: AppTones.rowSub)),
          SizedBox(width: 4 * scale),
          Text(HikkaText.count(count), style: hikkaStyle(12 * scale, weight: FontWeight.bold)),
        ],
      ),
    );
    return Semantics(
      button: tap != null,
      label: '${status.label}: ${HikkaText.count(count)}',
      excludeSemantics: true,
      child: tap == null
          ? body
          : InkWell(
              onTap: () => tap(status),
              borderRadius: uiTheme.borderRadius(8 * scale),
              splashColor: Colors.transparent,
              highlightColor: uiTheme.touchHighlight,
              hoverColor: Colors.transparent,
              child: AppHover(radius: uiTheme.borderRadius(8 * scale), child: body),
            ),
    );
  }
}

// ── Watching now ─────────────────────────────────────────────────────────────

/// "Зараз дивлюсь": the titles in "Дивлюсь" changed last, a row each (poster, title, progress), in [columns] columns.
/// One's own profile has "+1" on a row (the next episode watched) and "Усі" leading to the list. An empty list or a
/// failure — no block: it is not the main thing on the page
class _WatchingNow extends StatelessWidget {
  final Future<HikkaPage<HikkaWatchEntry>> Function() load;
  final int count;
  final double scale;
  final double pad;
  final bool own;
  final int columns;

  const _WatchingNow({super.key, required this.load, required this.count, required this.scale, required this.pad, required this.own, this.columns = 1});

  @override
  Widget build(BuildContext context) {
    return HikkaAsync<HikkaPage<HikkaWatchEntry>>(
      scale: scale,
      compactError: true,
      load: load,
      loading: (context) => const SizedBox.shrink(),
      stateFrame: (context, child) => const SizedBox.shrink(),
      builder: (context, page) {
        final items = [for (final e in page.items) if (e.anime != null) e].take(columns * (columns > 1 ? 2 : 3)).toList();
        if (items.isEmpty) return const SizedBox.shrink();
        final rows = <Widget>[];
        for (int i = 0; i < items.length; i += columns) {
          rows.add(columns == 1
              ? _WatchingRow(key: ValueKey('watching-${items[i].anime!.slug}'), entry: items[i], scale: scale, own: own)
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (int k = 0; k < columns; k++) ...[
                      if (k > 0) SizedBox(width: 26 * scale),
                      Expanded(
                        child: i + k < items.length
                            ? _WatchingRow(key: ValueKey('watching-${items[i + k].anime!.slug}'), entry: items[i + k], scale: scale, own: own)
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ));
        }
        final n = math.max(count, items.length);
        return Padding(
          padding: EdgeInsets.fromLTRB(pad, 0, pad, 18 * scale),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppSectionHeader(
                scale: scale,
                title: 'Зараз дивлюсь',
                subtitle: '${HikkaText.count(n)} ${HikkaText.plural(n, 'тайтл', 'тайтли', 'тайтлів')}',
                titleSize: 15,
                calm: true,
                trailing: own ? HikkaLinkButton(label: 'Усі', scale: scale, calm: true, onTap: () => HikkaNav.instance.openLists(status: HikkaWatchStatus.watching)) : null,
              ),
              SizedBox(height: 4 * scale),
              ...rows,
            ],
          ),
        );
      },
    );
  }
}

/// A title in "Зараз дивлюсь": the poster, the name, "5 з 28 серій" and a bar of the progress; one's own has "+1"
/// (it saves the next episode, and the last one moves the title to "Переглянуто", as the player does)
class _WatchingRow extends StatefulWidget {
  final HikkaWatchEntry entry;
  final double scale;
  final bool own;

  const _WatchingRow({super.key, required this.entry, required this.scale, required this.own});

  @override
  State<_WatchingRow> createState() => _WatchingRowState();
}

class _WatchingRowState extends State<_WatchingRow> {
  late HikkaWatchEntry _entry = widget.entry;
  bool _saving = false;
  String? _error;

  @override
  void didUpdateWidget(_WatchingRow old) {
    super.didUpdateWidget(old);
    if (!identical(old.entry, widget.entry)) _entry = widget.entry;
  }

  Future<void> _next() async {
    final a = _entry.anime!;
    final total = a.episodesTotal ?? 0;
    final next = _entry.episodes + 1;
    if (_saving || (total > 0 && next > total)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final done = total > 0 && next >= total;
      final saved = await HikkaMyList.instance.save(
        a.slug,
        status: done ? HikkaWatchStatus.completed : HikkaWatchStatus.watching,
        episodes: next,
        total: total > 0 ? total : null,
        anime: a,
      );
      if (mounted) setState(() => _entry = saved.anime == null ? saved.copyWith(anime: a) : saved);
    } on HikkaException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final a = _entry.anime!;
    final title = a.title(HikkaPrefs.instance.titleLang);
    final total = a.episodesTotal ?? 0;
    final seen = _entry.episodes;
    final done = _entry.status == HikkaWatchStatus.completed;
    final progress = total > 0 ? (seen / total).clamp(0.0, 1.0) : 0.0;
    final what = done
        ? 'Переглянуто'
        : total > 0
            ? '${HikkaText.count(seen)} з ${HikkaText.count(total)} ${HikkaText.plural(total, 'серії', 'серій', 'серій')}'
            : '${HikkaText.count(seen)} ${HikkaText.plural(seen, 'серія', 'серії', 'серій')}';
    final canStep = widget.own && !done && (total <= 0 || seen < total);
    return Semantics(
      button: true,
      label: '$title. $what',
      child: InkWell(
        onTap: () => HikkaNav.instance.openAnime(a.slug, seed: a),
        borderRadius: uiTheme.borderRadius(10 * scale),
        splashColor: Colors.transparent,
        highlightColor: uiTheme.touchHighlight,
        hoverColor: Colors.transparent,
        child: AppHover(radius: uiTheme.borderRadius(10 * scale), child: Padding(
          padding: EdgeInsets.symmetric(vertical: 6 * scale, horizontal: 2 * scale),
          child: Row(
            children: [
              SizedBox(width: 46 * scale, child: HikkaPoster(url: a.image, malId: a.malId, scale: scale, radius: 7, aspect: 46 / 66)),
              SizedBox(width: 12 * scale),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: hikkaStyle(14.5 * scale)),
                    SizedBox(height: 3 * scale),
                    Text(
                      _error ?? what,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: hikkaStyle(12.5 * scale, color: _error != null ? AppTones.danger : AppTones.rowSub),
                    ),
                    SizedBox(height: 8 * scale),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2 * scale),
                      child: SizedBox(
                        height: 4 * scale,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(color: AppTones.track),
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: done ? 1.0 : progress,
                              child: ColoredBox(color: hikkaStatusColor(done ? HikkaWatchStatus.completed : HikkaWatchStatus.watching)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (canStep) ...[
                SizedBox(width: 12 * scale),
                Tooltip(
                  message: 'Позначити серію ${seen + 1} переглянутою',
                  child: AppPlate(
                    key: ValueKey('watching-next-${a.slug}'),
                    scale: scale,
                    label: _saving ? '…' : '+1',
                    height: 32,
                    radius: 10,
                    onTap: _saving ? null : () => unawaited(_next()),
                  ),
                ),
              ],
            ],
          ),
        )),
      ),
    );
  }
}

// ── Activity ───────────────────────────────────────────────────────────────

/// "Активність": the heading with the year's total in grey, the day map without a frame, three numbers under it
class _ActivityCard extends StatelessWidget {
  final String username;
  final HikkaUserStats stats;
  final double scale;
  final double pad;
  final String token;

  const _ActivityCard({required this.username, required this.stats, required this.scale, required this.pad, required this.token});

  @override
  Widget build(BuildContext context) {
    Widget counter(int n, String one, String few, String many) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(HikkaText.count(n), style: hikkaStyle(17 * scale, weight: FontWeight.bold)),
              SizedBox(height: 2 * scale),
              Text(HikkaText.plural(n, one, few, many), style: hikkaStyle(12 * scale, color: uiTheme.textMuted)),
            ],
          ),
        );
    Widget heading(String? total) => AppSectionHeader(scale: scale, title: 'Активність', subtitle: total, titleSize: 15, calm: true);
    return Padding(
      padding: EdgeInsets.fromLTRB(pad, 0, pad, 22 * scale),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: hikkaReadableWidth(scale)),
        child: HikkaAsync<List<HikkaActivityDay>>(
          key: ValueKey('activity-$username-$token'),
          scale: scale,
          compactError: true,
          load: () => HikkaApi.instance.userActivity(username),
          loading: (context) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [heading(null), SizedBox(height: 10 * scale), HikkaLoading(scale: scale, height: 7 * 14 * scale)],
          ),
          builder: (context, days) {
            final total = days.fold<int>(0, (s, d) => s + d.actions);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                heading(days.isEmpty ? null : '${HikkaText.count(total)} ${HikkaText.plural(total, 'дія', 'дії', 'дій')} за рік'),
                SizedBox(height: 10 * scale),
                if (days.isNotEmpty) HikkaActivityHeatmap(days: days, scale: scale),
                SizedBox(height: 14 * scale),
                Row(
                  children: [
                    counter(stats.comments, 'коментар', 'коментарі', 'коментарів'),
                    counter(stats.reviews, 'відгук', 'відгуки', 'відгуків'),
                    counter(stats.edits, 'правка', 'правки', 'правок'),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A heat map of actions per day (weeks are columns, Mon…Sun are rows). Fits as many recent weeks as
/// fit the width; a tap or hover on a day shows the number of actions.
class HikkaActivityHeatmap extends StatefulWidget {
  final List<HikkaActivityDay> days;
  final double scale;

  const HikkaActivityHeatmap({super.key, required this.days, required this.scale});

  /// Brightness level 0…4 relative to the most active day
  static int level(int actions, int max) => actions <= 0 || max <= 0 ? 0 : math.max(1, (4 * actions / max).ceil()).clamp(1, 4);

  @override
  State<HikkaActivityHeatmap> createState() => _HikkaActivityHeatmapState();
}

class _HikkaActivityHeatmapState extends State<HikkaActivityHeatmap> {
  HikkaActivityDay? _picked;

  double get _scale => widget.scale;

  static Color colorOf(int level) => level == 0
      ? AppTones.plate
      : uiTheme.accentColor.withValues(alpha: const [0.0, 0.25, 0.45, 0.7, 1.0][level]);

  @override
  Widget build(BuildContext context) {
    final scale = _scale;
    final days = widget.days;
    final max = days.fold<int>(0, (m, d) => math.max(m, d.actions));
    final gap = 3 * scale;
    final last = days.last.day;
    // The Monday of the week with the last day is the start of the last column
    final lastWeek = last.subtract(Duration(days: last.weekday - 1));
    final byDay = {for (final d in days) d.day: d};
    final picked = _picked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(builder: (context, c) {
          final minCell = AppPlatform.isMobile ? 10.0 : 11 * scale;
          final cols = math.max(1, math.min(53, ((c.maxWidth + gap) / (minCell + gap)).floor()));
          final cell = math.min(22 * scale, (c.maxWidth - gap * (cols - 1)) / cols);
          final width = cell * cols + gap * (cols - 1);
          final height = cell * 7 + gap * 6;
          HikkaActivityDay? at(Offset p) {
            final col = (p.dx / (cell + gap)).floor();
            final row = (p.dy / (cell + gap)).floor();
            if (col < 0 || col >= cols || row < 0 || row > 6) return null;
            final day = lastWeek.subtract(Duration(days: 7 * (cols - 1 - col))).add(Duration(days: row));
            return byDay[day];
          }

          void pick(Offset p) {
            final d = at(p);
            if (d != _picked) setState(() => _picked = d);
          }

          return Align(
            alignment: Alignment.centerRight,
            child: MouseRegion(
              onHover: (e) => pick(e.localPosition),
              onExit: (_) => setState(() => _picked = null),
              child: GestureDetector(
                onTapDown: (e) => pick(e.localPosition),
                child: CustomPaint(
                  size: Size(width, height),
                  painter: _HeatmapPainter(
                    cols: cols,
                    cell: cell,
                    gap: gap,
                    radius: 2.5 * scale,
                    lastWeek: lastWeek,
                    byDay: byDay,
                    max: max,
                    picked: picked?.day,
                    pickedColor: uiTheme.textPrimary,
                  ),
                ),
              ),
            ),
          );
        }),
        SizedBox(height: 10 * scale),
        Row(
          children: [
            Expanded(
              child: Text(
                picked != null ? '${HikkaText.dayMonth(picked.day, now: AppClock.now())}: ${HikkaText.count(picked.actions)} ${HikkaText.plural(picked.actions, 'дія', 'дії', 'дій')}' : '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: hikkaStyle(12 * scale, color: uiTheme.textMuted),
              ),
            ),
            Text('Менше', style: hikkaStyle(11 * scale, color: uiTheme.textDarkMuted)),
            SizedBox(width: 5 * scale),
            for (int l = 0; l <= 4; l++)
              Container(
                width: 10 * scale,
                height: 10 * scale,
                margin: EdgeInsets.only(right: 3 * scale),
                decoration: BoxDecoration(color: colorOf(l), borderRadius: BorderRadius.circular(2.5 * scale)),
              ),
            SizedBox(width: 2 * scale),
            Text('Більше', style: hikkaStyle(11 * scale, color: uiTheme.textDarkMuted)),
          ],
        ),
      ],
    );
  }
}

class _HeatmapPainter extends CustomPainter {
  final int cols;
  final double cell;
  final double gap;
  final double radius;
  final DateTime lastWeek;
  final Map<DateTime, HikkaActivityDay> byDay;
  final int max;
  final DateTime? picked;
  final Color pickedColor;

  _HeatmapPainter({
    required this.cols,
    required this.cell,
    required this.gap,
    required this.radius,
    required this.lastWeek,
    required this.byDay,
    required this.max,
    required this.picked,
    required this.pickedColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (int col = 0; col < cols; col++) {
      final monday = lastWeek.subtract(Duration(days: 7 * (cols - 1 - col)));
      for (int row = 0; row < 7; row++) {
        final day = monday.add(Duration(days: row));
        final d = byDay[day];
        if (d == null) continue; // outside the year or not yet arrived
        final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(col * (cell + gap), row * (cell + gap), cell, cell),
          Radius.circular(radius),
        );
        paint
          ..style = PaintingStyle.fill
          ..color = _HikkaActivityHeatmapState.colorOf(HikkaActivityHeatmap.level(d.actions, max));
        canvas.drawRRect(rect, paint);
        if (picked == day) {
          paint
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = pickedColor;
          canvas.drawRRect(rect, paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_HeatmapPainter old) =>
      old.cols != cols || old.cell != cell || old.picked != picked || old.byDay != byDay || old.pickedColor != pickedColor;
}

// ── Author's articles and collections ─────────────────────────────────────────

class _AuthoredList<T> extends StatelessWidget {
  final double scale;
  final double pad;
  final String title;

  /// "стаття / статті / статей" for the grey count under the heading
  final (String, String, String) words;
  final Future<HikkaPage<T>> Function() load;
  final Widget Function(T item) itemBuilder;

  const _AuthoredList({super.key, required this.scale, required this.pad, required this.title, required this.words, required this.load, required this.itemBuilder});

  @override
  Widget build(BuildContext context) {
    return HikkaAsync<HikkaPage<T>>(
      scale: scale,
      compactError: true,
      load: load,
      // A failure or empty: the block is simply not shown, it is not the main thing on the page
      loading: (context) => const SizedBox.shrink(),
      stateFrame: (context, child) => const SizedBox.shrink(),
      builder: (context, page) {
        if (page.items.isEmpty) return const SizedBox.shrink();
        final n = page.total;
        return Padding(
          padding: EdgeInsets.only(bottom: 16 * scale),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: pad),
                child: AppSectionHeader(scale: scale, title: title, subtitle: '${HikkaText.count(n)} ${HikkaText.plural(n, words.$1, words.$2, words.$3)}', titleSize: 15, calm: true),
              ),
              SizedBox(height: 2 * scale),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: hikkaReadableWidth(scale) + pad * 2),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final item in page.items) itemBuilder(item)]),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ── History ──────────────────────────────────────────────────────────────────

/// "Історія": list changes by day ("Сьогодні", "11 листопада, середа"), a "Показати ще" button
class HikkaHistoryList extends StatefulWidget {
  final String username;
  final double scale;

  /// Entries per request page
  final int pageSize;

  const HikkaHistoryList({super.key, required this.username, required this.scale, this.pageSize = 10});

  @override
  State<HikkaHistoryList> createState() => _HikkaHistoryListState();
}

class _HikkaHistoryListState extends State<HikkaHistoryList> {
  final List<HikkaHistoryEntry> _items = [];
  int _page = 0;
  int _pages = 1;
  bool _loading = false;
  Object? _error;

  double get _scale => widget.scale;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // A page with only manga gives empty: we take the next one so "Показати ще" shows something
      var added = 0;
      while (added == 0 && _page < _pages) {
        final p = await HikkaApi.instance.userHistory(widget.username, page: _page + 1, size: widget.pageSize);
        if (!mounted) return;
        _page = p.page;
        _pages = p.pages;
        final known = {for (final e in _items) e.reference};
        for (final e in p.items) {
          if (known.add(e.reference)) {
            _items.add(e);
            added++;
          }
        }
        if (p.items.isEmpty && p.page >= p.pages) break;
      }
    } catch (e) {
      if (!mounted) return;
      _error = e;
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final scale = _scale;
    if (_items.isEmpty) {
      if (_error != null) return HikkaErrorView(scale: scale, error: _error!, compact: true, onRetry: _more);
      if (_loading) return HikkaLoading(scale: scale);
      return Text('Історія порожня', style: hikkaStyle(13 * scale, color: uiTheme.textMuted));
    }
    final now = AppClock.now();
    final lang = HikkaPrefs.instance.titleLang;
    final rows = <Widget>[];
    String? day;
    for (final e in _items) {
      final label = HikkaProfileText.historyDay(e.when, now);
      if (label != day) {
        day = label;
        rows.add(Padding(
          padding: EdgeInsets.only(top: rows.isEmpty ? 0 : 14 * scale, bottom: 4 * scale),
          child: Text(label, style: hikkaStyle(13 * scale, weight: FontWeight.w700, color: AppTones.caption)),
        ));
      }
      rows.add(_HistoryRow(entry: e, scale: scale, title: e.anime!.title(lang)));
    }
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: hikkaReadableWidth(scale)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...rows,
          if (_page < _pages) ...[
            SizedBox(height: 10 * scale),
            AppSecondaryButton(
              scale: scale,
              icon: _loading ? Symbols.hourglass_top_rounded : Symbols.expand_more_rounded,
              label: _error != null ? 'Повторити' : 'Показати ще',
              onTap: () => unawaited(_more()),
            ),
          ],
        ],
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  final HikkaHistoryEntry entry;
  final double scale;
  final String title;

  const _HistoryRow({required this.entry, required this.scale, required this.title});

  @override
  Widget build(BuildContext context) {
    final a = entry.anime!;
    final what = entry.describe();
    final time = HikkaText.hhmm(entry.when);
    return Semantics(
      button: true,
      label: '$title. $what. $time',
      excludeSemantics: true,
      child: InkWell(
        onTap: () => HikkaNav.instance.openAnime(a.slug, seed: a),
        borderRadius: uiTheme.borderRadius(10 * scale),
        splashColor: Colors.transparent,
        highlightColor: uiTheme.touchHighlight,
        hoverColor: Colors.transparent,
        child: AppHover(radius: uiTheme.borderRadius(10 * scale), child: Padding(
          padding: EdgeInsets.symmetric(vertical: 5 * scale, horizontal: 4 * scale),
          child: Row(
            children: [
              SizedBox(width: 40 * scale, child: HikkaPoster(url: a.image, malId: a.malId, scale: scale, radius: 7, aspect: 40 / 56)),
              SizedBox(width: 12 * scale),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: hikkaStyle(14.5 * scale)),
                    SizedBox(height: 3 * scale),
                    Text(what, maxLines: 2, overflow: TextOverflow.ellipsis, style: hikkaStyle(12.5 * scale, color: AppTones.rowSub, height: 1.3)),
                  ],
                ),
              ),
              SizedBox(width: 10 * scale),
              Text(time, style: hikkaStyle(12 * scale, color: uiTheme.textMuted)),
            ],
          ),
        )),
      ),
    );
  }
}

// ── Another user's profile page ──────────────────────────────────────────────────

/// Another user's profile over a tab (`HikkaNav.openUser`)
class HikkaUserPage extends StatefulWidget {
  final HikkaRoute route;
  final double scale;
  final double bottomInset;

  const HikkaUserPage({super.key, required this.route, required this.scale, this.bottomInset = 0});

  @override
  State<HikkaUserPage> createState() => _HikkaUserPageState();
}

class _HikkaUserPageState extends State<HikkaUserPage> {
  late final ScrollController _scroll = AppSmoothScrollController(initialScrollOffset: widget.route.scroll);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_saveScroll);
  }

  void _saveScroll() {
    if (_scroll.hasClients) widget.route.scroll = _scroll.offset;
  }

  @override
  void dispose() {
    _scroll.removeListener(_saveScroll);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seed = widget.route.seed;
    return HikkaPageFrame(
      scale: widget.scale,
      controller: _scroll,
      bottomInset: widget.bottomInset,
      children: [
        HikkaUserProfile(username: widget.route.slug, seed: seed is HikkaUser ? seed : null, scale: widget.scale),
      ],
    );
  }
}

/// The pencil of editing in the card's corner: a darkened circle over the cover, like the floating «Назад» of a
/// title page, so it shows on any picture; the touch area around it is at least 48 dp
class HikkaProfilePencil extends StatelessWidget {
  final double scale;
  final VoidCallback onTap;

  const HikkaProfilePencil({super.key, required this.scale, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final size = floatingButtonSize(scale);
    final hit = floatingButtonHit(scale);
    final shape = RoundedRectangleBorder(borderRadius: uiTheme.borderRadius(size / 2));
    return Semantics(
      button: true,
      label: 'Редагувати профіль',
      child: Tooltip(
        message: 'Редагувати профіль',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox.square(
            dimension: hit,
            child: Center(
              child: Material(
                color: Colors.black.withValues(alpha: .55),
                shape: shape,
                child: InkWell(
                  customBorder: shape,
                  onTap: onTap,
                  hoverColor: Colors.transparent,
                  child: AppHover(
                    shape: shape,
                    child: SizedBox.square(dimension: size, child: Icon(Symbols.edit_rounded, size: 20 * scale, color: Colors.white)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
