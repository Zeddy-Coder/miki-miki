import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/models/hikka_models.dart';
import 'package:miki_miki/services/ui_theme_service.dart';
import 'package:miki_miki/utils/platform_info.dart';
import 'package:miki_miki/widgets/hikka/hikka_filter_sheet.dart';

import 'support/fakes.dart';
import 'support/hikka_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HikkaTestEnv env;

  setUpAll(() async => loadTestFonts());
  setUp(() {
    uiTheme.setThemeMode('dark');
    env = HikkaTestEnv();
  });
  tearDown(() {
    AppPlatform.debugMobile = null;
    env.dispose();
  });

  testWidgets('«Роки»: повзунок іде за пальцем і ставить цілі роки', (tester) async {
    AppPlatform.debugMobile = true;
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    HikkaSearchFilters? applied;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HikkaFilterSheet(
          scale: AppPlatform.mobileScale,
          initial: const HikkaSearchFilters(),
          allowAdult: false,
          onApply: (f) => applied = f,
          onClose: () {},
        ),
      ),
    ));
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    final years = find.ancestor(of: find.text('Роки'), matching: find.byType(Column)).first;
    final slider = find.descendant(of: years, matching: find.byType(RangeSlider));
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();

    // A discrete slider (divisions) eases its thumb toward each new step: with a year at nearly every finger move the
    // thumb trailed far behind the finger (a video from a phone)
    expect(tester.widget<RangeSlider>(slider).divisions, isNull);

    // The left thumb from the track's start toward the middle, in small finger moves
    final box = tester.getRect(slider);
    final g = await tester.startGesture(Offset(box.left + 24, box.center.dy));
    for (var i = 0; i < 12; i++) {
      await g.moveBy(const Offset(12, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await tester.pumpAndSettle();
    final hint = find.descendant(of: years, matching: find.textContaining(' – '));
    expect(hint, findsOneWidget);
    final text = tester.widget<Text>(hint).data!;
    expect(RegExp(r'^\d{4} – \d{4}$').hasMatch(text), isTrue, reason: text);
    final from = int.parse(text.substring(0, 4));
    expect(from, greaterThan(HikkaFilterSheet.firstYear));

    await tester.tap(find.textContaining('Показати'));
    await tester.pump();
    expect(applied?.yearFrom, from, reason: 'ціле число року йде у фільтр');
  });
}
