import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/services/ui_theme_service.dart';
import 'package:miki_miki/widgets/app_hover.dart';
import 'package:miki_miki/widgets/app_ui_kit.dart';

void main() {
  testWidgets('AppPressable: highlight shows while pressed and goes away after release', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Center(child: AppPressable(onTap: () => taps++, child: const SizedBox(width: 80, height: 40))),
    ));
    double opacity() => tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;
    expect(opacity(), 0);
    final g = await tester.startGesture(tester.getCenter(find.byType(AppPressable)));
    await tester.pump();
    expect(opacity(), 1);
    await g.up();
    await tester.pumpAndSettle();
    expect(opacity(), 0);
    expect(taps, 1);
  });

  testWidgets('AppPressable: a stylus over it shows the lighter hover layer; touch never does', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Center(child: AppPressable(onTap: () {}, child: const SizedBox(width: 80, height: 40))),
    ));
    double opacity() => tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;
    Color? layer() => (tester.widget<DecoratedBox>(find.descendant(of: find.byType(AnimatedOpacity), matching: find.byType(DecoratedBox))).decoration as BoxDecoration).color;
    final g = await hoverStylus(tester, tester.getCenter(find.byType(AppPressable)));
    expect(opacity(), 1);
    expect(layer(), uiTheme.hoverOverlay);
    await g.removePointer();
    await tester.pumpAndSettle();
    expect(opacity(), 0);
    // A finger: the press layer while down, nothing after (touch does not hover)
    await tester.tap(find.byType(AppPressable));
    await tester.pumpAndSettle();
    expect(opacity(), 0);
  });

  group('AppHover', () {
    Widget host(Widget child) => MaterialApp(home: Scaffold(backgroundColor: Colors.black, body: Center(child: child)));

    /// The hover layer's opacity under [of]; an idle element has no layer at all (0)
    double layer(WidgetTester tester, Finder of) {
      final f = find.descendant(of: of, matching: find.byType(Opacity));
      return f.evaluate().isEmpty ? 0 : tester.widget<Opacity>(f.first).opacity;
    }

    testWidgets('шар лягає поверх непрозорого вмісту лише під стилусом чи мишею; нащадки знають про наведення', (tester) async {
      final seen = <bool>[];
      await tester.pumpWidget(host(InkWell(
        onTap: () {},
        hoverColor: Colors.transparent,
        child: AppHover(
          radius: BorderRadius.circular(12),
          child: Builder(builder: (context) {
            seen.add(AppHover.of(context));
            // An opaque fill: an InkWell's own hover ink would hide under it
            return const ColoredBox(color: Color(0xFF202024), child: SizedBox(width: 120, height: 60));
          }),
        ),
      )));
      double opacity() => layer(tester, find.byType(AppHover));
      Finder layerBox() => find.descendant(of: find.byType(AppHover), matching: find.byType(Positioned));
      expect(opacity(), 0);
      // Idle, the element builds no layer (a long grid of cards scrolls in without it)
      expect(layerBox(), findsNothing);

      final g = await hoverStylus(tester, tester.getCenter(find.byType(AppHover)));
      expect(opacity(), 1);
      expect(seen.last, isTrue);
      // The layer is painted after (over) the content
      final stack = tester.widget<Stack>(find.descendant(of: find.byType(AppHover), matching: find.byType(Stack)).first);
      expect(stack.children.last, isA<Positioned>());
      await g.moveTo(const Offset(5, 5));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(opacity(), inExclusiveRange(0, 1), reason: 'гасне плавно');
      await tester.pumpAndSettle();
      expect(opacity(), 0);
      expect(layerBox(), findsNothing, reason: 'згаслий шар прибрано');
      expect(seen.last, isFalse);
      await g.removePointer();

      await tester.tap(find.byType(AppHover));
      await tester.pumpAndSettle();
      expect(opacity(), 0, reason: 'дотик пальцем не наводить');
    });

    testWidgets('картинка під наведенням трохи збільшується й світлішає, у своїх межах', (tester) async {
      await tester.pumpWidget(host(AppHover(
        overlay: false,
        child: SizedBox(
          width: 100,
          height: 140,
          child: ClipRRect(borderRadius: BorderRadius.circular(10), child: const AppHoverPicture(child: ColoredBox(color: Colors.indigo))),
        ),
      )));
      double zoom() => tester.widget<Transform>(find.descendant(of: find.byType(AppHoverPicture), matching: find.byType(Transform)).first).transform.getMaxScaleOnAxis();
      double light() => layer(tester, find.byType(AppHoverPicture));
      expect(zoom(), 1);
      expect(light(), 0);
      final g = await hoverStylus(tester, tester.getCenter(find.byType(AppHoverPicture)));
      expect(zoom(), closeTo(1.05, 1e-6));
      expect(light(), 1);
      await g.removePointer();
      await tester.pumpAndSettle();
      expect(zoom(), 1);
      expect(light(), 0);
      expect(find.descendant(of: find.byType(AppHoverPicture), matching: find.byType(IgnorePointer)), findsNothing, reason: 'згаслий шар прибрано');
    });

    testWidgets('над акцентною кнопкою шар світлішає акцент; форма з рамкою не дублює рамку', (tester) async {
      final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: Colors.amber, width: 2));
      await tester.pumpWidget(host(Column(mainAxisSize: MainAxisSize.min, children: [
        AppHover(key: const ValueKey('accent'), color: uiTheme.hoverOnAccent, radius: BorderRadius.circular(12), child: const SizedBox(width: 80, height: 40)),
        AppHover(key: const ValueKey('shape'), shape: shape, child: const SizedBox(width: 80, height: 40)),
      ])));
      // The layer exists while hovered: hover each in turn
      Future<Decoration> layerOf(String key) async {
        final g = await hoverStylus(tester, tester.getCenter(find.byKey(ValueKey(key))));
        final d = tester.widget<DecoratedBox>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.descendant(of: find.byType(Opacity), matching: find.byType(DecoratedBox)))).decoration;
        await g.removePointer();
        await tester.pumpAndSettle();
        return d;
      }
      expect(((await layerOf('accent')) as BoxDecoration).color, uiTheme.hoverOnAccent);
      final s = ((await layerOf('shape')) as ShapeDecoration).shape as RoundedRectangleBorder;
      expect(s.side, BorderSide.none);
      expect(s.borderRadius, BorderRadius.circular(18));
    });
  });
}

// ── Hover (a stylus over a tablet, a mouse) ────────────────────────────────────

/// A stylus held over [at] (it hovers: no contact)
Future<TestGesture> hoverStylus(WidgetTester tester, Offset at) async {
  final g = await tester.createGesture(kind: PointerDeviceKind.stylus);
  await g.addPointer(location: const Offset(-20, -20));
  await g.moveTo(at);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return g;
}
