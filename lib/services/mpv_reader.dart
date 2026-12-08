import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:media_kit/media_kit.dart';

/// Reads mpv's properties on a helper isolate, so a busy or stuck engine never holds up the app's main thread.
///
/// A synchronous libmpv call (`mpv_get_property`) waits until mpv's core thread is free. On Android Flutter runs Dart
/// on the app's main thread, and mpv decodes video on its core thread: a hardware decoder that stops answering
/// (FFmpeg's MediaCodec wrapper then loops forever, seen on a Pixel 8 Pro after the app slept in the background) froze
/// the whole app on the next read. Here only the helper waits: the caller gets nulls after [timeout], and [stalledFor]
/// says how long the engine has been silent.
class MpvReader {
  MpvReader({this.library, this.timeout = const Duration(seconds: 2), this.busyAfter = const Duration(milliseconds: 500)});

  /// The app's reader: on Android, where the main thread is at stake; elsewhere reads go straight to the engine
  static final MpvReader instance = MpvReader(library: Platform.isAndroid ? 'libmpv.so' : null);

  /// libmpv as the helper opens it (media_kit has already loaded it); null — the reader is off
  final String? library;

  /// How long a caller waits for an answer
  final Duration timeout;

  /// A read unanswered for longer marks the engine busy: new reads are not queued behind it
  final Duration busyAfter;

  bool _broken = false;
  SendPort? _port;
  Future<SendPort>? _starting;
  int _next = 0;
  final Map<int, Completer<List<String?>?>> _waiting = {};
  final Map<int, DateTime> _sent = {};

  /// The reader can be used (a library is set and the helper could open it)
  bool get enabled => library != null && !_broken;

  /// How long the oldest unanswered read has been waiting (zero — the engine answers)
  Duration get stalledFor {
    if (_sent.isEmpty) return Duration.zero;
    final oldest = _sent.values.reduce((a, b) => a.isBefore(b) ? a : b);
    return DateTime.now().difference(oldest);
  }

  /// Values of [names] of the engine [handle] (`mpv_handle*`); a null value — the property is unavailable. All nulls —
  /// the engine did not answer in time. Null instead of a list — the reader cannot be used, the caller reads directly.
  Future<List<String?>?> read(int handle, List<String> names) async {
    if (!enabled) return null;
    if (stalledFor > busyAfter) return List<String?>.filled(names.length, null);
    final SendPort port;
    try {
      port = await _ensure();
    } catch (_) {
      _broken = true;
      return null;
    }
    final id = _next++;
    final done = Completer<List<String?>?>();
    _waiting[id] = done;
    _sent[id] = DateTime.now();
    port.send([id, library, handle, names]);
    return done.future.timeout(timeout, onTimeout: () => List<String?>.filled(names.length, null));
  }

  Future<SendPort> _ensure() {
    final port = _port;
    if (port != null) return Future.value(port);
    return _starting ??= () async {
      final inbox = ReceivePort();
      final first = Completer<SendPort>();
      inbox.listen((message) {
        if (message is SendPort) {
          first.complete(message);
        } else if (message is List) {
          _answer(message);
        }
      });
      await Isolate.spawn(_readerMain, inbox.sendPort, debugName: 'mpv-reader');
      return _port = await first.future;
    }();
  }

  void _answer(List<Object?> message) {
    final id = message[0] as int;
    _sent.remove(id);
    final done = _waiting.remove(id);
    final values = message[1];
    if (values is! List) {
      // The helper could not open libmpv: from now on the callers read directly
      _broken = true;
      if (done != null && !done.isCompleted) done.complete(null);
      return;
    }
    if (done != null && !done.isCompleted) done.complete(values.cast<String?>());
  }
}

typedef _GetString = Pointer<Utf8> Function(Pointer<Void> ctx, Pointer<Utf8> name);
typedef _FreeNative = Void Function(Pointer<Void> data);
typedef _FreeDart = void Function(Pointer<Void> data);

/// The helper isolate: answers `[id, library, handle, names]` with `[id, values]`, or with `[id, null, error]` when
/// libmpv cannot be opened. It may wait inside libmpv for as long as the engine is busy: that is its whole job.
@pragma('vm:entry-point')
void _readerMain(SendPort out) {
  final inbox = ReceivePort();
  out.send(inbox.sendPort);
  _GetString? get;
  _FreeDart? free;
  inbox.listen((message) {
    final m = message as List;
    final id = m[0] as int;
    if (get == null) {
      try {
        final lib = DynamicLibrary.open(m[1] as String);
        get = lib.lookupFunction<_GetString, _GetString>('mpv_get_property_string');
        free = lib.lookupFunction<_FreeNative, _FreeDart>('mpv_free');
      } catch (e) {
        out.send([id, null, '$e']);
        return;
      }
    }
    final ctx = Pointer<Void>.fromAddress(m[2] as int);
    final values = <String?>[];
    for (final name in (m[3] as List).cast<String>()) {
      final n = name.toNativeUtf8();
      try {
        final v = get!(ctx, n);
        if (v == nullptr) {
          values.add(null);
        } else {
          try {
            values.add(v.toDartString());
          } catch (_) {
            values.add(null); // not UTF-8
          }
          free!(v.cast());
        }
      } finally {
        malloc.free(n);
      }
    }
    out.send([id, values]);
  });
}

/// mpv's properties without holding up the main thread: reads go through [MpvReader], writes are asynchronous `set`
/// commands (media_kit sends commands with `mpv_command_async`).
abstract final class MpvProps {
  /// The reader in use (tests put their own)
  static MpvReader reader = MpvReader.instance;

  /// Values of [names] of [player]'s engine; null — unavailable, empty, or the engine did not answer in time
  static Future<List<String?>> read(Player player, List<String> names) async {
    final dynamic platform = player.platform;
    if (platform == null) return List<String?>.filled(names.length, null);
    if (platform is NativePlayer && reader.enabled) {
      try {
        final values = await reader.read(await player.handle, names);
        if (values != null) return [for (final v in values) (v == null || v.isEmpty) ? null : v];
      } catch (_) {}
    }
    // Straight to the engine: other platforms, tests, or a reader that could not start
    return Future.wait(names.map((name) async {
      try {
        final text = (await platform.getProperty(name))?.toString();
        return (text == null || text.isEmpty) ? null : text;
      } catch (_) {
        return null;
      }
    }));
  }

  /// One property (see [read])
  static Future<String?> get(Player player, String name) async => (await read(player, [name])).first;

  /// Sets [name] to [value] without waiting for the engine: a busy engine applies it when it gets to it
  static void set(Player player, String name, String value) {
    try {
      final dynamic platform = player.platform;
      if (platform == null) return;
      final dynamic sent = platform.command(<String>['set', name, value]);
      if (sent is Future) unawaited(sent.then<void>((_) {}, onError: (Object _) {}));
    } catch (_) {
      // a platform without commands (tests) — nothing to set
    }
  }
}
