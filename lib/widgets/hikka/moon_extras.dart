// MoonAnime's titles that Hikka does not have, where the app shows titles: a shelf (on «Головна» and atop the catalog
// of «Огляд»), the matches of a search in «Огляд», and the «MoonAnime» tab with all of them. Each is an ordinary title
// card: a tap opens the title's page (`moon-<id>`, see `moon_catalog.dart`).

import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/hikka_models.dart';
import '../../services/hikka_nav.dart';
import '../../services/moon_catalog.dart';
import '../../services/ui_theme_service.dart';
import '../app_ui_kit.dart' show AppHeaderInset;
import 'hikka_cards.dart';
import 'hikka_common.dart';
import 'hikka_shelf.dart';

/// A shelf of the titles, newest updated first; nothing when there are none
class MoonShelf extends StatelessWidget {
  final double scale;
  final double pad;
  final String title;
  final String subtitle;
  final Object? token;

  const MoonShelf({
    super.key,
    required this.scale,
    required this.pad,
    this.title = 'Ексклюзив MoonAnime',
    this.subtitle = 'Тайтли, яких немає на Hikka',
    this.token,
  });

  @override
  Widget build(BuildContext context) => HikkaShelfAsync<HikkaAnime>(
        key: const ValueKey('moon-shelf'),
        scale: scale,
        pad: pad,
        title: title,
        subtitle: subtitle,
        token: token,
        load: () async => [for (final x in await MoonCatalog.instance.extras()) x.toAnime()],
        itemBuilder: (context, a) => HikkaAnimeCard(anime: a, scale: scale),
        onMore: () => HikkaNav.instance.setTab(HikkaTab.moon),
      );
}

/// Over the catalog of «Огляд»: with a query — the MoonAnime titles it matches («Лише на MoonAnime»), without one — the
/// shelf. Nothing when nothing matches
class MoonCatalogHeader extends StatefulWidget {
  final double scale;
  final double pad;
  final String query;

  const MoonCatalogHeader({super.key, required this.scale, required this.pad, required this.query});

  @override
  State<MoonCatalogHeader> createState() => _MoonCatalogHeaderState();
}

class _MoonCatalogHeaderState extends State<MoonCatalogHeader> {
  @override
  void initState() {
    super.initState();
    MoonCatalog.instance.addListener(_changed);
    unawaited(MoonCatalog.instance.extras());
  }

  @override
  void dispose() {
    MoonCatalog.instance.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.query.trim();
    if (q.isEmpty) return MoonShelf(scale: widget.scale, pad: widget.pad, title: 'Лише на MoonAnime');
    final found = MoonCatalog.instance.search(q);
    if (found.isEmpty) return const SizedBox.shrink();
    return HikkaShelfAsync<HikkaAnime>(
      key: ValueKey('moon-found-$q'),
      scale: widget.scale,
      pad: widget.pad,
      title: 'Лише на MoonAnime',
      subtitle: 'Цих тайтлів немає на Hikka',
      token: q,
      load: () async => [for (final x in found) x.toAnime()],
      itemBuilder: (context, a) => HikkaAnimeCard(anime: a, scale: widget.scale),
    );
  }
}

/// The «MoonAnime» tab of «Огляд»: all the titles as a grid; the shared search field narrows them
class MoonExtrasPage extends StatefulWidget {
  final double scale;
  final double bottomInset;
  final TextEditingController? search;

  const MoonExtrasPage({super.key, required this.scale, this.bottomInset = 0, this.search});

  @override
  State<MoonExtrasPage> createState() => _MoonExtrasPageState();
}

class _MoonExtrasPageState extends State<MoonExtrasPage> {
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    MoonCatalog.instance.addListener(_changed);
    widget.search?.addListener(_changed);
    unawaited(MoonCatalog.instance.extras().whenComplete(() {
      if (mounted) setState(() => _loaded = true);
    }));
  }

  @override
  void dispose() {
    MoonCatalog.instance.removeListener(_changed);
    widget.search?.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final pad = HikkaLayout.sidePad(context, scale);
    final q = widget.search?.text.trim() ?? '';
    final all = MoonCatalog.instance.cached;
    final items = q.length >= 2 ? MoonCatalog.instance.search(q) : all;
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(24 * scale),
          child: !_loaded && all.isEmpty
              ? CircularProgressIndicator(color: uiTheme.accentColor)
              : Text(
                  q.isNotEmpty ? 'На MoonAnime такого немає' : 'Не вдалося отримати тайтли MoonAnime. Спробуйте пізніше.',
                  textAlign: TextAlign.center,
                  style: hikkaStyle(14 * scale, color: uiTheme.textMuted),
                ),
        ),
      );
    }
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth - pad * 2;
      final columns = (width / (150 * scale)).floor().clamp(2, 8);
      return GridView.builder(
        key: const ValueKey('moon-grid'),
        // Room under «Огляд»'s header that lies over the page
        padding: EdgeInsets.fromLTRB(pad, AppHeaderInset.of(context) + 8 * scale, pad, widget.bottomInset + 24 * scale),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: 12 * scale,
          mainAxisSpacing: 16 * scale,
          childAspectRatio: 0.52,
        ),
        itemCount: items.length,
        itemBuilder: (context, i) => HikkaAnimeCard(anime: items[i].toAnime(), scale: scale),
      );
    });
  }
}
