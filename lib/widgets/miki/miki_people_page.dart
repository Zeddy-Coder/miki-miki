// Miki Miki people pages: somebody's profile (`HikkaRouteKind.mikiUser`) and the followers / following lists
// (`HikkaRouteKind.mikiPeople`, with Hikka's in a switch of their own: the linked account's, or on your own page
// the Hikka account signed in here).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../models/hikka_models.dart';
import '../../models/hikka_profile_models.dart';
import '../../models/miki_profile_models.dart';
import '../../services/hikka_api.dart';
import '../../services/hikka_auth.dart';
import '../../services/hikka_nav.dart';
import '../../services/miki_account.dart';
import '../../services/ui_theme_service.dart';
import '../app_animation_kit.dart';
import '../app_ui_kit.dart';
import '../design_kit.dart';
import '../hikka/hikka_common.dart';
import '../hikka/hikka_page_kit.dart';
import '../hikka/hikka_user_profile.dart';
import 'miki_account_ui.dart';
import 'miki_presence_ui.dart';

// ── Editing the own profile ───────────────────────────────────────────────────

class MikiProfileEditPage extends StatefulWidget {
  final HikkaRoute route;
  final double scale;
  final double bottomInset;

  const MikiProfileEditPage({super.key, required this.route, required this.scale, this.bottomInset = 0});

  @override
  State<MikiProfileEditPage> createState() => _MikiProfileEditPageState();
}

class _MikiProfileEditPageState extends State<MikiProfileEditPage> {
  late final ScrollController _scroll = AppSmoothScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final pad = HikkaLayout.sidePad(context, scale);
    return HikkaPageFrame(
      scale: scale,
      controller: _scroll,
      bottomInset: widget.bottomInset,
      children: [
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 1000 * scale + pad * 2),
            child: Padding(
              padding: EdgeInsets.fromLTRB(pad, 8 * scale, pad, 24 * scale),
              child: MikiAccount.instance.me == null
                  ? Text('Спершу увійдіть в акаунт Miki Miki.', style: hikkaStyle(14 * scale, color: uiTheme.textMuted))
                  : MikiProfileEditForm(scale: scale, onClose: HikkaNav.instance.back),
            ),
          ),
        ),
      ],
    );
  }
}

// ── Somebody's profile ────────────────────────────────────────────────────────

class MikiUserPage extends StatefulWidget {
  final HikkaRoute route;
  final double scale;
  final double bottomInset;

  const MikiUserPage({super.key, required this.route, required this.scale, this.bottomInset = 0});

  @override
  State<MikiUserPage> createState() => _MikiUserPageState();
}

class _MikiUserPageState extends State<MikiUserPage> {
  late final ScrollController _scroll = AppSmoothScrollController(initialScrollOffset: widget.route.scroll);
  MikiProfileView? _view;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.hasClients) widget.route.scroll = _scroll.offset;
    });
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _load() {
    MikiSocial.instance.profile(uid: widget.route.slug).then((v) {
      if (mounted) setState(() => _view = v);
    }, onError: (Object e) {
      if (mounted) setState(() => _error = e is MikiError ? e.text : e);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final view = _view;
    final seed = widget.route.seed;
    final user = view?.user ??
        (seed is MikiUser ? seed : (seed is MikiUserCard ? MikiUser(uid: seed.uid, handle: seed.handle, name: seed.name, avatar: seed.avatar) : null));
    final pad = HikkaLayout.sidePad(context, scale);
    return HikkaPageFrame(
      scale: scale,
      controller: _scroll,
      bottomInset: widget.bottomInset,
      children: [
        if (user == null)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: pad, vertical: 24 * scale),
            child: _error != null
                ? HikkaErrorView(scale: scale, error: _error!, onRetry: () => setState(() {
                      _error = null;
                      _load();
                    }))
                : HikkaLoading(scale: scale),
          )
        else
          HikkaUserProfile(
            key: ValueKey('miki-${user.uid}'),
            username: user.hikka ?? '',
            miki: user,
            scale: scale,
            action: view == null
                ? null
                : Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10 * scale,
                    runSpacing: 8 * scale,
                    children: [
                      MikiFollowButton(
                        scale: scale,
                        uid: user.uid,
                        following: view.youFollow,
                        onChanged: (u) => setState(() => _view = MikiProfileView(u, youFollow: !view.youFollow, followsYou: view.followsYou)),
                      ),
                      if (view.followsYou) Text('Стежить за вами', style: hikkaStyle(12.5 * scale, color: uiTheme.textMuted)),
                    ],
                  ),
          ),
      ],
    );
  }
}

// ── Followers and following ───────────────────────────────────────────────────

/// One row: avatar, name, @nickname; for Miki Miki people — «Стежити» (not for oneself)
class MikiPersonRow extends StatelessWidget {
  final double scale;
  final double pad;
  final String name;
  final String? handle;
  final String? avatar;
  final VoidCallback onTap;
  final Widget? trailing;
  final MikiRole? role;

  /// Online / what they watch (the avatar's ring; the line under the name instead of the nickname)
  final MikiPresence? presence;

  const MikiPersonRow({super.key, required this.scale, required this.pad, required this.name, required this.onTap, this.handle, this.avatar, this.trailing, this.role, this.presence});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: pad, vertical: 8 * scale),
        child: Row(
          children: [
            HikkaProfileAvatar(name: name, avatar: avatar ?? '', size: 46 * scale, scale: scale, ring: mikiRingColor(presence)),
            SizedBox(width: 12 * scale),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: hikkaStyle(15 * scale, weight: FontWeight.w600))),
                    if (role != null) MikiRoleBadge(role: role!, scale: scale),
                  ]),
                  if (presence?.activity != null)
                    MikiActivityLine(activity: presence!.activity!, scale: scale, compact: true, align: TextAlign.start)
                  else if (handle != null)
                    Text('@$handle', maxLines: 1, overflow: TextOverflow.ellipsis, style: hikkaStyle(12.5 * scale, color: uiTheme.textMuted)),
                ],
              ),
            ),
            if (trailing != null) ...[SizedBox(width: 10 * scale), trailing!],
          ],
        ),
      ),
    );
  }
}

class MikiPeoplePage extends StatefulWidget {
  final HikkaRoute route;
  final double scale;
  final double bottomInset;

  const MikiPeoplePage({super.key, required this.route, required this.scale, this.bottomInset = 0});

  @override
  State<MikiPeoplePage> createState() => _MikiPeoplePageState();
}

class _MikiPeoplePageState extends State<MikiPeoplePage> {
  late final ScrollController _scroll = AppSmoothScrollController();
  late bool _following = widget.route.memo['following'] == true;
  late bool _hikka = widget.route.memo['hikka'] == true;

  // Miki Miki's pages
  final List<MikiUserCard> _items = [];
  int? _next;
  bool _loading = false;
  bool _done = false;
  Object? _error;

  // Hikka's pages
  final List<HikkaUser> _hikkaItems = [];
  int _hikkaPage = 0;
  bool _hikkaMore = true;

  MikiUser get _user => widget.route.seed as MikiUser;

  /// Whose Hikka lists to show: the linked account, or (on your own page) the Hikka one signed in here
  String? get _hikkaName {
    final linked = _user.hikka;
    if (linked != null && linked.isNotEmpty) return linked;
    if (_user.uid != MikiAccount.instance.me?.uid) return null;
    final local = HikkaAuth.instance.username;
    return local.isEmpty ? null : local;
  }

  @override
  void initState() {
    super.initState();
    unawaited(_more());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _switch({bool? following, bool? hikka}) {
    setState(() {
      _following = following ?? _following;
      _hikka = hikka ?? _hikka;
      widget.route.memo['following'] = _following;
      widget.route.memo['hikka'] = _hikka;
      _items.clear();
      _next = null;
      _done = false;
      _error = null;
      _hikkaItems.clear();
      _hikkaPage = 0;
      _hikkaMore = true;
    });
    unawaited(_more());
  }

  Future<void> _more() async {
    if (_loading) return;
    final following = _following;
    final hikka = _hikka;
    setState(() => _loading = true);
    try {
      if (hikka) {
        final name = _hikkaName!;
        final p = following
            ? await HikkaApi.instance.hikkaFollowing(name, page: _hikkaPage + 1)
            : await HikkaApi.instance.hikkaFollowers(name, page: _hikkaPage + 1);
        if (!mounted || following != _following || hikka != _hikka) return;
        setState(() {
          _hikkaItems.addAll(p.items);
          _hikkaPage = p.page;
          _hikkaMore = p.hasMore;
        });
      } else {
        final p = following ? await MikiSocial.instance.following(_user.uid, after: _next) : await MikiSocial.instance.followers(_user.uid, after: _next);
        if (!mounted || following != _following || hikka != _hikka) return;
        setState(() {
          _items.addAll(p.items);
          _next = p.next;
          _done = p.next == null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e is MikiError ? e.text : e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final pad = HikkaLayout.sidePad(context, scale);
    final user = _user;
    final me = MikiAccount.instance.me?.uid;
    final hikkaName = _hikkaName;
    final more = _hikka ? _hikkaMore : !_done;
    final empty = !_loading && _error == null && (_hikka ? _hikkaItems.isEmpty : _items.isEmpty);
    return HikkaPageFrame(
      scale: scale,
      controller: _scroll,
      bottomInset: widget.bottomInset,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 8 * scale, pad, 4 * scale),
          child: Text(user.displayName, style: hikkaStyle(22 * scale, weight: FontWeight.bold)),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 0, pad, 12 * scale),
          child: Text('@${user.handle}', style: hikkaStyle(13 * scale, color: uiTheme.textMuted)),
        ),
        if (hikkaName != null)
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, 10 * scale),
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 420 * scale),
                child: MikiSegmented(
                  scale: scale,
                  selected: _hikka ? 1 : 0,
                  labels: ['Miki Miki', 'Hikka · $hikkaName'],
                  keys: const ['people-miki', 'people-hikka'],
                  onSelect: (i) => _switch(hikka: i == 1),
                ),
              ),
            ),
          ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: pad),
          child: Wrap(
            spacing: 8 * scale,
            runSpacing: 8 * scale,
            children: [
              AppPillTab(key: const ValueKey('people-followers'), scale: scale, label: 'Стежать', count: _hikka ? null : HikkaText.count(user.followers), selected: !_following, onTap: () => _switch(following: false)),
              AppPillTab(key: const ValueKey('people-following'), scale: scale, label: 'Відстежує', count: _hikka ? null : HikkaText.count(user.following), selected: _following, onTap: () => _switch(following: true)),
              AppPillTab(key: const ValueKey('people-find'), scale: scale, label: 'Знайти', icon: (c) => Icon(Symbols.person_search_rounded, size: 16 * scale, color: c), selected: false, onTap: HikkaNav.instance.openMikiSearch),
            ],
          ),
        ),
        SizedBox(height: 10 * scale),
        if (_hikka)
          for (final u in _hikkaItems)
            MikiPersonRow(scale: scale, pad: pad, name: u.username, avatar: u.avatar, onTap: () => HikkaNav.instance.openUser(u.username, seed: u))
        else
          for (var i = 0; i < _items.length; i++)
            MikiPersonRow(
              key: ValueKey('person-${_items[i].uid}'),
              scale: scale,
              pad: pad,
              name: _items[i].displayName,
              handle: _items[i].handle,
              avatar: _items[i].avatar,
              role: _items[i].role,
              presence: _items[i].presence,
              onTap: () => HikkaNav.instance.openMikiUser(_items[i].uid, seed: _items[i]),
              trailing: me == null || _items[i].uid == me
                  ? null
                  : MikiFollowButton(scale: scale, uid: _items[i].uid, following: _items[i].youFollow, compact: true, onChanged: (_) => _items[i] = _items[i].withFollow(!_items[i].youFollow)),
            ),
        if (empty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: pad, vertical: 24 * scale),
            child: Text(
              _following ? 'Поки ні за ким не стежить.' : 'Поки ніхто не стежить.',
              key: const ValueKey('people-empty'),
              textAlign: TextAlign.center,
              style: hikkaStyle(13.5 * scale, color: uiTheme.textMuted),
            ),
          ),
        if (_error != null)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: pad, vertical: 12 * scale),
            child: HikkaErrorView(scale: scale, error: _error!, compact: true, onRetry: () {
              setState(() => _error = null);
              unawaited(_more());
            }),
          ),
        if (_loading) HikkaLoading(scale: scale, height: 80),
        if (!_loading && more && _error == null && !empty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: pad, vertical: 10 * scale),
            child: AppSecondaryButton(scale: scale, icon: Symbols.expand_more_rounded, label: 'Показати ще', onTap: () => unawaited(_more())),
          ),
        SizedBox(height: 16 * scale),
      ],
    );
  }
}

/// Finding people (`HikkaRouteKind.mikiSearch`): one field, Miki Miki's people and Hikka's apart — each under its own
/// heading; Hikka's open their Hikka profile
class MikiSearchPage extends StatefulWidget {
  /// The page opened over the app (null — the «Люди» section of «Огляд»)
  final HikkaRoute? route;
  final double scale;
  final double bottomInset;

  /// «Огляд» has one field in its header: then the page has none of its own and follows that one
  final TextEditingController? search;

  /// How long typing waits before asking
  final Duration debounce;

  const MikiSearchPage({super.key, this.route, required this.scale, this.bottomInset = 0, this.search, this.debounce = const Duration(milliseconds: 350)});

  @override
  State<MikiSearchPage> createState() => _MikiSearchPageState();
}

class _MikiSearchPageState extends State<MikiSearchPage> {
  late final ScrollController _scroll = AppSmoothScrollController();
  late final TextEditingController _query = widget.search ?? TextEditingController(text: widget.route?.memo['q'] as String? ?? '');
  String _last = '';
  Timer? _wait;
  int _run = 0;
  bool _loading = false;
  List<MikiUserCard> _miki = const [];
  List<HikkaUser> _hikka = const [];
  Object? _mikiError;
  Object? _hikkaError;
  String _asked = '';

  @override
  void initState() {
    super.initState();
    _last = _query.text;
    if (widget.search != null) _query.addListener(_outside);
    if (_query.text.trim().length >= 2) unawaited(_search(_query.text));
  }

  @override
  void dispose() {
    _wait?.cancel();
    _scroll.dispose();
    if (widget.search != null) {
      _query.removeListener(_outside);
    } else {
      _query.dispose();
    }
    super.dispose();
  }

  /// The header's field changed (the cursor moving alone is no new query)
  void _outside() {
    if (_query.text == _last) return;
    _changed(_query.text);
  }

  void _changed(String q) {
    _last = q;
    widget.route?.memo['q'] = q;
    _wait?.cancel();
    _wait = Timer(widget.debounce, () => unawaited(_search(q)));
  }

  Future<void> _search(String raw) async {
    final q = raw.trim();
    final run = ++_run;
    if (q.length < 2) {
      setState(() {
        _asked = '';
        _miki = const [];
        _hikka = const [];
        _mikiError = _hikkaError = null;
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    // Hikka looks only from 3 letters; both at once, each with its own failure
    final miki = MikiSocial.instance.search(q).then<Object>((v) => v, onError: (Object e) => e);
    final hikka = q.replaceFirst('@', '').length >= 3
        ? HikkaApi.instance.searchUsers(q.replaceFirst('@', '')).then<Object>((v) => v, onError: (Object e) => e)
        : Future<Object>.value(const <HikkaUser>[]);
    final m = await miki;
    final h = await hikka;
    if (!mounted || run != _run) return;
    setState(() {
      _asked = q;
      _loading = false;
      _miki = m is List<MikiUserCard> ? m : const [];
      _mikiError = m is List<MikiUserCard> ? null : (m is MikiError ? m.text : m);
      _hikka = h is List<HikkaUser> ? h : const [];
      _hikkaError = h is List<HikkaUser> ? null : h;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final pad = HikkaLayout.sidePad(context, scale);
    final me = MikiAccount.instance.me?.uid;
    Widget heading(String text, int count, Key key) => Padding(
          key: key,
          padding: EdgeInsets.fromLTRB(pad, 18 * scale, pad, 6 * scale),
          child: Text.rich(TextSpan(children: [
            TextSpan(text: text, style: hikkaStyle(16 * scale, weight: FontWeight.bold)),
            if (count > 0) TextSpan(text: '  $count', style: hikkaStyle(13 * scale, color: uiTheme.textMuted)),
          ])),
        );
    Widget quiet(String text) => Padding(
          padding: EdgeInsets.symmetric(horizontal: pad, vertical: 6 * scale),
          child: Text(text, style: hikkaStyle(13 * scale, color: uiTheme.textMuted)),
        );
    final asked = _asked.isNotEmpty;
    return HikkaPageFrame(
      scale: scale,
      controller: _scroll,
      bottomInset: widget.bottomInset,
      children: [
        if (widget.search == null)
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 8 * scale, pad, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 560 * scale),
                child: HikkaSearchField(key: const ValueKey('people-search'), scale: scale, controller: _query, hint: 'Нік або ім’я', onChanged: _changed),
              ),
            ),
          ),
        if (!asked && !_loading) quiet('Від двох літер: нік (@zeddy) або ім’я. Користувачі Hikka — від трьох.'),
        if (_loading) HikkaLoading(scale: scale, height: 80),
        if (asked && !_loading) ...[
          heading('Miki Miki', _miki.length, const ValueKey('search-miki')),
          if (_mikiError != null)
            Padding(padding: EdgeInsets.symmetric(horizontal: pad), child: HikkaErrorView(scale: scale, error: _mikiError!, compact: true, onRetry: () => unawaited(_search(_asked))))
          else if (_miki.isEmpty)
            quiet('Нікого не знайдено.')
          else
            for (final u in _miki)
              MikiPersonRow(
                key: ValueKey('found-${u.uid}'),
                scale: scale,
                pad: pad,
                name: u.displayName,
                handle: u.handle,
                avatar: u.avatar,
                role: u.role,
                presence: u.presence,
                onTap: () => HikkaNav.instance.openMikiUser(u.uid, seed: u),
                trailing: me == null || u.uid == me ? null : MikiFollowButton(scale: scale, uid: u.uid, following: u.youFollow, compact: true),
              ),
          heading('Hikka', _hikka.length, const ValueKey('search-hikka')),
          if (_hikkaError != null)
            Padding(padding: EdgeInsets.symmetric(horizontal: pad), child: HikkaErrorView(scale: scale, error: _hikkaError!, compact: true, onRetry: () => unawaited(_search(_asked))))
          else if (_hikka.isEmpty)
            quiet(_asked.replaceFirst('@', '').length < 3 ? 'Hikka шукає від трьох літер.' : 'Нікого не знайдено.')
          else
            for (final u in _hikka)
              MikiPersonRow(
                key: ValueKey('found-hikka-${u.username}'),
                scale: scale,
                pad: pad,
                name: u.username,
                avatar: u.avatar,
                onTap: () => HikkaNav.instance.openUser(u.username, seed: u),
              ),
        ],
        SizedBox(height: 16 * scale),
      ],
    );
  }
}
