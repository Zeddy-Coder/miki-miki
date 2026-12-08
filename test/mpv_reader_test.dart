import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:miki_miki/services/app_log.dart';
import 'package:miki_miki/services/mpv_reader.dart';
import 'package:miki_miki/services/player_diagnostics.dart';

/// A stand-in for libmpv: `mpv_get_property_string` answers `handle:name`, nothing for `missing`, and for `slowN`
/// first sleeps N ms — a decoder that holds mpv's core thread
const _fakeLibmpv = r'''
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

char *mpv_get_property_string(void *ctx, const char *name) {
  if (strcmp(name, "missing") == 0) return NULL;
  if (strncmp(name, "slow", 4) == 0) {
    long ms = atol(name + 4);
    struct timespec ts = {ms / 1000, (ms % 1000) * 1000000L};
    while (nanosleep(&ts, &ts) == -1 && errno == EINTR) {}  // the Dart VM's signals cut sleeps short
  }
  char *out = malloc(256);
  snprintf(out, 256, "%ld:%s", (long)ctx, name);
  return out;
}

void mpv_free(void *data) { free(data); }
''';

/// The engine's properties as a platform answers them directly (tests, other platforms)
class _Platform extends Fake implements PlatformPlayer {
  final Map<String, String> values = {};
  final List<List<String>> commands = [];

  Future<String> getProperty(String name) async => values[name] ?? '';

  Future<void> command(List<String> args) async => commands.add(args);
}

class _Player extends Fake implements Player {
  _Player(this.platform);

  @override
  final PlatformPlayer? platform;

  @override
  PlayerState get state => const PlayerState();
}

/// A reader whose engine has been silent for [silent]
class _Silent extends MpvReader {
  Duration silent = Duration.zero;

  @override
  Duration get stalledFor => silent;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('читання властивостей mpv поза головним потоком', () {
    String? library;

    setUpAll(() async {
      final cc = Platform.isLinux || Platform.isMacOS ? await _which('cc') : null;
      if (cc == null) return;
      final dir = await Directory.systemTemp.createTemp('fake_libmpv');
      final src = File('${dir.path}/fake.c')..writeAsStringSync(_fakeLibmpv);
      final out = '${dir.path}/libfakempv.so';
      final r = await Process.run(cc, ['-shared', '-fPIC', '-o', out, src.path]);
      if (r.exitCode == 0) library = out;
    });

    test('допоміжний ізолят читає libmpv: значення по порядку, відсутнє — null', () async {
      if (library == null) return markTestSkipped('немає компілятора C');
      final reader = MpvReader(library: library);
      expect(await reader.read(42, ['a', 'missing', 'b/c']), ['42:a', null, '42:b/c']);
      expect(reader.stalledFor, Duration.zero);
    });

    test('рушій завис — читання повертає порожньо по тайм-ауту, наступні не стають у чергу, а відповідь знімає «завис»', () async {
      if (library == null) return markTestSkipped('немає компілятора C');
      final reader = MpvReader(library: library, timeout: const Duration(milliseconds: 300), busyAfter: const Duration(milliseconds: 100));
      expect(await reader.read(1, ['warm']), ['1:warm']);

      final clock = Stopwatch()..start();
      expect(await reader.read(1, ['slow1500', 'x']), [null, null]);
      expect(clock.elapsedMilliseconds, lessThan(1000), reason: 'виклик не чекає рушія');
      expect(reader.stalledFor, greaterThan(const Duration(milliseconds: 250)));

      clock.reset();
      expect(await reader.read(1, ['y']), [null], reason: 'рушій зайнятий — у чергу за завислим не ставимо');
      expect(clock.elapsedMilliseconds, lessThan(100));

      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(reader.stalledFor, Duration.zero, reason: 'рушій відповів');
      expect(await reader.read(1, ['z']), ['1:z']);
    });

    test('libmpv не відкривається — читач вимикається, далі читають напряму', () async {
      final reader = MpvReader(library: '/немає/libmpv.so');
      expect(reader.enabled, isTrue);
      expect(await reader.read(1, ['a']), isNull);
      expect(reader.enabled, isFalse);
    });

    test('без справжнього рушія — напряму через платформу; порожнє значення — null', () async {
      final platform = _Platform()..values.addAll({'avsync': '0.01', 'hwdec-current': ''});
      final player = _Player(platform);
      expect(await MpvProps.read(player, ['avsync', 'hwdec-current', 'nothing']), ['0.01', null, null]);
      expect(await MpvProps.get(player, 'avsync'), '0.01');
      expect(await MpvProps.read(_Player(null), ['avsync']), [null]);
    });

    test('запис — асинхронна команда set; платформа без команд не падає', () {
      final platform = _Platform();
      MpvProps.set(_Player(platform), 'hwdec', 'no');
      expect(platform.commands, [
        ['set', 'hwdec', 'no'],
      ]);
      MpvProps.set(_Player(_Bare()), 'hwdec', 'no');
    });
  });

  group('рушій не відповідає', () {
    late _Silent reader;
    late MpvReader before;
    final calls = <bool>[];

    setUp(() {
      AppLog.instance = AppLog();
      before = MpvProps.reader;
      reader = _Silent();
      MpvProps.reader = reader;
      calls.clear();
    });
    tearDown(() => MpvProps.reader = before);

    test('мовчання від порогу — один запис і одне сповіщення; відповів — ще по одному', () async {
      final diag = PlayerDiagnostics(_Player(_Platform()), onStall: calls.add);
      reader.silent = const Duration(seconds: 2);
      await diag.sample();
      expect(calls, isEmpty, reason: 'дві секунди — ще не завис');

      reader.silent = const Duration(seconds: 5);
      await diag.sample();
      reader.silent = const Duration(seconds: 8);
      await diag.sample();
      expect(calls, [true]);

      reader.silent = Duration.zero;
      await diag.sample();
      expect(calls, [true, false]);
      final lines = [for (final e in AppLog.instance.entries) if (e.tag == 'плеєр') e.message];
      expect(lines, hasLength(2));
      expect(lines.first, contains('рушій mpv не відповідає 5 с'));
      expect(lines.last, contains('знову відповідає'));
    });
  });
}

class _Bare extends Fake implements PlatformPlayer {}

Future<String?> _which(String name) async {
  try {
    final r = await Process.run('which', [name]);
    final path = (r.stdout as String).trim();
    return r.exitCode == 0 && path.isNotEmpty ? path : null;
  } catch (_) {
    return null;
  }
}
