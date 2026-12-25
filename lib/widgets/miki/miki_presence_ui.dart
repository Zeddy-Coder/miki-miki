// «Online», what somebody watches now and Miki Miki's roles, as the profile, lists and comments show them.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../models/hikka_models.dart';
import '../../models/miki_profile_models.dart';
import '../../services/hikka_api.dart';
import '../../services/hikka_nav.dart';
import '../../services/ui_theme_service.dart';
import '../hikka/hikka_common.dart';

/// Online without anything playing
const Color mikiOnlineColor = Color(0xFF3BA55D);

/// The avatar's ring: green — online, the accent — watching; null — offline or hidden
Color? mikiRingColor(MikiPresence? p) {
  if (p == null || !p.online) return null;
  return p.activity != null ? uiTheme.accentColor : mikiOnlineColor;
}

/// A role beside a name: a shield (compact: lists, comments) or a plate with the word
class MikiRoleBadge extends StatelessWidget {
  final MikiRole role;
  final double scale;
  final bool compact;

  const MikiRoleBadge({super.key, required this.role, required this.scale, this.compact = true});

  @override
  Widget build(BuildContext context) {
    final color = role == MikiRole.admin ? uiTheme.accentColor : uiTheme.textSecondary;
    final icon = Icon(role == MikiRole.admin ? Symbols.shield_person_rounded : Symbols.shield_rounded, size: (compact ? 15 : 14) * scale, color: color, fill: 1);
    return Tooltip(
      message: role.tooltip,
      child: compact
          ? Padding(key: ValueKey('role-${role.name}'), padding: EdgeInsets.only(left: 4 * scale), child: icon)
          : Container(
              key: ValueKey('role-${role.name}'),
              height: 20 * scale,
              padding: EdgeInsets.symmetric(horizontal: 6 * scale),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: uiTheme.borderRadius(6 * scale)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                icon,
                SizedBox(width: 3 * scale),
                Text(role.label, style: hikkaStyle(11 * scale, weight: FontWeight.w600, color: color)),
              ]),
            ),
    );
  }
}

/// «Переглядає «Проводжальниця Фрірен — 2 сезон»: 04:37 / 23:57» — the time moves on every second while it plays;
/// a tap opens the title. [compact] — one short line for lists (without the time)
class MikiActivityLine extends StatefulWidget {
  final MikiActivity activity;
  final double scale;
  final bool compact;
  final TextAlign align;

  /// The clock (tests)
  final DateTime Function()? now;

  const MikiActivityLine({super.key, required this.activity, required this.scale, this.compact = false, this.align = TextAlign.center, this.now});

  @override
  State<MikiActivityLine> createState() => _MikiActivityLineState();
}

class _MikiActivityLineState extends State<MikiActivityLine> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _arm();
  }

  @override
  void didUpdateWidget(MikiActivityLine old) {
    super.didUpdateWidget(old);
    if (old.activity != widget.activity || old.compact != widget.compact) _arm();
  }

  void _arm() {
    _tick?.cancel();
    _tick = widget.activity.playing && !widget.compact ? Timer.periodic(const Duration(seconds: 1), (_) => setState(() {})) : null;
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.activity;
    final scale = widget.scale;
    final accent = uiTheme.accentColor;
    final now = (widget.now ?? DateTime.now)();
    final muted = hikkaStyle((widget.compact ? 12.5 : 13) * scale, color: uiTheme.textMuted, height: 1.35);
    final text = Text.rich(
      TextSpan(style: muted, children: [
        TextSpan(text: a.playing ? 'Переглядає ' : 'На паузі ', style: TextStyle(color: accent)),
        TextSpan(text: '«${a.title}»', style: TextStyle(color: uiTheme.textSecondary, fontWeight: FontWeight.w600)),
        if (!widget.compact) TextSpan(text: ': ${a.timeAt(now)}', style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
      ]),
      key: const ValueKey('presence-activity'),
      maxLines: widget.compact ? 1 : 2,
      overflow: TextOverflow.ellipsis,
      textAlign: widget.align,
    );
    final line = Row(
      mainAxisSize: widget.compact ? MainAxisSize.max : MainAxisSize.min,
      children: [
        Icon(a.playing ? Symbols.play_circle_rounded : Symbols.pause_circle_rounded, size: (widget.compact ? 14 : 16) * scale, color: accent, fill: 1),
        SizedBox(width: 5 * scale),
        Flexible(child: text),
      ],
    );
    final slug = a.slug;
    if (slug == null || widget.compact) return line;
    return Tooltip(
      message: a.episode != null ? 'Серія ${a.episode} · відкрити тайтл' : 'Відкрити тайтл',
      child: InkWell(
        borderRadius: uiTheme.borderRadius(8 * scale),
        onTap: () => HikkaNav.instance.openAnime(slug),
        child: Padding(padding: EdgeInsets.symmetric(horizontal: 6 * scale, vertical: 3 * scale), child: line),
      ),
    );
  }
}

/// How strongly the blurred poster shows behind the banner: the blur and the darkening over it
typedef MikiBannerTone = ({double blur, double dim});

/// What somebody watches now as its own banner under the profile card: the poster blurred behind, the poster, «Дивиться
/// зараз» / «На паузі», the title, the episode, and the place in it as a bar with the time (moving on while it plays).
/// A tap opens the title. The poster: AniList's by the MAL id, else Hikka's
class MikiPresenceBanner extends StatefulWidget {
  final MikiActivity activity;
  final double scale;
  final MikiBannerTone tone;

  /// The poster when it's known already (else AniList's by the MAL id, or Hikka's by the slug)
  final String? posterUrl;

  /// The clock (tests)
  final DateTime Function()? now;

  static const MikiBannerTone defaultTone = (blur: 28, dim: 0.62);

  const MikiPresenceBanner({super.key, required this.activity, required this.scale, this.tone = defaultTone, this.posterUrl, this.now});

  @override
  State<MikiPresenceBanner> createState() => _MikiPresenceBannerState();
}

class _MikiPresenceBannerState extends State<MikiPresenceBanner> {
  Timer? _tick;
  Future<HikkaAnime>? _anime;

  @override
  void initState() {
    super.initState();
    _arm();
  }

  @override
  void didUpdateWidget(MikiPresenceBanner old) {
    super.didUpdateWidget(old);
    if (old.activity != widget.activity) _arm();
  }

  void _arm() {
    _tick?.cancel();
    _tick = widget.activity.playing ? Timer.periodic(const Duration(seconds: 1), (_) => setState(() {})) : null;
    final slug = widget.activity.slug;
    _anime = slug == null ? null : HikkaApi.instance.anime(slug);
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.activity;
    final scale = widget.scale;
    final tone = widget.tone;
    final now = (widget.now ?? DateTime.now)();
    final pos = a.positionAt(now);
    final share = a.dur > 0 ? (pos / a.dur).clamp(0.0, 1.0) : 0.0;
    final accent = uiTheme.accentColor;
    const light = Color(0xB3FFFFFF);
    final radius = uiTheme.borderRadius(20 * scale);

    Widget poster(String? url, {required bool back}) => HikkaPoster(
          url: url,
          malId: a.mal ?? 0,
          scale: scale,
          radius: back ? 0 : 10,
          border: false,
          hoverZoom: 1,
          alignment: back ? Alignment.center : Alignment.topCenter,
          glyph: back ? null : a.title,
        );

    Widget body(String? url) {
      final words = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(a.playing ? 'Дивиться зараз' : 'На паузі', style: hikkaStyle(12 * scale, color: light)),
          SizedBox(height: 2 * scale),
          Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: hikkaStyle(16 * scale, weight: FontWeight.w800, color: Colors.white, height: 1.2)),
          if (a.episode != null) Text('Серія ${a.episode}', style: hikkaStyle(13 * scale, color: light)),
          SizedBox(height: 10 * scale),
          Row(children: [
            Icon(a.playing ? Symbols.play_arrow_rounded : Symbols.pause_rounded, size: 18 * scale, fill: 1, color: Colors.white),
            SizedBox(width: 6 * scale),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4 * scale),
                child: SizedBox(
                  height: 4 * scale,
                  child: Stack(children: [
                    const Positioned.fill(child: ColoredBox(color: Color(0x24FFFFFF))),
                    FractionallySizedBox(widthFactor: share, heightFactor: 1, alignment: Alignment.centerLeft, child: ColoredBox(color: accent)),
                  ]),
                ),
              ),
            ),
            SizedBox(width: 8 * scale),
            Text(
              a.timeAt(now),
              key: const ValueKey('presence-time'),
              style: hikkaStyle(12 * scale, color: light).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ]),
        ],
      );
      return ClipRRect(
        borderRadius: radius,
        child: Stack(children: [
          // Wider than the banner: a blur reaching its edge would darken them
          Positioned(
            left: -tone.blur * 3 * scale,
            right: -tone.blur * 3 * scale,
            top: -tone.blur * 3 * scale,
            bottom: -tone.blur * 3 * scale,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: tone.blur * scale, sigmaY: tone.blur * scale, tileMode: TileMode.clamp),
              child: poster(url, back: true),
            ),
          ),
          Positioned.fill(child: ColoredBox(color: Colors.black.withValues(alpha: tone.dim))),
          Padding(
            padding: EdgeInsets.all(14 * scale),
            child: Row(children: [
              SizedBox(width: 72 * scale, height: 104 * scale, child: poster(url, back: false)),
              SizedBox(width: 14 * scale),
              Expanded(child: words),
            ]),
          ),
        ]),
      );
    }

    final banner = _anime == null || widget.posterUrl != null
        ? body(widget.posterUrl)
        : FutureBuilder<HikkaAnime>(future: _anime, builder: (context, snap) => body(snap.data?.image));
    final slug = a.slug;
    final view = Semantics(
      container: true,
      label: '${a.playing ? 'Дивиться' : 'На паузі'}: ${a.title}${a.episode != null ? ', серія ${a.episode}' : ''}, ${a.timeAt(now)}',
      child: banner,
    );
    if (slug == null) return KeyedSubtree(key: const ValueKey('presence-banner'), child: view);
    return Material(
      key: const ValueKey('presence-banner'),
      color: Colors.transparent,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: () => HikkaNav.instance.openAnime(slug),
        child: view,
      ),
    );
  }
}
