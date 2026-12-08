// Hover audit (a tool, not a check): AUDIT=1 OUT=<dir> flutter test test/hover_audit_test.dart
//
// On a tablet-sized screen (Android, landscape 1280×800) it hovers a stylus over every element that can be tapped and
// compares the pixels inside it before and after. For each screen it writes <name>.png (the screen) and <name>.json
// (each target: where it is, whose widget it is, its text, how much the hover changed: share of pixels, the biggest
// channel step, the mean step). A target whose pixels do not change shows no hover at all.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/services/hikka_images.dart';
import 'package:miki_miki/services/hikka_nav.dart';
import 'package:miki_miki/services/ui_theme_service.dart';
import 'package:miki_miki/services/watch_store.dart';
import 'package:miki_miki/utils/platform_info.dart';
import 'package:miki_miki/widgets/app_hover.dart';
import 'package:miki_miki/widgets/app_settings_dialog.dart';
import 'package:miki_miki/widgets/home_hub.dart';

import 'support/fakes.dart';
import 'support/hikka_fakes.dart';

const String frieren = 'sousou-no-frieren-ad4e3e';
final bool _run = Platform.environment['AUDIT'] == '1';
final String _out = Platform.environment['OUT'] ?? 'preview/hover';
final bool _crops = Platform.environment['CROPS'] == '1';
final Size _screen = Size(
  double.tryParse(Platform.environment['W'] ?? '') ?? 1280,
  double.tryParse(Platform.environment['H'] ?? '') ?? 800,
);
const ValueKey<String> _shot = ValueKey('hover-audit-shot');
final double _dpr = double.tryParse(Platform.environment['DPR'] ?? '') ?? 1;

/// Class names declared in lib/: the owner of a target is the nearest of these above it
final Set<String> _appClasses = () {
  final names = <String>{};
  final re = RegExp(r'^\s*(?:abstract\s+|final\s+|base\s+|sealed\s+)*class\s+(\w+)', multiLine: true);
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
    for (final m in re.allMatches(f.readAsStringSync())) {
      names.add(m.group(1)!);
    }
  }
  return names;
}();

bool _isTap(Widget w) =>
    (w is GestureDetector && (w.onTap != null || w.onTapDown != null || w.onLongPress != null)) ||
    (w is InkResponse && (w.onTap != null || w.onLongPress != null || w.onTapDown != null));

Future<void> load(WidgetTester tester, {int rounds = 24}) async {
  for (int i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<ui.Image> _image(WidgetTester tester) async {
  final ro = tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
  return (await tester.runAsync(() => ro.toImage(pixelRatio: _dpr)))!;
}

Future<Uint8List> _rgba(WidgetTester tester, ui.Image img) async {
  final d = await tester.runAsync(() => img.toByteData(format: ui.ImageByteFormat.rawRgba));
  return d!.buffer.asUint8List();
}

String? _owner(Element e) {
  String? owner;
  e.visitAncestorElements((a) {
    final n = a.widget.runtimeType.toString().split('<').first;
    if (_appClasses.contains(n)) {
      owner = n;
      return false;
    }
    return true;
  });
  return owner;
}

String _label(Element e) {
  String? text;
  String? semantics;
  var icons = 0;
  void walk(Element x) {
    final w = x.widget;
    if (text == null && w is RichText) {
      final t = w.text.toPlainText().trim();
      if (t.isNotEmpty) text = t;
    }
    if (semantics == null && w is Semantics && (w.properties.label ?? '').isNotEmpty) semantics = w.properties.label;
    if (w is Icon || w is CustomPaint) icons++;
    if (text == null) x.visitChildren(walk);
  }

  walk(e);
  final s = text ?? semantics ?? (icons > 0 ? '[значок]' : '[без тексту]');
  return s.length > 48 ? '${s.substring(0, 48)}…' : s;
}

/// Hovers a stylus over every visible target of the current screen and writes the report
Future<void> audit(WidgetTester tester, String name) async {
  final view = Offset.zero & _screen;
  final seen = <String>{};
  final targets = <(String, String?, String, Rect, Rect)>[];
  for (final e in find.byWidgetPredicate(_isTap).evaluate()) {
    final ro = e.renderObject;
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) continue;
    final r = ro.localToGlobal(Offset.zero) & ro.size;
    final vis = r.intersect(view);
    if (vis.width < 6 || vis.height < 6) continue;
    final hit = tester.hitTestOnBinding(vis.center);
    if (!hit.path.any((h) => identical(h.target, ro))) continue;
    final key = '${vis.left.round()},${vis.top.round()},${vis.width.round()},${vis.height.round()}';
    if (!seen.add(key)) continue;
    targets.add((e.widget.runtimeType.toString(), _owner(e), _label(e), r, vis));
  }

  final dir = Directory(_out)..createSync(recursive: true);
  final first = await _image(tester);
  final png = await tester.runAsync(() => first.toByteData(format: ui.ImageByteFormat.png));
  File('${dir.path}/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  final width = first.width;
  first.dispose();

  final report = <Map<String, Object?>>[];
  for (final (widget, owner, label, r, vis) in targets) {
    final beforeImg = await _image(tester);
    final before = await _rgba(tester, beforeImg);
    beforeImg.dispose();
    final g = await tester.createGesture(kind: PointerDeviceKind.stylus);
    await g.addPointer(location: const Offset(-40, -40));
    await g.moveTo(vis.center);
    // The first frame only starts the hover animations (their clock begins there), the second shows them
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final afterImg = await _image(tester);
    final after = await _rgba(tester, afterImg);
    if (_crops) {
      final hovered = await tester.runAsync(() => afterImg.toByteData(format: ui.ImageByteFormat.png));
      File('${dir.path}/${name}_${report.length + 1}.png').writeAsBytesSync(hovered!.buffer.asUint8List());
    }
    afterImg.dispose();
    await g.removePointer();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 360));

    var changed = 0, total = 0, maxStep = 0, sum = 0;
    final px = Rect.fromLTRB(vis.left * _dpr, vis.top * _dpr, vis.right * _dpr, vis.bottom * _dpr);
    for (var y = px.top.ceil(); y < px.bottom.floor(); y++) {
      for (var x = px.left.ceil(); x < px.right.floor(); x++) {
        final i = (y * width + x) * 4;
        var step = 0;
        for (var c = 0; c < 3; c++) {
          final d = (before[i + c] - after[i + c]).abs();
          if (d > step) step = d;
        }
        total++;
        sum += step;
        if (step > 2) changed++;
        if (step > maxStep) maxStep = step;
      }
    }
    report.add({
      'rect': [r.left, r.top, r.width, r.height],
      'visible': [vis.left, vis.top, vis.width, vis.height],
      'dpr': _dpr,
      'widget': widget,
      'owner': owner,
      'label': label,
      'changed': total == 0 ? 0 : changed / total,
      'max': maxStep,
      'mean': total == 0 ? 0 : sum / total,
    });
  }
  File('${dir.path}/$name.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(report));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HikkaTestEnv env;

  setUpAll(() async {
    if (_run) await loadTestFonts();
  });

  setUp(() {
    uiTheme.setThemeMode(Platform.environment['THEME'] ?? 'dark');
    AppHoverPicture.debugStyle = int.tryParse(Platform.environment['PIC'] ?? '') ?? 0;
    env = HikkaTestEnv();
    // TEX=<dir of 0.png…11.png>: pictures with detail instead of flat gradients (the zoom shows on them)
    final tex = Platform.environment['TEX'];
    if (tex != null) {
      HikkaImageStore.instance = HikkaImageStore(dir: env.imageDir, fetcher: (url) async => File('$tex/${url.hashCode.abs() % 12}.png').readAsBytesSync());
    }
    HomeHub.debugReset();
    AppPlatform.debugMobile = true;
  });

  tearDown(() {
    AppPlatform.debugMobile = null;
    env.dispose();
  });

  Widget shell() => RepaintBoundary(
        key: _shot,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: uiTheme.materialTheme,
          home: Scaffold(
            backgroundColor: uiTheme.bgPrimary,
            body: HomeHub(
              scale: AppPlatform.mobileScale,
              onOpenFile: (_) {},
              onOpenMultipleFiles: (_) {},
              onOpenQueue: (_, __) {},
              onOpenSettings: ({int? tab}) {},
            ),
          ),
        ),
      );

  void screen(WidgetTester tester) {
    tester.view.physicalSize = _screen * _dpr;
    tester.view.devicePixelRatio = _dpr;
    addTearDown(tester.view.reset);
  }

  Future<void> scroll(WidgetTester tester, double dy) async {
    await tester.dragFrom(Offset(_screen.width * 0.6, _screen.height * 0.7), Offset(0, -dy));
    await load(tester, rounds: 6);
  }


  testWidgets('аудит наведення: головна, огляд, каталог, списки, профіль, сторінка тайтлу', (tester) async {
    screen(tester);
    final slug = sampleMap('info_ongoing.json')['slug'] as String;
    WatchStore.instance.setLast('hikka:$slug', '3', 'g1');
    addTearDown(() => WatchStore.instance.forgetLast('hikka:$slug'));
    await tester.pumpWidget(shell());
    await load(tester);
    await audit(tester, '1_home_top');
    await scroll(tester, 620);
    await audit(tester, '2_home_below');

    HikkaNav.instance.setMain(MainTab.discover);
    await load(tester);
    await audit(tester, '3_discover');
    HikkaNav.instance.setTab(HikkaTab.anime);
    await load(tester);
    await audit(tester, '4_catalog');
    HikkaNav.instance.setTab(HikkaTab.schedule);
    await load(tester);
    await audit(tester, '4b_schedule');

    HikkaNav.instance.setMain(MainTab.lists);
    await load(tester);
    await audit(tester, '5_lists');
    HikkaNav.instance.setMain(MainTab.profile);
    await load(tester);
    await audit(tester, '6_profile');

    HikkaNav.instance.setMain(MainTab.home);
    HikkaNav.instance.openAnime(frieren);
    await load(tester, rounds: 30);
    await audit(tester, '7_title');
    await scroll(tester, 600);
    await audit(tester, '8_title_below');
  }, skip: !_run);

  testWidgets('аудит наведення: налаштування', (tester) async {
    screen(tester);
    await tester.pumpWidget(RepaintBoundary(
      key: _shot,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: uiTheme.materialTheme,
        home: Scaffold(backgroundColor: Colors.black, body: AppSettingsDialog(scale: AppPlatform.mobileScale, controller: FakeController())),
      ),
    ));
    await load(tester, rounds: 10);
    await audit(tester, '9_settings');
    for (final (label, name) in const [('Вигляд', '9a_look'), ('Субтитри', '9b_subs'), ('Відтворення', '9c_playback')]) {
      final tab = find.text(label).hitTestable();
      if (tab.evaluate().isEmpty) continue;
      await tester.tap(tab.first);
      await load(tester, rounds: 8);
      await audit(tester, name);
    }
  }, skip: !_run);
}
