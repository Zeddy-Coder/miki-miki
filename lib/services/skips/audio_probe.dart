/// An episode's sound as samples, for listening for the opening and the ending. A hidden player of its own (its own
/// mpv: no picture, no speakers) writes the soundtrack into a raw PCM file — 8 kHz, mono, 16 bit — as fast as it
/// decodes, and the file is read back. Android's player has no sound-analysis filters, but it has this writer
/// (`ao=pcm`). The picture is not decoded (`vid=no`) and an HLS stream gives its lowest quality (`hls-bitrate=min`), so
/// a few minutes cost a few megabytes.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart';

import '../app_log.dart';
import '../mpv_engines.dart';
import 'audio_print.dart';

/// Decoded sound: [samples] at [printRate] Hz mono, from [start] s of the video's timeline
class Pcm {
  final Int16List samples;
  final double start;

  const Pcm(this.samples, {this.start = 0});

  double get seconds => samples.length / printRate;
}

/// Decodes [length] seconds from [start] of [url] into [printRate] Hz mono samples; a negative [start] counts from the
/// end: the last −[start] seconds, to the very end. Null when it failed
typedef PcmDecoder = Future<Pcm?> Function(String url, {Map<String, String> headers, double start, double length});

class AudioProbe {
  AudioProbe._();

  /// One at a time: two hidden players would only race each other for the network
  static Future<void> _queue = Future<void>.value();

  static Future<Pcm?> decode(String url, {Map<String, String> headers = const {}, double start = 0, double length = 240}) {
    final run = _queue.then((_) => _decode(url, headers: headers, start: start, length: length));
    _queue = run.then((_) {}, onError: (_) {});
    return run;
  }

  static Future<Pcm?> _decode(String url, {required Map<String, String> headers, required double start, required double length}) async {
    final file = File('${Directory.systemTemp.path}${Platform.pathSeparator}miki_listen_${DateTime.now().microsecondsSinceEpoch}.pcm');
    final watch = Stopwatch()..start();
    // From the end the piece runs to the end of the file (mpv's negative `start`, no `end`) and begins where mpv seeks
    // to, exactly: the video's length less −[start]. (Not the length less what was heard: a stream's sound may run on
    // for seconds after its picture — Moon's UA MAX episode by 4 s — which would put every time found in it that early)
    final fromEnd = start < 0;
    double? total;
    Player? player;
    StreamSubscription<Duration>? lengths;
    try {
      player = Player(configuration: const PlayerConfiguration(title: 'listen', logLevel: MPVLogLevel.error, bufferSize: 8 * 1024 * 1024));
      MpvEngines.track(player);
      lengths = player.stream.duration.listen((d) {
        if (d > Duration.zero) total = d.inMilliseconds / 1000;
      });
      final dynamic p = player.platform;
      for (final (k, v) in const [
        ('vid', 'no'),
        ('sid', 'no'),
        ('ao', 'pcm'),
        ('ao-pcm-waveheader', 'no'),
        ('audio-samplerate', '$printRate'),
        ('audio-channels', 'mono'),
        ('audio-format', 's16'),
        ('untimed', 'yes'),
        ('hls-bitrate', 'min'),
        ('volume', '100'),
        ('mute', 'no'),
        ('ytdl', 'no'),
      ]) {
        await p.setProperty(k, v);
      }
      await p.setProperty('ao-pcm-file', file.path);
      final done = player.stream.completed.firstWhere((c) => c).timeout(const Duration(seconds: 150));
      await player.open(
        Media(
          url,
          httpHeaders: headers.isEmpty ? null : headers,
          start: Duration(milliseconds: (start * 1000).round()),
          end: fromEnd ? null : Duration(milliseconds: ((start + length) * 1000).round()),
        ),
      );
      await done;
      final d = player.state.duration;
      if (d > Duration.zero) total = d.inMilliseconds / 1000;
    } catch (e) {
      AppLog.w('пропуск', 'звук не розібрано: $e');
    } finally {
      await lengths?.cancel();
      try {
        if (player != null) {
          unawaited(MpvEngines.release(player));
          await player.dispose();
        }
      } catch (_) {}
    }
    try {
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      await file.delete();
      if (bytes.length < printRate * 2 * 5) return null;
      final samples = Int16List.view(bytes.buffer, bytes.offsetInBytes, bytes.length ~/ 2);
      final heard = samples.length / printRate;
      var at = start;
      if (fromEnd) {
        final t = total;
        if (t == null) {
          AppLog.w('пропуск', 'кінець серії не розібрано: тривалість невідома');
          return null;
        }
        at = math.max(0, t + start);
      }
      AppLog.i('пропуск', 'звук для аналізу${fromEnd ? ' (кінець)' : ''}: ${heard.toStringAsFixed(0)} с за ${watch.elapsedMilliseconds} мс');
      return Pcm(samples, start: at);
    } catch (e) {
      AppLog.w('пропуск', 'файл звуку не прочитано: $e');
      return null;
    }
  }
}
