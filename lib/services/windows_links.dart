/// `miki://…` links on Windows: the app is the protocol's handler (registered for the user on each start, pointing to
/// this very exe), and runs once — a link opened while it runs goes to the running app (windows/runner: a second
/// start hands it over with WM_COPYDATA, the window passes it here on the `miki_miki/links` channel).
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'app_log.dart';
import 'deep_links.dart';

class WindowsLinks {
  WindowsLinks._();

  static const MethodChannel _channel = MethodChannel('miki_miki/links');

  /// [args]: the start's command line (the link, when the app was started by one)
  static void start(List<String> args) {
    if (!Platform.isWindows) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'deepLink' && call.arguments is String) DeepLinks.handle(call.arguments as String);
      return null;
    });
    final link = args.where((a) => a.startsWith('${DeepLinks.scheme}://')).firstOrNull;
    if (link != null) Future<void>.delayed(const Duration(milliseconds: 900), () => DeepLinks.handle(link));
    unawaited(register());
  }

  /// HKCU\Software\Classes\miki → this exe: no admin rights, the user's own
  static Future<void> register() async {
    final exe = Platform.resolvedExecutable;
    const key = r'HKCU\Software\Classes\miki';
    Future<void> reg(List<String> a) async {
      final r = await Process.run('reg', ['add', ...a, '/f']);
      if (r.exitCode != 0) throw '${r.stderr}'.trim();
    }

    try {
      final now = await Process.run('reg', ['query', '$key\\shell\\open\\command', '/ve']);
      if (now.exitCode == 0 && '${now.stdout}'.contains(exe)) return;
      await reg([key, '/ve', '/d', 'URL:Miki Miki']);
      await reg([key, '/v', 'URL Protocol', '/d', '']);
      await reg(['$key\\DefaultIcon', '/ve', '/d', '"$exe",0']);
      await reg(['$key\\shell\\open\\command', '/ve', '/d', '"$exe" "%1"']);
      AppLog.i('посилання', 'miki:// відкриває цей застосунок');
    } catch (e) {
      AppLog.w('посилання', 'miki:// не зареєстровано: $e');
    }
  }
}
