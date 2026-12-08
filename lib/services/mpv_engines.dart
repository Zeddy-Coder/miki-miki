import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import 'app_log.dart';
import 'system_controls.dart';

/// What closing an orphaned mpv engine takes natively (tests put their own)
abstract class MpvOrphanCloser {
  /// At once: the wakeup callback cleared and the log stopped — nothing calls into the dead isolate any more
  void silence(int handle);

  /// The engine terminated; it may take a while (a hung hardware decoder), so not on the UI thread
  Future<void> terminate(int handle);
}

/// The mpv engines (media_kit's players) of this Flutter engine, told to Android, which keeps them per process.
///
/// An mpv engine lives outside Dart. When an activity finishes and takes its Flutter engine (and isolate) along while
/// the process stays, nobody disposes its players; FFmpeg writes every engine's log to the first mpv engine of the
/// process, whose wakeup callback then calls into the dead isolate — the process went down at the first log line of
/// the next video. A next Flutter engine of the same process asks for these orphans at start ([sweep]) and closes
/// them: first silenced, then terminated. Every player is [track]ed when made and [release]d before it is disposed
class MpvEngines {
  MpvEngines._();

  @visibleForTesting
  static MpvOrphanCloser closer = _FfiCloser();

  /// How long start waits for the orphans to go: an idle engine goes at once (and the next one made becomes FFmpeg's
  /// log engine); a stuck one stays with its isolate, silenced
  @visibleForTesting
  static Duration terminateWait = const Duration(seconds: 2);

  /// At start, before any player: the orphans of Flutter engines gone from this process are closed. How many
  static Future<int> sweep() async {
    final r = await SystemControls.mpvOrphans();
    if (r == null) return 0;
    if (r.engine > 1) {
      AppLog.w('процес', 'застосунок запущено вдруге в тому самому процесі (рушій Flutter №${r.engine}): попередній '
          'закрився разом зі своїм вікном, а процес лишився');
    }
    if (r.orphans.isEmpty) return 0;
    for (final h in r.orphans) {
      closer.silence(h);
    }
    AppLog.w('плеєр', 'від попереднього запуску лишилися рушії mpv (${r.orphans.length}): заглушено, закриваю');
    try {
      await Future.wait([for (final h in r.orphans) closer.terminate(h)]).timeout(terminateWait);
      AppLog.i('плеєр', 'залишені рушії mpv закрито');
    } on TimeoutException {
      AppLog.w('плеєр', 'залишені рушії mpv не закрилися за ${terminateWait.inSeconds} с: лишаю їх заглушеними');
    } catch (e) {
      AppLog.w('плеєр', 'залишені рушії mpv не закрилися: $e');
    }
    return r.orphans.length;
  }

  /// A player just made: its engine is this Flutter engine's
  static void track(Player player) {
    unawaited(player.handle.then(SystemControls.mpvOpened).catchError((Object _) {}));
  }

  /// Before a player is disposed: media_kit closes its engine itself
  static Future<void> release(Player player) async {
    try {
      await SystemControls.mpvClosed(await player.handle);
    } catch (_) {}
  }
}

class _FfiCloser implements MpvOrphanCloser {
  static const String _lib = 'libmpv.so';

  @override
  void silence(int handle) {
    final lib = DynamicLibrary.open(_lib);
    final ctx = Pointer<Void>.fromAddress(handle);
    lib.lookupFunction<Void Function(Pointer<Void>, Pointer<Void>, Pointer<Void>), void Function(Pointer<Void>, Pointer<Void>, Pointer<Void>)>(
      'mpv_set_wakeup_callback',
    )(ctx, nullptr, nullptr);
    final no = 'no'.toNativeUtf8();
    try {
      lib.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Utf8>), int Function(Pointer<Void>, Pointer<Utf8>)>('mpv_request_log_messages')(ctx, no);
    } finally {
      malloc.free(no);
    }
  }

  @override
  Future<void> terminate(int handle) => Isolate.run(() {
        DynamicLibrary.open(_lib).lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('mpv_terminate_destroy')(
          Pointer<Void>.fromAddress(handle),
        );
      });
}
