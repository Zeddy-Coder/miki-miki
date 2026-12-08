import 'dart:async';
import 'package:flutter/foundation.dart';

/// Hiding the mouse cursor over a playing video on a PC.
///
/// After [delay] without movement the cursor hides, if [canHide] allows it (playing, the panels hidden, no menu);
/// any movement brings it back ([moved]). While hiding is not allowed the check repeats every [delay], so the cursor
/// also goes away when playback resumes from the keyboard without touching the mouse.
class CursorHideTimer {
  CursorHideTimer({
    required this.canHide,
    required this.onChanged,
    this.delay = const Duration(milliseconds: 1500),
  });

  final bool Function() canHide;

  /// The cursor was hidden (`true`) or shown again (`false`)
  final ValueChanged<bool> onChanged;
  final Duration delay;

  Timer? _timer;
  bool _hidden = false;

  bool get hidden => _hidden;

  /// The mouse moved over the video: the cursor is shown and the countdown starts over
  void moved() {
    _set(false);
    _arm();
  }

  /// The mouse left the video: there is nothing to hide
  void left() {
    _timer?.cancel();
    _timer = null;
    _set(false);
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }

  void _arm() {
    _timer?.cancel();
    _timer = Timer(delay, () {
      _timer = null;
      if (canHide()) {
        _set(true);
      } else {
        _arm();
      }
    });
  }

  void _set(bool value) {
    if (_hidden == value) return;
    _hidden = value;
    onChanged(value);
  }
}
