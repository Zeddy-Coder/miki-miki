import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/services/mpv_engines.dart';
import 'package:miki_miki/services/system_controls.dart';

class _Closer implements MpvOrphanCloser {
  final List<String> calls = [];
  Completer<void>? hold;

  @override
  void silence(int handle) => calls.add('silence $handle');

  @override
  Future<void> terminate(int handle) async {
    calls.add('terminate $handle');
    if (hold != null) await hold!.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const system = MethodChannel('miki_miki/system');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late List<String> platform;
  Object? Function(MethodCall call) answer = (_) => null;
  late _Closer closer;

  setUp(() {
    calls = [];
    platform = [];
    answer = (_) => null;
    closer = _Closer();
    MpvEngines.closer = closer;
    SystemControls.debugEnabled = true;
    messenger.setMockMethodCallHandler(system, (call) async {
      calls.add(call);
      final a = answer(call);
      if (a is Exception) throw a;
      return a;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      platform.add(call.method);
      return null;
    });
    addTearDown(() {
      SystemControls.debugEnabled = false;
      messenger.setMockMethodCallHandler(system, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
  });

  group('«Назад» на головній', () {
    test('Android згортає застосунок, як «Додому»: вікно й рушій Flutter лишаються', () async {
      answer = (c) => c.method == 'moveToBack' ? true : null;
      await SystemControls.leaveApp();
      expect(calls.map((c) => c.method), ['moveToBack']);
      expect(platform, isNot(contains('SystemNavigator.pop')));
    });

    test('Android відмовив або метода нема: закривається, як раніше', () async {
      answer = (c) => c.method == 'moveToBack' ? false : null;
      await SystemControls.leaveApp();
      expect(platform, contains('SystemNavigator.pop'));

      platform.clear();
      answer = (_) => MissingPluginException();
      await SystemControls.leaveApp();
      expect(platform, contains('SystemNavigator.pop'));
    });
  });

  group('рушії mpv, залишені попереднім рушієм Flutter того ж процесу', () {
    test('перший запуск у процесі: нічого не чіпає', () async {
      answer = (c) => c.method == 'mpvOrphans' ? {'engine': 1, 'orphans': <int>[]} : null;
      expect(await MpvEngines.sweep(), 0);
      expect(closer.calls, isEmpty);
    });

    test('сироти: спершу всі заглушено (жодних викликів у мертвий ізолят), потім закрито', () async {
      answer = (c) => c.method == 'mpvOrphans' ? {'engine': 2, 'orphans': [11, 22]} : null;
      expect(await MpvEngines.sweep(), 2);
      expect(closer.calls, ['silence 11', 'silence 22', 'terminate 11', 'terminate 22']);
    });

    test('рушій завис і не закривається: запуск чекає недовго, а він лишається заглушеним', () async {
      final wait = MpvEngines.terminateWait;
      MpvEngines.terminateWait = const Duration(milliseconds: 50);
      addTearDown(() => MpvEngines.terminateWait = wait);
      closer.hold = Completer<void>();
      answer = (c) => c.method == 'mpvOrphans' ? {'engine': 3, 'orphans': [7]} : null;
      expect(await MpvEngines.sweep(), 1);
      expect(closer.calls, ['silence 7', 'terminate 7']);
    });

    test('поза Android (канал мовчить): нічого', () async {
      expect(await MpvEngines.sweep(), 0);
      expect(closer.calls, isEmpty);
    });

    test('канал: відкриті й закриті рушії', () async {
      await SystemControls.mpvOpened(0x7a00001000);
      await SystemControls.mpvClosed(0x7a00001000);
      expect(calls.map((c) => c.method), ['mpvOpened', 'mpvClosed']);
      expect(calls.map((c) => c.arguments), [
        {'handle': 0x7a00001000},
        {'handle': 0x7a00001000},
      ]);
    });
  });
}
