import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/services/anime4k_controller.dart';
import 'package:miki_miki/services/anime4k_service.dart';
import 'package:miki_miki/services/osd_message.dart';
import 'package:miki_miki/services/storage_service.dart';

/// Parses the official Anime4K input.conf: `CTRL+N … set "~~/shaders/a.glsl;~~/shaders/b.glsl"`
Map<int, List<String>> parseOfficial(String path) {
  final out = <int, List<String>>{};
  final re = RegExp(r'^CTRL\+(\d)\s+no-osd change-list glsl-shaders set "([^"]+)"');
  for (final line in File(path).readAsLinesSync()) {
    final m = re.firstMatch(line.trim());
    if (m == null) continue;
    out[int.parse(m.group(1)!)] = m.group(2)!.split(';').map((p) => p.replaceFirst('~~/shaders/', '')).toList();
  }
  return out;
}

class Rig {
  Rig() {
    controller = Anime4kController(
      command: (args) async {
        if (failCommands) throw StateError('mpv відхилив команду');
        commands.add(args);
      },
      osd: (message, {duration}) => osd.add(message),
    );
  }

  late final Anime4kController controller;
  final List<List<String>> commands = [];
  final List<OsdMessage> osd = [];
  bool failCommands = false;

  List<List<String>> get glsl => commands.where((a) => a.length > 1 && a[1] == 'glsl-shaders').toList();

  /// Files from the last `set` command
  List<String> get lastChain {
    final set = glsl.lastWhere((a) => a[2] == 'set');
    return set[3].split(Platform.isWindows ? ';' : ':').map((p) => p.split('/').last).toList();
  }
}

void main() {
  test('на ПК (mpv без mpdecimate) фільтр повторів кадрів навіть не пробується', () {
    Anime4kController.hasDedupFilter = false;
    addTearDown(() => Anime4kController.hasDedupFilter = true);
    final sent = <List<String>>[];
    final c = Anime4kController(command: (args) async => sent.add(args), osd: (message, {duration}) {});
    expect(c.dedupMissing, isTrue);
    expect(sent.where((a) => a.join(' ').contains('mpdecimate')), isEmpty);
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  group('ланцюжки шейдерів', () {
    final official = {
      Anime4kQuality.fast: parseOfficial('test/data/official_fast.conf'),
      Anime4kQuality.hq: parseOfficial('test/data/official_hq.conf'),
    };

    test('офіційні конфіги прочитані (6 режимів на якість)', () {
      for (final q in Anime4kQuality.values) {
        expect(official[q]!.keys.toSet(), {1, 2, 3, 4, 5, 6}, reason: q.name);
      }
    });

    for (final q in Anime4kQuality.values) {
      for (final m in Anime4kMode.values) {
        test('${m.title} (${q.label}) збігається з офіційним input.conf', () {
          expect(Anime4kService.chain(m, q), official[q]![m.digit]);
        });
      }
    }

    test('усі шейдери ланцюжків є серед assets, і лише вони', () {
      final dir = Directory('assets/shaders/anime4k');
      final onDisk = dir.listSync().whereType<File>().map((f) => f.uri.pathSegments.last).where((n) => n.endsWith('.glsl')).toSet();
      expect(Anime4kService.allShaderFiles.difference(onDisk), isEmpty, reason: 'у збірці немає файлів');
      expect(onDisk.difference(Anime4kService.allShaderFiles), isEmpty, reason: 'зайві файли в assets');
      expect(File('assets/shaders/anime4k/LICENSE.txt').existsSync(), isTrue);
    });

    test('шейдери не порожні й починаються з директив mpv', () {
      for (final name in Anime4kService.allShaderFiles) {
        final text = File('assets/shaders/anime4k/$name').readAsStringSync();
        expect(text, contains('//!HOOK'), reason: name);
        expect(text.length, greaterThan(500), reason: name);
      }
    });

    test('режими з другим проходом позначені як такі, що потребують апскейлу', () {
      expect(Anime4kMode.values.where((m) => m.needsUpscale), [Anime4kMode.aa, Anime4kMode.bb, Anime4kMode.ca]);
    });

    test('цифри режимів 1…6 і розбір збережених значень', () {
      expect(Anime4kMode.values.map((m) => m.digit), [1, 2, 3, 4, 5, 6]);
      expect(Anime4kMode.parse('bb'), Anime4kMode.bb);
      expect(Anime4kMode.parse('сміття'), Anime4kMode.a);
      expect(Anime4kMode.parse(null), Anime4kMode.a);
      expect(Anime4kQuality.parse('hq'), Anime4kQuality.hq);
      expect(Anime4kQuality.parse(''), Anime4kQuality.fast);
    });

    test('розпізнавання помилок шейдера в логах mpv', () {
      expect(Anime4kService.looksLikeShaderFailure('error', 'Failed to compile shader: Anime4K_Restore'), isTrue);
      expect(Anime4kService.looksLikeShaderFailure('fatal', 'GLSL error'), isTrue);
      expect(Anime4kService.looksLikeShaderFailure('warn', 'shader warning'), isFalse);
      expect(Anime4kService.looksLikeShaderFailure('error', 'audio device lost'), isFalse);
    });
  });

  group('розпакування і підключення', () {
    test('apply розпаковує файли й викликає change-list set з усіма шляхами', () async {
      final commands = <List<String>>[];
      final err = await Anime4kService.apply((a) async => commands.add(a), Anime4kMode.c, Anime4kQuality.hq);
      expect(err, isNull);
      expect(commands, hasLength(1));
      final cmd = commands.single;
      expect(cmd.sublist(0, 3), ['change-list', 'glsl-shaders', 'set']);

      final sep = Platform.isWindows ? ';' : ':';
      final files = cmd[3].split(sep);
      expect(files.map((p) => p.split('/').last).toList(), Anime4kService.chain(Anime4kMode.c, Anime4kQuality.hq));
      for (final f in files) {
        expect(f.contains('\\'), isFalse, reason: 'шляхи мають бути з прямими слешами');
        final file = File(f);
        expect(file.existsSync(), isTrue, reason: f);
        // The unpacked file is identical to the original from assets
        final name = f.split('/').last;
        expect(file.readAsBytesSync(), File('assets/shaders/anime4k/$name').readAsBytesSync(), reason: name);
      }
    });

    test('пошкоджений файл від попереднього запуску замінюється оригіналом', () async {
      const name = 'Anime4K_Restore_CNN_Soft_VL.glsl';
      final dir = Anime4kService.shaderDir..createSync(recursive: true);
      File('${dir.path}/$name').writeAsBytesSync([1, 2, 3]);
      final paths = await Anime4kService.ensureExtracted([name]);
      expect(File(paths.single).readAsBytesSync(), File('assets/shaders/anime4k/$name').readAsBytesSync());
    });

    test('видалений під час роботи файл розпаковується знову', () async {
      final commands = <List<String>>[];
      await Anime4kService.apply((a) async => commands.add(a), Anime4kMode.a, Anime4kQuality.fast);
      final path = commands.last[3].split(Platform.isWindows ? ';' : ':').first;
      final original = File(path).readAsBytesSync();
      File(path).deleteSync();
      await Anime4kService.apply((a) async => commands.add(a), Anime4kMode.a, Anime4kQuality.fast);
      expect(File(path).existsSync(), isTrue);
      expect(File(path).readAsBytesSync(), original);
    });

    test('відхилена команда повертає зрозумілу помилку', () async {
      final err = await Anime4kService.apply((a) async => throw StateError('boom'), Anime4kMode.a, Anime4kQuality.fast);
      expect(err, isNotNull);
      expect(err, contains('Рушій відхилив'));
    });

    test('clear надсилає change-list glsl-shaders clr і не кидає помилок', () async {
      final commands = <List<String>>[];
      await Anime4kService.clear((a) async => commands.add(a));
      expect(commands.single, ['change-list', 'glsl-shaders', 'clr', '']);
      await Anime4kService.clear((a) async => throw StateError('boom'));
    });
  });

  group('Anime4kController', () {
    Future<void> settled(Rig r, [int count = 1]) async {
      for (var i = 0; i < 200 && r.glsl.length < count; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    test('вимкнений Anime4K не чіпає шейдери з mpv.conf користувача', () async {
      final r = Rig();
      await r.controller.syncToEngine();
      r.controller.onVideoHeight(1080);
      r.controller.onFileChanged();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(r.commands, isEmpty);
      expect(r.controller.summary, 'Вимкнено');
    });

    test('setMode вмикає, застосовує ланцюжок і показує сповіщення з клавішами', () async {
      final r = Rig();
      await r.controller.setMode(Anime4kMode.bb);
      expect(r.controller.enabled, isTrue);
      expect(r.controller.active, isTrue);
      expect(r.lastChain, Anime4kService.chain(Anime4kMode.bb, Anime4kQuality.fast));
      expect(r.osd.last.title, 'Anime4K');
      expect(r.osd.last.detail, 'Режим B+B (Fast)');
      expect(r.osd.last.keys, ['Ctrl', '5']);
      expect(r.controller.summary, 'Режим B+B · Fast');
    });

    test('міні-плеєр / PiP: шейдери знімаються на час малого вікна й повертаються, налаштування не змінюється', () async {
      final r = Rig();
      await r.controller.setMode(Anime4kMode.a);
      expect(r.controller.active, isTrue);
      r.osd.clear();

      await r.controller.setSuspended(true);
      expect(r.controller.active, isFalse, reason: 'у малому вікні шейдери не працюють');
      expect(r.controller.enabled, isTrue, reason: 'налаштування лишилось увімкненим');
      expect(r.glsl.last[2], 'clr', reason: 'у mpv очищено glsl-shaders');
      expect(r.osd, isEmpty, reason: 'без сповіщення: людина цього не просила');

      final before = r.glsl.length;
      await r.controller.setSuspended(true);
      expect(r.glsl.length, before, reason: 'повторний виклик нічого не робить');

      await r.controller.setSuspended(false);
      expect(r.controller.active, isTrue);
      expect(r.lastChain, Anime4kService.chain(Anime4kMode.a, Anime4kQuality.fast));
    });

    test('призупинення при вимкненому Anime4K не чіпає mpv', () async {
      final r = Rig();
      await r.controller.setSuspended(true);
      await r.controller.setSuspended(false);
      expect(r.commands, isEmpty);
    });

    test('вибір режиму зберігається в налаштуваннях', () async {
      final r = Rig();
      await r.controller.setMode(Anime4kMode.ca);
      expect(StorageService.getAnime4kEnabled(), isTrue);
      expect(StorageService.getAnime4kMode(), 'ca');
      expect(StorageService.getAnime4kQuality(), 'fast');

      final fresh = Rig();
      fresh.controller.load();
      expect(fresh.controller.enabled, isTrue);
      expect(fresh.controller.mode, Anime4kMode.ca);
    });

    test('Ctrl+0: вимкнення скидає шейдери', () async {
      final r = Rig();
      await r.controller.setMode(Anime4kMode.a);
      await r.controller.disable();
      expect(r.controller.enabled, isFalse);
      expect(r.glsl.last, ['change-list', 'glsl-shaders', 'clr', '']);
      expect(r.osd.last.title, 'Anime4K вимкнено');
      expect(r.osd.last.keys, ['Ctrl', '0']);
      expect(r.controller.active, isFalse);
    });

    test('Ctrl+8: перемикач повертає останній режим', () async {
      final r = Rig();
      await r.controller.setMode(Anime4kMode.c);
      await r.controller.toggle();
      expect(r.controller.enabled, isFalse);
      await r.controller.toggle();
      expect(r.controller.enabled, isTrue);
      expect(r.controller.mode, Anime4kMode.c);
      expect(r.lastChain, Anime4kService.chain(Anime4kMode.c, Anime4kQuality.fast));
    });

    test('Ctrl+9: перемикання Fast ⇄ HQ перебудовує ланцюжок', () async {
      final r = Rig();
      await r.controller.setMode(Anime4kMode.a);
      await r.controller.toggleQuality();
      expect(r.controller.quality, Anime4kQuality.hq);
      expect(r.lastChain, Anime4kService.chain(Anime4kMode.a, Anime4kQuality.hq));
      expect(r.osd.last.detail, 'Режим A (HQ)');
      await r.controller.toggleQuality();
      expect(r.lastChain, Anime4kService.chain(Anime4kMode.a, Anime4kQuality.fast));
    });

    test('зміна якості при вимкненому Anime4K лише повідомляє, без команд mpv', () async {
      final r = Rig();
      await r.controller.setQuality(Anime4kQuality.hq);
      expect(r.commands, isEmpty);
      expect(r.osd.last.title, 'Якість Anime4K');
      expect(StorageService.getAnime4kQuality(), 'hq');
    });

    test('команди виконуються по черзі, останній вибір перемагає', () async {
      final r = Rig();
      r.controller.setMode(Anime4kMode.a);
      r.controller.setMode(Anime4kMode.b);
      await r.controller.setMode(Anime4kMode.c);
      expect(r.glsl.where((a) => a[2] == 'set').length, 3);
      expect(r.lastChain, Anime4kService.chain(Anime4kMode.c, Anime4kQuality.fast));
    });

    test('пропуск за роздільністю: 1080p при порозі 1080 → шейдери скинуто', () async {
      final r = Rig();
      await r.controller.configure(enabled: true, mode: Anime4kMode.a, quality: Anime4kQuality.fast, skipHeight: 1080);
      expect(r.controller.skipped, isFalse);
      r.controller.onVideoHeight(1080);
      expect(r.controller.skipped, isTrue);
      await settled(r, 2);
      expect(r.glsl.last, ['change-list', 'glsl-shaders', 'clr', '']);
      expect(r.controller.summary, 'Пропущено (1080p)');
      expect(r.controller.active, isFalse);

      // The next video is 720p: the shaders come back
      r.controller.onVideoHeight(720);
      expect(r.controller.skipped, isFalse);
      await settled(r, 3);
      expect(r.glsl.last[2], 'set');
      expect(r.controller.active, isTrue);
    });

    test('ручний вибір режиму діє попри поріг, до наступного файлу', () async {
      final r = Rig();
      await r.controller.configure(enabled: true, mode: Anime4kMode.a, quality: Anime4kQuality.fast, skipHeight: 1080);
      r.controller.onVideoHeight(2160);
      await settled(r, 2);
      expect(r.controller.skipped, isTrue);

      await r.controller.setMode(Anime4kMode.b);
      expect(r.controller.skipped, isFalse);
      expect(r.glsl.last[2], 'set');

      // The same file: a new height value does not cancel a manual choice
      r.controller.onVideoHeight(2160);
      expect(r.controller.skipped, isFalse);

      // A different file: the threshold applies again
      r.controller.onFileChanged();
      expect(r.controller.skipped, isTrue);
    });

    test('configure без змін не надсилає команд', () async {
      final r = Rig();
      await r.controller.configure(enabled: false, mode: Anime4kMode.a, quality: Anime4kQuality.fast, skipHeight: 0);
      expect(r.commands, isEmpty);
      expect(r.osd, isEmpty);
    });

    test('configure зберігає всі поля й застосовує шейдери', () async {
      final r = Rig();
      await r.controller.configure(enabled: true, mode: Anime4kMode.bb, quality: Anime4kQuality.hq, skipHeight: 1440);
      expect(StorageService.getAnime4kSkipHeight(), 1440);
      expect(r.lastChain, Anime4kService.chain(Anime4kMode.bb, Anime4kQuality.hq));
    });

    test('помилка шейдера в логах mpv одразу після вмикання вимикає Anime4K', () async {
      final r = Rig();
      await r.controller.setMode(Anime4kMode.a);
      expect(r.controller.active, isTrue);
      r.controller.onEngineLog('error', 'Failed to compile shader Anime4K_Restore_CNN_M: syntax error');
      expect(r.controller.enabled, isFalse);
      expect(r.controller.error, contains('Failed to compile'));
      expect(r.osd.last.isError, isTrue);
      await settled(r, 2);
      expect(r.glsl.last, ['change-list', 'glsl-shaders', 'clr', '']);
    });

    test('повтори кадрів: фільтр стає перед шейдерами разом із ними й знімається разом з ними', () async {
      final r = Rig();
      List<List<String>> vf() => r.commands.where((c) => c.first == 'vf').toList();
      await r.controller.setMode(Anime4kMode.a);
      expect(vf(), Anime4kService.dedupAdd, reason: 'шейдери застосовано — фільтр додано');
      expect(r.controller.dedupOn, isTrue);
      // MediaCodec's nv12 is converted by mpv itself first: lavfi has no `scale` to do it on Android
      expect(Anime4kService.dedupAdd, [
        ['vf', 'add', '@a4kfmt:format=fmt=yuv420p'],
        ['vf', 'add', '@a4kdedup:lavfi=[mpdecimate=hi=256:lo=128:frac=0.33:max=2]'],
      ]);

      await r.controller.setQuality(Anime4kQuality.hq);
      expect(vf(), hasLength(2), reason: 'інша якість — ті самі фільтри, без повторного додавання');

      await r.controller.setSuspended(true);
      expect(vf().sublist(vf().length - 2), Anime4kService.dedupRemove, reason: 'у малому вікні шейдерів немає — і фільтр ні до чого');
      final removedAt = r.commands.lastIndexOf(Anime4kService.dedupRemove.last);
      expect(r.commands.indexWhere((c) => c.length > 2 && c[2] == 'clr'), greaterThan(removedAt), reason: 'спершу фільтр, потім шейдери');
      await r.controller.setSuspended(false);
      expect(vf().sublist(vf().length - 2), Anime4kService.dedupAdd);

      await r.controller.disable();
      expect(vf().sublist(vf().length - 2), Anime4kService.dedupRemove);
      expect(r.controller.dedupOn, isFalse);
    });

    test('повтори кадрів вимкнено в налаштуваннях: фільтра немає; configure змінює лише його', () async {
      final r = Rig();
      List<List<String>> vf() => r.commands.where((c) => c.first == 'vf').toList();
      await r.controller.configure(enabled: true, mode: Anime4kMode.a, quality: Anime4kQuality.fast, skipHeight: 0, dedup: false);
      expect(vf(), isEmpty);
      expect(StorageService.getAnime4kDedup(), isFalse);
      final shaders = r.glsl.length;

      await r.controller.configure(enabled: true, mode: Anime4kMode.a, quality: Anime4kQuality.fast, skipHeight: 0, dedup: true);
      expect(vf(), Anime4kService.dedupAdd);
      expect(r.glsl.length, shaders, reason: 'шейдери не перезастосовуються');
      expect(r.osd.where((m) => m.title == 'Anime4K').length, 1, reason: 'без зайвого сповіщення');
      await r.controller.configure(enabled: true, mode: Anime4kMode.a, quality: Anime4kQuality.fast, skipHeight: 0, dedup: false);
      expect(vf().sublist(vf().length - 2), Anime4kService.dedupRemove);
    });

    test('mpv без фільтра повторів: Anime4K працює далі, фільтр більше не пробується', () async {
      final r = Rig();
      List<List<String>> vf() => r.commands.where((c) => c.first == 'vf').toList();
      await r.controller.setMode(Anime4kMode.a);
      r.controller.onEngineLog('error', "No such filter: 'mpdecimate'");
      expect(r.controller.dedupMissing, isTrue);
      expect(r.controller.dedupOn, isFalse);
      expect(r.controller.enabled, isTrue, reason: 'самі шейдери не зачеплено');
      expect(r.controller.error, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(vf().sublist(vf().length - 2), Anime4kService.dedupRemove, reason: 'мітки прибрано зі списку mpv');

      await r.controller.setQuality(Anime4kQuality.hq);
      expect(vf().where((c) => c[1] == 'add'), hasLength(2), reason: 'до перезапуску не пробує знову');
      expect(Anime4kService.looksLikeDedupFailure('error', 'Disabling filter a4kdedup because it has failed.'), isTrue);
      expect(Anime4kService.looksLikeDedupFailure('error', 'audio output failed'), isFalse);
    });

    test('відео відставало від звуку: повтори не відкидаються до наступного файлу, налаштування не змінюється', () async {
      final r = Rig();
      List<List<String>> vf() => r.commands.where((c) => c.first == 'vf').toList();
      await r.controller.setMode(Anime4kMode.aa);
      r.osd.clear();
      final shaders = r.glsl.length;

      await r.controller.holdDedup();
      expect(r.controller.dedupHeld, isTrue);
      expect(r.controller.dedupOn, isFalse);
      expect(vf().sublist(vf().length - 2), Anime4kService.dedupRemove);
      expect(r.controller.active, isTrue, reason: 'шейдери працюють далі');
      expect(r.glsl.length, shaders, reason: 'ланцюжок не чіпали');
      expect(r.controller.dedup, isTrue, reason: 'налаштування лишилось');
      expect(StorageService.getAnime4kDedup(), isTrue);
      expect(r.osd, isEmpty, reason: 'про це повідомляє плеєр');

      // PiP and back: the filter does not come back for this file
      await r.controller.setSuspended(true);
      await r.controller.setSuspended(false);
      expect(r.controller.dedupOn, isFalse);

      // The next file: repeats are dropped again
      r.controller.onFileChanged();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(r.controller.dedupHeld, isFalse);
      expect(r.controller.dedupOn, isTrue);
      expect(vf().sublist(vf().length - 2), Anime4kService.dedupAdd);
    });

    test('пристрій не встигав: Anime4K відпочиває до наступного файлу або до вибору режиму', () async {
      final r = Rig();
      await r.controller.setMode(Anime4kMode.aa);
      r.osd.clear();

      await r.controller.rest();
      expect(r.controller.resting, isTrue);
      expect(r.controller.active, isFalse);
      expect(r.controller.enabled, isTrue, reason: 'налаштування не змінюється');
      expect(StorageService.getAnime4kEnabled(), isTrue);
      expect(r.glsl.last[2], 'clr');
      expect(r.controller.dedupOn, isFalse);
      expect(r.controller.summary, 'Призупинено');
      expect(r.osd, isEmpty, reason: 'про це повідомляє плеєр');

      // PiP and back: still resting
      await r.controller.setSuspended(true);
      await r.controller.setSuspended(false);
      expect(r.controller.active, isFalse);

      // A mode chosen by hand brings it back at once
      await r.controller.setMode(Anime4kMode.a);
      expect(r.controller.resting, isFalse);
      expect(r.controller.active, isTrue);
      expect(r.lastChain, Anime4kService.chain(Anime4kMode.a, Anime4kQuality.fast));

      // And the next file does too
      await r.controller.rest();
      final before = r.glsl.length;
      r.controller.onFileChanged();
      await settled(r, before + 1);
      expect(r.controller.active, isTrue);
      expect(r.controller.dedupOn, isTrue);
      expect(r.lastChain, Anime4kService.chain(Anime4kMode.a, Anime4kQuality.fast));
    });

    test('сторонні помилки в логах не вимикають Anime4K', () async {
      final r = Rig();
      await r.controller.setMode(Anime4kMode.a);
      r.controller.onEngineLog('error', 'audio output failed');
      r.controller.onEngineLog('warn', 'shader cache miss');
      expect(r.controller.enabled, isTrue);
    });

    test('рушій відхилив команду: показується помилка, Anime4K не вважається активним', () async {
      final r = Rig()..failCommands = true;
      await r.controller.setMode(Anime4kMode.a);
      expect(r.controller.applied, isFalse);
      expect(r.controller.active, isFalse);
      expect(r.controller.error, isNotNull);
      expect(r.osd.last.isError, isTrue);
    });
  });
}
