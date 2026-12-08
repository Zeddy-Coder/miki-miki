import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../constants/app_identity.dart';
import 'mpv_engines.dart';

/// Video thumbnails: a disk cache + background frame generation for files
/// that have no thumbnail yet.
///
/// Use in widgets: [watch] returns a [ValueNotifier] with the path to the
/// image (null until it exists). If the cache is empty, the thumbnail is put
/// in the generation queue and the notifier updates when it is ready.
/// Every [watch] has a paired [unwatch] (see AppMediaThumbnail).
class ThumbnailService {
  static const int thumbWidth = 480;
  static const int thumbHeight = 270;

  static String? _cacheDir;
  static final Map<String, String> _memoryCache = {};
  static final Map<String, ValueNotifier<String?>> _notifiers = {};
  static final Map<String, int> _refs = {};
  static final Set<String> _failed = {};
  static final Queue<String> _queue = Queue<String>();
  static String? _current;
  static bool _working = false;
  static DateTime _holdUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// Defers the start of background generation (so as not to drag a heavy mpv start during UI animations)
  static void holdFor(Duration d) {
    final until = DateTime.now().add(d);
    if (until.isAfter(_holdUntil)) _holdUntil = until;
  }

  static void _log(String msg) => debugPrint('[Thumb] $msg');

  static Future<void> init() async {
    _ensureDir();
  }

  /// Synchronously creates the cache folder on first access (does not depend on main(),
  /// so it works after hot reload too).
  static String? _ensureDir() {
    if (_cacheDir != null) return _cacheDir;
    try {
      String basePath;
      if (Platform.isWindows) {
        final appData = Platform.environment['APPDATA'] ?? Platform.environment['USERPROFILE'] ?? '.';
        basePath = '$appData\\${AppIdentity.dataDirName}\\thumbnails';
      } else {
        basePath = '${Directory.systemTemp.path}/${AppIdentity.dataDirName}/thumbnails';
      }
      Directory(basePath).createSync(recursive: true);
      _cacheDir = basePath;
      _log('cache dir: $basePath');
    } catch (e) {
      _log('cache dir FAILED: $e');
    }
    return _cacheDir;
  }

  // ── Keys and paths ─────────────────────────────────────────────────────────

  /// Local file path or null for network streams
  static String? _localPath(String uri) {
    final lower = uri.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://') || lower.startsWith('rtmp') || lower.startsWith('rtsp')) {
      return null;
    }
    if (lower.startsWith('file://')) {
      try {
        return Uri.parse(uri).toFilePath();
      } catch (_) {
        return null;
      }
    }
    return uri;
  }

  /// File fingerprint: path + size, so the thumbnail updates if the file is replaced
  static String _fingerprint(String uri) {
    final path = _localPath(uri);
    if (path != null) {
      try {
        final f = File(path);
        if (f.existsSync()) return '$uri|${f.lengthSync()}';
      } catch (_) {}
    }
    return uri;
  }

  /// A 64-bit hash stable between launches (String.hashCode is not suitable for that)
  static String _key(String s) {
    int h1 = 0x811c9dc5;
    int h2 = 0x9747b28c;
    for (final u in s.codeUnits) {
      h1 = ((h1 ^ u) * 0x01000193) & 0xFFFFFFFF;
      h2 = (((h2 + u) * 0x85ebca6b) ^ (h2 >> 13)) & 0xFFFFFFFF;
    }
    return h1.toRadixString(16).padLeft(8, '0') + h2.toRadixString(16).padLeft(8, '0');
  }

  static String? _fileFor(String uri) {
    final dir = _ensureDir();
    if (dir == null) return null;
    final sep = Platform.isWindows ? '\\' : '/';
    return '$dir$sep${_key(_fingerprint(uri))}.png';
  }

  // ── Cache ────────────────────────────────────────────────────────────────

  static String? getCachedThumbnail(String uri) {
    final mem = _memoryCache[uri];
    if (mem != null) return mem;

    final path = _fileFor(uri);
    if (path == null) return null;
    final file = File(path);
    if (file.existsSync() && file.lengthSync() > 0) {
      _memoryCache[uri] = path;
      return path;
    }
    return null;
  }

  // ── Subscription from widgets ───────────────────────────────────────────────

  static ValueNotifier<String?> watch(String uri) {
    final notifier = _notifiers.putIfAbsent(uri, () => ValueNotifier<String?>(getCachedThumbnail(uri)));
    _refs[uri] = (_refs[uri] ?? 0) + 1;

    if (notifier.value == null && !_failed.contains(uri) && _current != uri && !_queue.contains(uri)) {
      final path = _localPath(uri);
      if (path != null && File(path).existsSync()) {
        _log('queue: $path');
        _queue.add(uri);
        _pump();
      } else {
        _log('skip (not a local existing file): $uri');
      }
    }
    return notifier;
  }

  static void unwatch(String uri) {
    final left = (_refs[uri] ?? 1) - 1;
    if (left <= 0) {
      _refs.remove(uri);
      // Nobody is looking any more: if generation has not started, remove it from the queue
      if (_current != uri) _queue.remove(uri);
    } else {
      _refs[uri] = left;
    }
  }

  // ── Generation queue (one file at a time) ───────────────────────────────

  static Future<void> _pump() async {
    if (_working) return;
    _working = true;
    try {
      while (_queue.isNotEmpty) {
        final wait = _holdUntil.difference(DateTime.now());
        if (wait > Duration.zero) await Future.delayed(wait);
        if (_queue.isEmpty) break;
        final uri = _queue.removeFirst();
        _current = uri;
        String? out;
        try {
          out = await _generate(uri).timeout(const Duration(seconds: 40));
        } catch (e, st) {
          _log('generate error: $e\n$st');
        }
        _current = null;

        if (out != null) {
          _log('done: $out');
          _memoryCache[uri] = out;
          _notifiers[uri]?.value = out;
        } else {
          _log('FAILED: $uri');
          _failed.add(uri);
        }
      }
    } finally {
      _working = false;
    }
  }

  /// Opens the file in a temporary "headless" player, seeks to ~12% and takes a snapshot.
  static Future<String?> _generate(String uri) async {
    final path = _localPath(uri);
    if (path == null || !File(path).existsSync()) {
      _log('generate: file missing $uri');
      return null;
    }
    if (_ensureDir() == null) {
      _log('generate: no cache dir');
      return null;
    }
    _log('generate start: $path');

    final player = Player(
      configuration: const PlayerConfiguration(
        libass: false,
        bufferSize: 8 * 1024 * 1024,
        logLevel: MPVLogLevel.error,
      ),
    );
    MpvEngines.track(player);
    try {
      final controller = VideoController(
        player,
        configuration: const VideoControllerConfiguration(
          width: thumbWidth,
          height: thumbHeight,
          enableHardwareAcceleration: false,
        ),
      );

      await player.setVolume(0);
      await player.open(Media(uri), play: false);
      _log('opened');

      Duration duration = Duration.zero;
      for (int i = 0; i < 60 && duration == Duration.zero; i++) {
        duration = player.state.duration;
        if (duration == Duration.zero) await Future.delayed(const Duration(milliseconds: 150));
      }
      _log('duration: $duration');
      if (duration == Duration.zero) return null;

      // Not right at the start (a black frame / splash), but no later than 5 minutes
      final ms = (duration.inMilliseconds * 0.12).round().clamp(0, 5 * 60 * 1000).toInt();
      await player.seek(Duration(milliseconds: ms));
      try {
        await controller.waitUntilFirstFrameRendered.timeout(const Duration(seconds: 8));
        _log('first frame rendered');
      } catch (e) {
        _log('first frame wait failed ($e), trying screenshot anyway');
      }
      await Future.delayed(const Duration(milliseconds: 500));

      // Up to 3 attempts: the first frame after a seek may not be ready yet
      for (int attempt = 1; attempt <= 3; attempt++) {
        Uint8List? bytes;
        try {
          bytes = await player.screenshot(format: 'image/png');
        } catch (e) {
          _log('screenshot attempt $attempt threw: $e');
        }
        if (bytes != null && bytes.isNotEmpty) {
          _log('screenshot ok: ${bytes.length} bytes');
          return await _saveResized(uri, bytes);
        }
        _log('screenshot attempt $attempt returned null');
        await Future.delayed(const Duration(milliseconds: 700));
      }
      return null;
    } finally {
      unawaited(MpvEngines.release(player));
      await player.dispose();
    }
  }

  /// Scales the frame down to [thumbWidth] and saves it to the cache as a PNG
  static Future<String?> _saveResized(String uri, Uint8List bytes) async {
    final outPath = _fileFor(uri);
    if (outPath == null) return null;
    try {
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: thumbWidth);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      frame.image.dispose();
      codec.dispose();
      if (data == null) return null;
      await File(outPath).writeAsBytes(data.buffer.asUint8List());
      return outPath;
    } catch (e) {
      _log('save/resize failed: $e');
      return null;
    }
  }

  /// Saves a snapshot of the current frame (from the player that is playing now) without decoding the file again.
  static Future<void> saveLiveThumbnail(String uri, Uint8List bytes) async {
    if (bytes.isEmpty) return;
    final out = await _saveResized(uri, bytes);
    _log('live thumbnail ${out != null ? 'saved: $out' : 'FAILED'}');
    if (out != null) {
      _failed.remove(uri);
      _memoryCache[uri] = out;
      _notifiers[uri]?.value = out;
    }
  }
}
