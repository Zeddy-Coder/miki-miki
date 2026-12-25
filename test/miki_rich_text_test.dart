import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/services/hikka_markdown.dart';
import 'package:miki_miki/services/miki_rich_text.dart';

/// What a reader sees of [md]: the words with their look (b/i/s), a block's label and words
List<String> seen(String md) {
  final out = <String>[];
  void spans(List<MdSpan> list) {
    for (final s in list) {
      if (s.text == '\n') continue;
      out.add('${s.text}${s.bold ? '/b' : ''}${s.italic ? '/i' : ''}${s.spoiler != 0 ? '/s' : ''}');
    }
  }

  void blocks(List<MdBlock> list) {
    for (final b in list) {
      switch (b) {
        case MdParagraph(spans: final s):
          spans(s);
        case MdListItem(spans: final s):
          spans(s);
        case MdQuote(blocks: final x):
          blocks(x);
        case MdSpoiler(blocks: final x, :final title):
          out.add('[$title');
          blocks(x);
          out.add(']');
      }
    }
  }

  blocks(HikkaMarkdown.parse(md));
  return out;
}

void main() {
  MikiRichController field(String text) => MikiRichController(text: text);
  void select(MikiRichController c, int a, int b) => c.selection = TextSelection(baseOffset: a, extentOffset: b);

  test('marks on the selection, and off again', () {
    final c = field('Фрірен плаче гірко');
    select(c, 7, 12);
    c.toggle(MikiMark.bold);
    expect(c.marks, [const MikiMarkRange(MikiMark.bold, 7, 12)]);
    expect(c.text, 'Фрірен плаче гірко', reason: 'no marks in the words');
    expect(c.markdown, 'Фрірен **плаче** гірко');
    c.toggle(MikiMark.bold);
    expect(c.marks, isEmpty);
    // Off a part: the rest stays
    select(c, 0, 18);
    c.toggle(MikiMark.italic);
    select(c, 7, 12);
    c.toggle(MikiMark.italic);
    expect(c.marks, [const MikiMarkRange(MikiMark.italic, 0, 7), const MikiMarkRange(MikiMark.italic, 12, 18)]);
  });

  test('marks follow typing: inside grows, at the end does not, before shifts, a cut shrinks', () {
    final c = field('ab cd ef');
    select(c, 3, 5);
    c.toggle(MikiMark.bold);
    c.value = const TextEditingValue(text: 'ab cXd ef');
    expect(c.marks.single, const MikiMarkRange(MikiMark.bold, 3, 6));
    c.value = const TextEditingValue(text: 'ab cXdY ef');
    expect(c.marks.single, const MikiMarkRange(MikiMark.bold, 3, 6), reason: 'typed right after it: not bold');
    c.value = const TextEditingValue(text: 'Zab cXdY ef');
    expect(c.marks.single, const MikiMarkRange(MikiMark.bold, 4, 7));
    c.value = const TextEditingValue(text: 'Zab dY ef');
    expect(c.marks.single, const MikiMarkRange(MikiMark.bold, 4, 5), reason: 'part of it cut');
    c.value = const TextEditingValue(text: 'Zab Y ef');
    expect(c.marks, isEmpty, reason: 'all of it gone');
  });

  test('to markdown: overlapping looks, spaces at the edges, spoilers, a block — the reader sees the same', () {
    // bold over «abc de», italic over «abc»: «***abc*****de**» would break, so they are kept apart
    final c = field('xx abc de yy');
    select(c, 3, 9);
    c.toggle(MikiMark.bold);
    select(c, 3, 6);
    c.toggle(MikiMark.italic);
    // (the space between them moves out of the bold: a mark cannot start at a space)
    expect(seen(c.markdown), ['xx ', 'abc/b/i', ' ', 'de/b', ' yy'], reason: c.markdown);
    // Touching runs of «*»: kept apart by a zero-width space
    final t = field('abcde');
    select(t, 0, 5);
    t.toggle(MikiMark.bold);
    select(t, 0, 3);
    t.toggle(MikiMark.italic);
    expect(seen(t.markdown).where((x) => x != '\u200B'), ['abc/b/i', 'de/b'], reason: t.markdown);
    // A selection with spaces at its edges
    final d = field('a  bold  b');
    select(d, 1, 9);
    d.toggle(MikiMark.bold);
    expect(d.markdown, 'a  **bold**  b');
    // A spoiler with bold inside
    final e = field('one two three');
    select(e, 4, 13);
    e.toggle(MikiMark.spoiler);
    select(e, 4, 7);
    e.toggle(MikiMark.bold);
    expect(seen(e.markdown), ['one ', 'two/b/s', ' three/s']);
    // A block takes its lines
    final f = field('before\ninside the block\nafter');
    select(f, 9, 12);
    f.toggle(MikiMark.block, label: 'Кінцівка');
    expect(f.markdown, 'before\n:::spoiler Кінцівка\ninside the block\n:::\nafter');
    expect(seen(f.markdown), ['before', '[Кінцівка', 'inside the block', ']', 'after']);
  });

  test('typed markdown characters stay characters; addresses and names are left alone', () {
    final c = field('2*3 = 6, a||b, [x](y), snake_case _a_ https://x.io/a_b*c @user_name');
    expect(seen(c.markdown).join(), '2*3 = 6, a||b, [x](y), snake_case _a_ https://x.io/a_b*c @user_name');
    expect(c.markdown, contains('https://x.io/a_b*c'));
    expect(c.markdown, contains('@user_name'));
    expect(seen(field('# not a heading').markdown), ['# not a heading']);
    expect(seen(field('> not a quote').markdown), ['> not a quote']);
  });

  test('back from markdown for an edit: the same words and marks', () {
    for (final md in ['Фрірен **плаче** гірко', 'a ||spoiler **bold**|| b', 'x\n:::spoiler Кінцівка\nтекст\n:::\ny', '*курсив* і ***обидва***', '***abc***&#8203;**de**']) {
      final (text, marks) = MikiRichController.fromMarkdown(md);
      final c = MikiRichController()..setRich(text, marks);
      expect(seen(c.markdown), seen(md), reason: '$md → ${c.markdown}');
    }
  });
}
