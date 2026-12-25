import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/services/miki_rich_text.dart';
import 'package:miki_miki/services/ui_theme_service.dart';
import 'package:miki_miki/utils/platform_info.dart';
import 'package:miki_miki/widgets/hikka/hikka_common.dart';
import 'package:miki_miki/widgets/miki/miki_comments_ui.dart';

import 'support/fakes.dart';

// The comment field's own context menu on a phone: our few items, «Формат» with the marks on its own page
void main() {
  setUpAll(() async => loadTestFonts());

  testWidgets('the menu over selected words: Вирізати / Копіювати / Вставити / Формат, no system extras', (tester) async {
    AppPlatform.debugMobile = true;
    addTearDown(() => AppPlatform.debugMobile = null);
    uiTheme.setThemeMode('dark');
    tester.view.devicePixelRatio = 2.61;
    tester.view.physicalSize = const Size(1080, 900);
    addTearDown(tester.view.reset);
    // Something to paste, so «Вставити» shows
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.hasStrings') return {'value': true};
      if (call.method == 'Clipboard.getData') return {'text': 'x'};
      return null;
    });
    final text = MikiRichController(text: 'Фрірен плаче');
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: uiTheme.bgPrimary,
        body: Padding(
          padding: const EdgeInsets.fromLTRB(16, 160, 16, 0),
          child: TextField(
            controller: text,
            style: hikkaStyle(16, color: uiTheme.textPrimary),
            contextMenuBuilder: (context, state) => MikiComposerMenu(
              state: state,
              scale: 1,
              onFormat: (mark) {
                text.toggle(mark);
                state.hideToolbar();
              },
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    text.selection = const TextSelection(baseOffset: 7, extentOffset: 12);
    final state = tester.state<EditableTextState>(find.byType(EditableText));
    state.showToolbar();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('composer-menu')), findsOneWidget);
    for (final t in ['Вирізати', 'Копіювати', 'Вставити', 'Формат']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    for (final t in ['Share', 'Select all', 'Виділити все', 'Жирний', 'Look up', 'Search Web']) {
      expect(find.text(t), findsNothing, reason: t);
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/miki_composer_menu.png'));
    // The marks on their own page; back returns
    await tester.tap(find.byKey(const ValueKey('menu-format')));
    await tester.pumpAndSettle();
    expect(find.text('Вирізати'), findsNothing);
    expect(find.text('Спойлер'), findsOneWidget);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/miki_composer_menu_format.png'));
    await tester.tap(find.byKey(const ValueKey('menu-back')));
    await tester.pumpAndSettle();
    expect(find.text('Вирізати'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('menu-format')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('menu-bold')));
    await tester.pumpAndSettle();
    expect(text.text, 'Фрірен плаче', reason: 'no marks among the words');
    expect(text.markdown, 'Фрірен **плаче**');
    expect(find.byKey(const ValueKey('composer-menu')), findsNothing);
  });
}
