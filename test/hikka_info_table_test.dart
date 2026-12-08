// The "Інформація" card of a title page (HikkaInfoTable) in its narrow column: a phone in landscape (190 dp) and a PC
// (250 dp), with a large system font. Values must not break inside words (the studio name once went letter by letter
// beside its logo, the status pill split in two). With PREVIEW=1 it also writes test/preview/info_table_*.png
// (PREVIEW=1 flutter test --update-goldens test/hikka_info_table_test.dart).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:miki_miki/services/hikka_images.dart';
import 'package:miki_miki/services/ui_theme_service.dart';
import 'package:miki_miki/widgets/hikka/hikka_common.dart';

import 'support/fakes.dart';
import 'support/hikka_fakes.dart';

final bool kPreview = Platform.environment['PREVIEW'] == '1';

const _icons = {
  'Тип': Symbols.play_arrow_rounded,
  'Статус': Symbols.donut_large_rounded,
  'Сезон': Symbols.calendar_month_rounded,
  'Серії': Symbols.tag_rounded,
  'Тривалість': Symbols.schedule_rounded,
  'Рейтинг': Symbols.shield_rounded,
  'Студія': Symbols.apartment_rounded,
  'Студії': Symbols.apartment_rounded,
};

/// The card as the page builds it: [studios] by name, each with a logo
Widget _table(List<String> studios) {
  final label = studios.length > 1 ? 'Студії' : 'Студія';
  return HikkaInfoTable(
    scale: 1,
    groups: [
      [('Тип', 'TV Серіал'), ('Статус', 'Завершено'), ('Сезон', 'Літо 2026')],
      [('Серії', '13 еп.'), ('Тривалість', '23 хв.')],
      [('Рейтинг', 'PG-13'), (label, studios.join(', '))],
    ],
    pills: const {'Статус'},
    logos: {
      label: [for (final s in studios) ('https://cdn.test/studio/${s.hashCode}.png', () {})],
    },
    icons: _icons,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestFonts);

  late Directory images;
  setUp(() {
    uiTheme.setThemeMode('dark');
    images = Directory.systemTemp.createTempSync('info_table');
    HikkaImageStore.instance = HikkaImageStore(dir: images, fetcher: (url) async => fakePng(url, w: 40, h: 40));
  });
  tearDown(() => images.deleteSync(recursive: true));

  Future<void> pump(WidgetTester tester, {required double width, required double text, required List<String> studios}) async {
    tester.view.physicalSize = Size(width + 40, 760) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: MediaQuery(
        data: MediaQueryData(size: Size(width + 40, 760), textScaler: TextScaler.linear(text)),
        child: Scaffold(
          backgroundColor: uiTheme.bgPrimary,
          // The page's column: as tall as its content
          body: SingleChildScrollView(
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(padding: const EdgeInsets.all(20), child: SizedBox(width: width, child: _table(studios))),
            ),
          ),
        ),
      ),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }

  /// Every value of the card keeps its words whole: a paragraph narrower than its widest word broke that word
  void expectWholeWords(WidgetTester tester) {
    for (final p in tester.renderObjectList<RenderParagraph>(find.descendant(of: find.byType(HikkaInfoTable), matching: find.byType(RichText)))) {
      final text = p.text.toPlainText();
      expect(p.size.width + 0.5, greaterThanOrEqualTo(p.getMinIntrinsicWidth(double.infinity)), reason: '«$text» розірвано посеред слова');
    }
  }

  const cases = [
    ('phone', 190.0, 1.0),
    ('phone_big', 190.0, 1.25),
    ('pc', 250.0, 1.0),
  ];
  const studioSets = [
    ('one', ['Kyoto Animation']),
    ('two', ['A-1 Pictures', 'CloverWorks']),
  ];

  for (final (name, width, text) in cases) {
    for (final (setName, studios) in studioSets) {
      testWidgets('$name, ${studios.length} студ.: значення не рвуться посеред слова', (tester) async {
        await pump(tester, width: width, text: text, studios: studios);
        if (kPreview) await expectLater(find.byType(MaterialApp), matchesGoldenFile('preview/info_table_${name}_$setName.png'));
        expect(tester.takeException(), isNull);
        expectWholeWords(tester);
      });
    }
  }
}
