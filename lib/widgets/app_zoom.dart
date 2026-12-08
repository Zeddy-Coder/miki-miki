import 'dart:ui' show DisplayFeature;

import 'package:flutter/widgets.dart';

/// The whole app drawn larger or smaller (phone: «Вигляд» → «Масштаб інтерфейсу»), as Android's display size does it:
/// the app lays out on a screen [factor] times smaller in logical pixels and is then drawn [factor] times larger, so
/// text, rows, panels and the player all grow together, and layouts that switch by width switch accordingly. Taps land
/// where they should (the scaling is a transform the hit test goes through).
///
/// The tree above [child] is the same at every factor, so changing it keeps the app's state.
class AppZoom extends StatelessWidget {
  const AppZoom({super.key, required this.child});

  /// The current factor (1 — as is): from storage at start, then from the settings
  static final ValueNotifier<double> factor = ValueNotifier<double>(1);

  final Widget child;

  /// [data] as the zoomed app sees it: a screen [k] times smaller, with that many more physical pixels per logical one
  static MediaQueryData scaled(MediaQueryData data, double k) {
    Rect rect(Rect r) => Rect.fromLTRB(r.left / k, r.top / k, r.right / k, r.bottom / k);
    return data.copyWith(
      size: data.size / k,
      devicePixelRatio: data.devicePixelRatio * k,
      padding: data.padding / k,
      viewPadding: data.viewPadding / k,
      viewInsets: data.viewInsets / k,
      systemGestureInsets: data.systemGestureInsets / k,
      displayFeatures: [for (final f in data.displayFeatures) DisplayFeature(bounds: rect(f.bounds), type: f.type, state: f.state)],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: factor,
      child: child,
      builder: (context, k, child) {
        final data = MediaQuery.of(context);
        final inner = data.size / k;
        return MediaQuery(
          data: scaled(data, k),
          // The child lays out at the smaller size; FittedBox draws it scaled to the whole screen (identity at 1)
          child: FittedBox(
            fit: BoxFit.fill,
            alignment: Alignment.topLeft,
            child: SizedBox(width: inner.width, height: inner.height, child: child),
          ),
        );
      },
    );
  }
}
