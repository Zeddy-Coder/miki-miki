import 'package:flutter/material.dart';

import '../services/ui_theme_service.dart';
import 'app_animation_kit.dart';

/// Hover of a stylus or a mouse over a tappable element: a stylus held over a tablet, a mouse on a PC (touch never
/// hovers, so a phone sees none of it). With [overlay] a translucent layer lies over the whole element in its shape
/// ([radius], or a circle); descendants learn the state from [AppHover.of] (a picture zooms in and brightens, see
/// [AppHoverPicture]).
///
/// The layer is drawn over the content on purpose: an InkWell's own hover ink lies on the Material underneath, so it
/// hid under every opaque background and picture — only a few elements showed hover at all. An InkWell that gets
/// this inside keeps `hoverColor: Colors.transparent`, so the two do not add up where its ink does show.
class AppHover extends StatefulWidget {
  final Widget child;

  /// The translucent layer over the element (off: only the state for descendants, e.g. a poster card)
  final bool overlay;
  final BorderRadius? radius;
  final bool circle;

  /// The element's shape when it is not a plain rounded rectangle (its border line is not repeated)
  final ShapeBorder? shape;

  /// The layer's color: [UiThemeService.hoverOverlay] by default; [UiThemeService.hoverOnAccent] over an accent fill
  final Color? color;
  final bool enabled;

  /// The mouse cursor over it (an InkWell sets its own; a GestureDetector has none — give it the click cursor)
  final MouseCursor cursor;

  const AppHover({
    super.key,
    required this.child,
    this.overlay = true,
    this.radius,
    this.circle = false,
    this.shape,
    this.color,
    this.enabled = true,
    this.cursor = MouseCursor.defer,
  });

  /// Whether a stylus or a mouse is over the nearest [AppHover] above
  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_HoverScope>()?.on ?? false;

  @override
  State<AppHover> createState() => _AppHoverState();
}

class _AppHoverState extends State<AppHover> {
  bool _on = false;

  /// The layer is in the tree while hovered and while it fades out; an idle element builds none of it (a long grid
  /// of cards scrolls in without the extra widgets)
  bool _layer = false;

  void _set(bool v) {
    if (_on == v || !mounted) return;
    setState(() {
      _on = v;
      if (v) _layer = true;
    });
  }

  void _faded() {
    if (!_on && _layer && mounted) setState(() => _layer = false);
  }

  Decoration _decoration() {
    final color = widget.color ?? uiTheme.hoverOverlay;
    final shape = widget.shape;
    if (shape != null) return ShapeDecoration(color: color, shape: shape is OutlinedBorder ? shape.copyWith(side: BorderSide.none) : shape);
    return BoxDecoration(
      color: color,
      shape: widget.circle ? BoxShape.circle : BoxShape.rectangle,
      borderRadius: widget.circle ? null : widget.radius,
    );
  }

  @override
  Widget build(BuildContext context) {
    final on = _on && widget.enabled;
    Widget child = _HoverScope(on: on, child: widget.child);
    if (widget.overlay) {
      child = Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          if (_layer)
            Positioned.fill(
              child: IgnorePointer(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: on ? 1 : 0),
                  duration: AppAnim.fast,
                  curve: AppAnim.easeOut,
                  onEnd: _faded,
                  builder: (context, v, layer) => Opacity(opacity: v, child: layer),
                  child: DecoratedBox(decoration: _decoration()),
                ),
              ),
            ),
        ],
      );
    }
    return MouseRegion(cursor: widget.cursor, onEnter: (_) => _set(true), onExit: (_) => _set(false), child: child);
  }
}

class _HoverScope extends InheritedWidget {
  final bool on;

  const _HoverScope({required this.on, required super.child});

  @override
  bool updateShouldNotify(_HoverScope old) => on != old.on;
}

/// A picture inside a hovered element ([AppHover] above it): it zooms in a little and brightens. Goes inside the
/// picture's clip, so the zoom stays within its frame; whatever lies over the picture (a badge, a progress bar)
/// stays as it is.
class AppHoverPicture extends StatefulWidget {
  final Widget child;

  /// How much the picture grows: posters 1.05, a wide banner less
  final double zoom;

  /// The picture's corners (the clip it lies in)
  final BorderRadius? radius;

  const AppHoverPicture({super.key, required this.child, this.zoom = 1.05, this.radius});

  /// Preview of the variants (a tool, not a setting): 0 — zoom and brighten, 1 — brighten only, 2 — brighten and an
  /// accent ring
  @visibleForTesting
  static int debugStyle = 0;

  @override
  State<AppHoverPicture> createState() => _AppHoverPictureState();
}

class _AppHoverPictureState extends State<AppHoverPicture> with SingleTickerProviderStateMixin {
  /// The zoom, made on the first hover: an idle picture builds only a plain transform (no animated widgets), so a long
  /// grid of posters scrolls in light
  AnimationController? _zoom;
  bool _on = false;

  /// The brightening layer: in the tree while hovered and while it fades out
  bool _layer = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final on = AppHover.of(context);
    if (on == _on) return;
    _on = on;
    if (on) _layer = true;
    final zoom = _zoom ??= AnimationController(vsync: this, duration: AppAnim.medium)..addListener(_tick);
    on ? zoom.forward() : zoom.reverse();
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  void _faded() {
    if (!_on && _layer && mounted) setState(() => _layer = false);
  }

  @override
  void dispose() {
    _zoom?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = AppHoverPicture.debugStyle;
    final t = AppAnim.easeOut.transform(_zoom?.value ?? 0);
    return Stack(
      fit: StackFit.expand,
      children: [
        Transform.scale(scale: style == 0 ? 1 + (widget.zoom - 1) * t : 1.0, child: widget.child),
        if (_layer)
          IgnorePointer(
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: _on ? 1 : 0),
              duration: AppAnim.fast,
              curve: AppAnim.easeOut,
              onEnd: _faded,
              builder: (context, v, layer) => Opacity(opacity: v, child: layer),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: style == 1 ? Colors.white.withValues(alpha: 0.12) : uiTheme.hoverOnPicture,
                  border: style == 2 ? Border.all(color: uiTheme.accentColor, width: 2.5) : null,
                  borderRadius: style == 2 ? widget.radius : null,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
