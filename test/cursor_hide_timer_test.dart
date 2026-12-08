import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/services/cursor_hide_timer.dart';

void main() {
  testWidgets('курсор ховається через delay без руху, рух повертає його', (tester) async {
    final changes = <bool>[];
    final t = CursorHideTimer(canHide: () => true, onChanged: changes.add);
    t.moved();
    await tester.pump(const Duration(milliseconds: 1400));
    expect(t.hidden, isFalse);
    await tester.pump(const Duration(milliseconds: 200));
    expect(t.hidden, isTrue);
    t.moved();
    expect(t.hidden, isFalse, reason: 'мишка ворухнулась — курсор знову видно');
    expect(changes, [true, false]);
    t.dispose();
  });

  testWidgets('кожен рух відкладає приховування', (tester) async {
    final t = CursorHideTimer(canHide: () => true, onChanged: (_) {});
    t.moved();
    await tester.pump(const Duration(milliseconds: 1000));
    t.moved();
    await tester.pump(const Duration(milliseconds: 1000));
    expect(t.hidden, isFalse);
    await tester.pump(const Duration(milliseconds: 600));
    expect(t.hidden, isTrue);
    t.dispose();
  });

  testWidgets('на паузі не ховається, а щойно відтворення пішло — ховається без руху мишки', (tester) async {
    var playing = false;
    final t = CursorHideTimer(canHide: () => playing, onChanged: (_) {});
    t.moved();
    await tester.pump(const Duration(seconds: 5));
    expect(t.hidden, isFalse, reason: 'пауза');
    playing = true; // пробіл на клавіатурі
    await tester.pump(const Duration(milliseconds: 1600));
    expect(t.hidden, isTrue);
    t.dispose();
  });

  testWidgets('мишка пішла з відео — відлік зупиняється, курсор видно', (tester) async {
    final t = CursorHideTimer(canHide: () => true, onChanged: (_) {});
    t.moved();
    t.left();
    await tester.pump(const Duration(seconds: 3));
    expect(t.hidden, isFalse);
    t.dispose();
  });
}
