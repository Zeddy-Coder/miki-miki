/// The picture falling behind the sound while Anime4K works, and what to do about it. Pure logic: the player samples
/// mpv about once a second ([AvSample]) and carries out the returned [AvLagDecision].
///
/// Why it happens (a log from a Pixel 8 Pro: 1080p, A+A Fast, repeated frames dropped before the shaders, the phone
/// warm): mpv's core thread decodes every frame, converts it and checks it for a repeat (FFmpeg's mpdecimate). On a
/// still shot the check reads the whole frame, and in a libmpv built for size it took longer than a frame lasts: the
/// picture fell behind by up to 1.7 s, while in moving scenes the same shaders kept every frame. mpv cannot drop frames
/// to catch up there, as it never shows fewer than ~10 a second, and a still shot has that many after the filter. A
/// pause helped only by chance: a moving scene came, or Anime4K was switched off on the pause (mpv seeks then).
///
/// What it does, each time also moving the picture to where the sound is:
/// 1. the lag came in a still shot while the filter dropped repeats and mpv dropped few frames itself (the CPU's
///    case) — repeated frames stop being dropped until the next episode ([AvLagStep.dropDedup]);
/// 2. otherwise, the first time within [window] — only the move ([AvLagStep.resync]);
/// 3. again within [window] — Anime4K rests until the next episode ([AvLagStep.restShaders]).
library;

/// One look at mpv
class AvSample {
  /// Monotonic time of the sample
  final Duration at;

  /// The playback position (the picture's), seconds
  final double position;

  /// mpv's `avsync`: the sound minus the picture, seconds (positive: the picture is behind); null — unknown
  final double? avsync;

  /// mpv's `estimated-vf-fps`: frames a second after the filters (repeats dropped make it lower)
  final double? vfFps;

  /// mpv's `frame-drop-count`: frames mpv's output dropped to keep up
  final int drops;
  final bool playing;
  final bool buffering;
  final double rate;

  /// Repeated frames are being dropped before the shaders now
  final bool dedupOn;

  const AvSample({
    required this.at,
    required this.position,
    this.avsync,
    this.vfFps,
    this.drops = 0,
    this.playing = true,
    this.buffering = false,
    this.rate = 1.0,
    this.dedupOn = false,
  });
}

enum AvLagStep {
  /// Only move the picture to the sound
  resync,

  /// Stop dropping repeated frames until the next episode (and move)
  dropDedup,

  /// Anime4K rests until the next episode (and move)
  restShaders,
}

class AvLagDecision {
  final AvLagStep step;

  /// How far the picture was behind, seconds
  final double lag;

  /// Where the sound is: the move goes there, seconds
  final double target;

  /// For the log: the lowest fps after the filters and mpv's own drops a second while it lagged
  final double? vfFps;
  final double dropRate;

  const AvLagDecision(this.step, {required this.lag, required this.target, this.vfFps, this.dropRate = 0});
}

class AvLagGuard {
  AvLagGuard({
    this.threshold = 0.4,
    this.need = 3,
    this.grace = const Duration(seconds: 5),
    this.window = const Duration(minutes: 3),
    this.stillFps = 16,
    this.cpuDrops = 3,
  });

  /// The picture this far behind the sound (s) counts as lagging: lips are visibly off by then
  final double threshold;

  /// Lagging samples in a row before acting (a moment's lag after a busy second is not one)
  final int need;

  /// No decisions this long after something that throws mpv's sync off for a moment: a seek, a new file, a speed
  /// change, resuming, the filters or shaders changing, a move of ours
  final Duration grace;

  /// A second lag within this long of the last step means the device does not keep up
  final Duration window;

  /// Under this fps after the filters the repeats filter is dropping much (a still shot)
  final double stillFps;

  /// mpv's output dropping more frames a second than this means the picture comes in time and the drawing is late
  final double cpuDrops;

  Duration? _quietUntil;
  AvSample? _prev;
  AvSample? _runStart;
  int _run = 0;
  double? _runMinFps;
  Duration? _lastStep;
  bool _dedupDropped = false;

  /// Something threw mpv's sync off for a moment (see [grace]): no decisions until it passes
  void hold(Duration now) {
    final until = now + grace;
    if (_quietUntil == null || until > _quietUntil!) _quietUntil = until;
    _endRun();
  }

  /// Another episode: everything starts over
  void reset(Duration now) {
    _prev = null;
    _lastStep = null;
    _dedupDropped = false;
    _quietUntil = null;
    hold(now);
  }

  void _endRun() {
    _run = 0;
    _runStart = null;
    _runMinFps = null;
  }

  AvLagDecision? feed(AvSample s) {
    final prev = _prev;
    _prev = s;
    if (!s.playing || s.buffering) {
      // Resuming throws the sync off for a moment too
      hold(s.at);
      return null;
    }
    if (prev != null) {
      final wall = (s.at - prev.at).inMilliseconds / 1000.0;
      final moved = s.position - prev.position;
      // A seek, or the speed changed: mpv needs a moment
      if (s.rate != prev.rate || (moved - wall * s.rate).abs() > 1.5) hold(s.at);
    }
    final quiet = _quietUntil;
    if (quiet != null && s.at < quiet) return null;
    final a = s.avsync;
    if (a == null || a < threshold) {
      _endRun();
      return null;
    }
    _run++;
    _runStart ??= s;
    final fps = s.vfFps;
    if (fps != null && fps > 0 && (_runMinFps == null || fps < _runMinFps!)) _runMinFps = fps;
    if (_run < need) return null;

    final first = _runStart!;
    final secs = (s.at - first.at).inMilliseconds / 1000.0;
    final dropRate = secs > 0 ? (s.drops - first.drops).clamp(0, 1 << 30) / secs : 0.0;
    final still = _runMinFps != null && _runMinFps! < stillFps;
    final recent = _lastStep != null && s.at - _lastStep! <= window;
    final AvLagStep step;
    if (s.dedupOn && !_dedupDropped && still && dropRate < cpuDrops) {
      step = AvLagStep.dropDedup;
      _dedupDropped = true;
    } else if (!recent) {
      step = AvLagStep.resync;
    } else {
      step = AvLagStep.restShaders;
    }
    final decision = AvLagDecision(step, lag: a, target: s.position + a, vfFps: _runMinFps, dropRate: dropRate);
    _lastStep = s.at;
    hold(s.at);
    return decision;
  }
}
