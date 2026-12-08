import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/widgets/app_zoom.dart';

/// Counts its own taps: shows whether the zoom kept the state
class _Counter extends StatefulWidget {
  const _Counter();

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int taps = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () => setState(() => taps++),
        child: SizedBox(key: const ValueKey('box'), width: 100, height: 40, child: Text('$taps', textDirection: TextDirection.ltr)),
      );
}

void main() {
  late Size inside;
  late EdgeInsets padding;

  Widget app() => MediaQuery(
        data: const MediaQueryData(size: Size(800, 600), devicePixelRatio: 2, padding: EdgeInsets.only(top: 46)),
        child: AppZoom(
          child: Builder(builder: (context) {
            inside = MediaQuery.sizeOf(context);
            padding = MediaQuery.paddingOf(context);
            return const Align(alignment: Alignment.topLeft, child: Padding(padding: EdgeInsets.only(left: 200, top: 100), child: _Counter()));
          }),
        ),
      );

  setUp(() => AppZoom.factor.value = 1);
  tearDown(() => AppZoom.factor.value = 1);

  testWidgets('масштаб інтерфейсу: усе більше, екран для розкладки менший, дотики влучають', (tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    AppZoom.factor.value = 1.25;
    await tester.pumpWidget(app());

    expect(inside, const Size(640, 480), reason: 'розкладка бачить екран, менший у 1,25 раза');
    expect(padding.top, closeTo(46 / 1.25, 0.001), reason: 'системні відступи — у тих самих пікселях');
    final box = tester.getRect(find.byKey(const ValueKey('box')));
    expect(box.left, closeTo(250, 0.01));
    expect(box.width, closeTo(125, 0.01), reason: 'намальовано в 1,25 раза більшим');

    await tester.tapAt(const Offset(250 + 110, 125 + 40));
    await tester.pump();
    expect(find.text('1'), findsOneWidget, reason: 'дотик у збільшене місце влучив');
  });

  testWidgets('зміна масштабу не скидає стан застосунку', (tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());
    expect(inside, const Size(800, 600));
    await tester.tap(find.byKey(const ValueKey('box')));
    await tester.pump();
    expect(find.text('1'), findsOneWidget);

    AppZoom.factor.value = 0.9;
    await tester.pump();
    expect(inside.width, closeTo(800 / 0.9, 0.01));
    expect(find.text('1'), findsOneWidget, reason: 'стан лишився');
    AppZoom.factor.value = 1;
    await tester.pump();
    expect(find.text('1'), findsOneWidget);
  });
}
