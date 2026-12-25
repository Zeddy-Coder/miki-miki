import 'dart:async';

import 'package:miki_miki/services/anime4k_controller.dart';
import 'package:miki_miki/services/json_worker.dart';
import 'package:miki_miki/services/moon_catalog.dart';
import 'package:miki_miki/services/skips/miki_skips.dart';

/// Runs around every test file: big JSON is decoded in place, because a background isolate needs real time while
/// widget tests pump fake time (the background path is covered by `json_worker_test.dart` and the speed tests)
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  JsonWorker.threshold = 1 << 30;
  // The repeated-frames filter: the tests act as the Android build (the only one whose mpv has it)
  Anime4kController.hasDedupFilter = true;
  // MoonAnime's titles: none, unless a test puts its own (the real one would go to the backend)
  MoonCatalog.instance = MoonCatalog(call: (action, fields) async => (200, <String, dynamic>{'items': <Object>[]}));
  // Miki Miki's open base of skips: nothing there, nothing sent (a test puts its own)
  MikiSkips.instance = MikiSkips(call: (m, p, b, w) async => (404, <String, dynamic>{}), signedIn: () => false);
  await testMain();
}
