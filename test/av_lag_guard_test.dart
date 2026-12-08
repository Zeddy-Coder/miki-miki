// The guard against the picture falling behind the sound while Anime4K works (AvLagGuard): when it acts, which step
// it takes (the numbers come from a Pixel 8 Pro log: A+A Fast on 1080p, repeated frames dropped, the phone warm), and
// when it stays quiet (a seek, a new file, a speed change, a pause, buffering).
import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/services/av_lag_guard.dart';

/// A sample at [t] s of a clock that started with the episode
AvSample at(double t, double pos, double? av,
        {double fps = 23.976, int drops = 0, bool dedup = true, bool playing = true, bool buffering = false, double rate = 1}) =>
    AvSample(
      at: Duration(milliseconds: (t * 1000).round()),
      position: pos,
      avsync: av,
      vfFps: fps,
      drops: drops,
      playing: playing,
      buffering: buffering,
      rate: rate,
      dedupOn: dedup,
    );

/// Feeds samples once a second from [from] s: the picture at [pos0] moving [speed] times as fast as the clock, A/V
/// from [avs], the rest from [fps] and [dropsPerSec]; returns the decisions (null where none)
List<AvLagDecision?> run(AvLagGuard g, double from, double pos0, List<double> avs,
    {double speed = 0.88, List<double>? fps, double dropsPerSec = 1, bool dedup = true}) {
  return [
    for (var i = 0; i < avs.length; i++)
      g.feed(at(from + i, pos0 + i * speed, avs[i], fps: fps == null ? 23.976 : fps[i], drops: (i * dropsPerSec).round(), dedup: dedup)),
  ];
}

void main() {
  test('in sync, or a moment off: nothing', () {
    final g = AvLagGuard()..reset(Duration.zero);
    expect(run(g, 6, 100, [0, 0.001, 0.08, 0.3, 0.39, 0], speed: 1).whereType<AvLagDecision>(), isEmpty);
    // Two lagging samples, then sync again: not three in a row
    expect(run(g, 12, 106, [0.5, 0.6, 0.1, 0.5, 0.6, 0.2]).whereType<AvLagDecision>(), isEmpty);
  });

  test('a still shot with repeated frames dropped (the log): those stop being dropped, the picture goes to the sound', () {
    final g = AvLagGuard()..reset(Duration.zero);
    // 2:39–2:48: the filter leaves 23 → 11 frames a second, mpv drops ~1 a second itself, A/V grows by 0.12–0.14 s a second
    final out = run(g, 10, 159, [0.08, 0.2, 0.32, 0.44, 0.58, 0.72, 0.86], fps: [23.05, 20.1, 16.54, 14.2, 13.1, 12.0, 10.8]);
    final d = out.whereType<AvLagDecision>().single;
    expect(out.indexOf(d), 5, reason: 'the third lagging sample in a row');
    expect(d.step, AvLagStep.dropDedup);
    expect(d.lag, 0.72);
    expect(d.target, closeTo(159 + 5 * 0.88 + 0.72, 1e-9), reason: 'where the sound is: the picture plus A/V');
    expect(d.vfFps, 12.0, reason: 'the lowest while it lagged');
    expect(d.dropRate, closeTo(1, 0.01));
    // Right after the step: the grace (the seek, the filter taken out)
    expect(run(g, 17, 165, [0.9, 0.9, 0.9], dedup: false).whereType<AvLagDecision>(), isEmpty);
  });

  test('a busy GPU (mpv drops many frames itself, few repeats): first only the move; again soon — Anime4K rests', () {
    final g = AvLagGuard()..reset(Duration.zero);
    // 17:50: the filter leaves 18–20 frames a second, mpv drops 12 a second, A/V 0.5–0.7
    final first = run(g, 10, 900, [0.52, 0.58, 0.71], fps: [20.3, 18.2, 19.3], dropsPerSec: 12).whereType<AvLagDecision>().single;
    expect(first.step, AvLagStep.resync, reason: 'dropping repeats would only add frames to draw');
    expect(first.dropRate, closeTo(12, 0.01));

    // A minute later it lags again: the device does not keep up
    final again = run(g, 70, 960, [0.45, 0.6, 0.8], fps: [19, 19, 19], dropsPerSec: 12).whereType<AvLagDecision>().single;
    expect(again.step, AvLagStep.restShaders);

    // Much later (another lag, more than 3 minutes on): only the move again
    final later = run(g, 400, 1290, [0.5, 0.6, 0.7], fps: [19, 19, 19], dropsPerSec: 12).whereType<AvLagDecision>().single;
    expect(later.step, AvLagStep.resync);
  });

  test('repeats already kept and it lags again soon: Anime4K rests', () {
    final g = AvLagGuard()..reset(Duration.zero);
    expect(run(g, 10, 100, [0.5, 0.6, 0.7], fps: [12, 12, 12]).last!.step, AvLagStep.dropDedup);
    // Every frame goes to the shaders now, and they do not keep up either
    expect(run(g, 40, 130, [0.5, 0.6, 0.7], dropsPerSec: 10, dedup: false).last!.step, AvLagStep.restShaders);
  });

  test('without the repeats filter a still shot is not the CPU\'s case: the move', () {
    final g = AvLagGuard()..reset(Duration.zero);
    expect(run(g, 10, 100, [0.5, 0.6, 0.7], fps: [12, 12, 12], dedup: false).last!.step, AvLagStep.resync);
  });

  test('quiet after a new file, a seek, a speed change, a pause and buffering', () {
    final g = AvLagGuard()..reset(Duration.zero);
    // A new file: the first 5 s are not judged
    expect(run(g, 0, 0, [0.9, 0.9, 0.9, 0.9, 0.9]).whereType<AvLagDecision>(), isEmpty);

    // A seek (the position jumps): quiet again for 5 s
    final h = AvLagGuard()..reset(Duration.zero);
    expect(h.feed(at(10, 100, 0)), isNull);
    expect(run(h, 11, 300, [0.9, 0.9, 0.9, 0.9, 0.9]).whereType<AvLagDecision>(), isEmpty);
    expect(run(h, 16, 304.4, [0.9, 0.9, 0.9]).whereType<AvLagDecision>(), hasLength(1), reason: 'after the grace it counts');

    // The speed changed (×2 and back makes mpv's A/V jump for a moment)
    final s = AvLagGuard()..reset(Duration.zero);
    expect(s.feed(at(10, 100, 0)), isNull);
    expect(s.feed(at(11, 102, 0.5, rate: 2)), isNull);
    expect(s.feed(at(12, 104, 0.5, rate: 2)), isNull);
    expect(s.feed(at(13, 106, 0.5, rate: 2)), isNull);
    expect(s.feed(at(14, 107, 0.5)), isNull);

    // A pause, then resuming: quiet for 5 s after the last paused look
    final p = AvLagGuard()..reset(Duration.zero);
    expect(p.feed(at(10, 100, 0.9)), isNull);
    expect(p.feed(at(11, 100.9, 0.9)), isNull);
    expect(p.feed(at(12, 100.9, 0.9, playing: false)), isNull);
    expect(run(p, 13, 100.9, [0.9, 0.9, 0.9, 0.9]).whereType<AvLagDecision>(), isEmpty);

    // Buffering breaks the count too
    final b = AvLagGuard()..reset(Duration.zero);
    expect(run(b, 10, 100, [0.9, 0.9]).whereType<AvLagDecision>(), isEmpty);
    expect(b.feed(at(12, 101.8, 0.9, buffering: true)), isNull);
    expect(run(b, 13, 101.8, [0.9, 0.9, 0.9]).whereType<AvLagDecision>(), isEmpty);
  });

  test('another file: the steps start over', () {
    final g = AvLagGuard()..reset(Duration.zero);
    expect(run(g, 10, 100, [0.5, 0.6, 0.7], fps: [12, 12, 12]).last!.step, AvLagStep.dropDedup);
    g.reset(const Duration(seconds: 20));
    expect(run(g, 26, 0, [0.5, 0.6, 0.7], fps: [12, 12, 12]).last!.step, AvLagStep.dropDedup, reason: 'the next episode drops repeats again');
  });
}
