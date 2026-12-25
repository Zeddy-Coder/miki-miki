// The comment field's formatting as you see it: the field holds the plain words and, beside them, the marked ranges
// (bold, italic, spoiler, a block with its label), drawn in place — no «**» or «||» to read. Marks follow the edits
// (typing inside one grows it, at its ends — not), and [MikiRichController.markdown] turns it all into the comment's
// markdown when it goes; [MikiRichController.loadMarkdown] does the reverse for an edit.

import 'package:flutter/material.dart';

import 'hikka_markdown.dart';

enum MikiMark { bold, italic, spoiler, block }

/// A marked range of the plain words; [label] — a block's
class MikiMarkRange {
  final MikiMark type;
  final int start;
  final int end;
  final String? label;

  const MikiMarkRange(this.type, this.start, this.end, {this.label});

  MikiMarkRange copy({int? start, int? end, String? label}) => MikiMarkRange(type, start ?? this.start, end ?? this.end, label: label ?? this.label);

  bool get isEmpty => end <= start;

  @override
  bool operator ==(Object other) => other is MikiMarkRange && other.type == type && other.start == start && other.end == end && other.label == label;

  @override
  int get hashCode => Object.hash(type, start, end, label);

  @override
  String toString() => '${type.name}[$start,$end${label != null ? ' «$label»' : ''}]';
}

/// Between two runs of «*» that would read as one: a zero-width space as an entity (the parser drops a bare one
/// before it reads the marks)
const String _apart = '&#8203;';

/// The block's label when none was given
const String mikiBlockLabel = 'Спойлер';

class MikiRichController extends TextEditingController {
  MikiRichController({super.text});

  List<MikiMarkRange> _marks = [];
  String _was = '';

  List<MikiMarkRange> get marks => List.unmodifiable(_marks);

  /// The look of each mark in the field (set by the field's owner: the theme's colours)
  TextStyle Function(MikiMark mark, TextStyle base)? styleOf;

  @override
  set value(TextEditingValue v) {
    if (v.text != _was) _marks = _follow(_marks, _was, v.text);
    _was = v.text;
    super.value = v;
  }

  @override
  void clear() {
    _marks = [];
    super.clear();
  }

  /// Sets the words and their marks at once
  void setRich(String text, List<MikiMarkRange> marks) {
    _was = text;
    _marks = _normalize([for (final m in marks) if (m.end > m.start && m.end <= text.length) m]);
    super.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }

  /// Marks follow an edit: the changed stretch is found by the common start and end of the old and new words
  static List<MikiMarkRange> _follow(List<MikiMarkRange> marks, String was, String now) {
    if (marks.isEmpty) return marks;
    var pre = 0;
    final maxPre = was.length < now.length ? was.length : now.length;
    while (pre < maxPre && was.codeUnitAt(pre) == now.codeUnitAt(pre)) {
      pre++;
    }
    var suf = 0;
    while (suf < was.length - pre && suf < now.length - pre && was.codeUnitAt(was.length - 1 - suf) == now.codeUnitAt(now.length - 1 - suf)) {
      suf++;
    }
    final oldEnd = was.length - suf; // [pre, oldEnd) was replaced by [pre, newEnd)
    final newEnd = now.length - suf;
    final delta = newEnd - oldEnd;
    int map(int p, {required bool isEnd, required bool grows}) {
      if (p < pre) return p;
      if (p > oldEnd) return p + delta;
      if (p == oldEnd && p == pre) {
        // A pure insertion at this point: an end inside the words grows over it, a start stays before it
        return isEnd && grows ? p + delta : p;
      }
      if (p == oldEnd) return p + delta;
      // Inside the replaced stretch: to its new end (an end) or its start (a start)
      return isEnd ? newEnd : pre;
    }

    final out = <MikiMarkRange>[];
    for (final m in marks) {
      // Typing strictly inside a mark grows it; at its very end — not (Telegram's way); a block grows at its end too
      final insideEnd = m.start < pre && pre < m.end || (m.type == MikiMark.block && pre == m.end && pre > m.start);
      final s = map(m.start, isEnd: false, grows: false);
      final e = map(m.end, isEnd: true, grows: insideEnd);
      if (e > s) out.add(m.copy(start: s, end: e));
    }
    return _normalize(out);
  }

  /// Same-kind marks that touch or overlap become one (blocks keep the first label)
  static List<MikiMarkRange> _normalize(List<MikiMarkRange> marks) {
    final out = <MikiMarkRange>[];
    for (final type in MikiMark.values) {
      final list = [for (final m in marks) if (m.type == type && !m.isEmpty) m]..sort((a, b) => a.start.compareTo(b.start));
      MikiMarkRange? cur;
      for (final m in list) {
        if (cur != null && m.start <= cur.end) {
          cur = cur.copy(end: m.end > cur.end ? m.end : cur.end);
        } else {
          if (cur != null) out.add(cur);
          cur = m;
        }
      }
      if (cur != null) out.add(cur);
    }
    return out;
  }

  /// Whether the whole of [start, end) carries [type]
  bool has(MikiMark type, int start, int end) => _marks.any((m) => m.type == type && m.start <= start && m.end >= end);

  /// The block around the cursor (its label is edited above the field)
  MikiMarkRange? blockAt(int offset) {
    for (final m in _marks) {
      if (m.type == MikiMark.block && m.start <= offset && offset <= m.end) return m;
    }
    return null;
  }

  /// The selection's format on or off: all of it marked — the mark comes off it; else it goes on. A block takes whole
  /// lines
  void toggle(MikiMark type, {String? label}) {
    final sel = selection;
    if (!sel.isValid || sel.isCollapsed) return;
    var start = sel.start, end = sel.end;
    if (type == MikiMark.block) {
      start = text.lastIndexOf('\n', start - 1) + 1;
      final nl = text.indexOf('\n', end);
      end = nl < 0 ? text.length : nl;
      if (end <= start) return;
    }
    if (has(type, start, end)) {
      final out = <MikiMarkRange>[];
      for (final m in _marks) {
        if (m.type != type || m.end <= start || m.start >= end) {
          out.add(m);
          continue;
        }
        if (type == MikiMark.block) continue; // a block goes whole
        if (m.start < start) out.add(m.copy(end: start));
        if (m.end > end) out.add(m.copy(start: end));
      }
      _marks = _normalize(out);
    } else {
      _marks = _normalize([..._marks, MikiMarkRange(type, start, end, label: type == MikiMark.block ? (label ?? mikiBlockLabel) : null)]);
    }
    notifyListeners();
  }

  void setBlockLabel(MikiMarkRange block, String label) {
    _marks = [for (final m in _marks) m == block ? m.copy(label: label) : m];
    notifyListeners();
  }

  void removeMark(MikiMarkRange mark) {
    _marks = [for (final m in _marks) if (m != mark) m];
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final base = style ?? const TextStyle();
    if (_marks.isEmpty || styleOf == null) return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    // Cut at every mark's edge; each piece gets the look of the marks over it
    final cuts = <int>{0, text.length};
    for (final m in _marks) {
      cuts
        ..add(m.start.clamp(0, text.length))
        ..add(m.end.clamp(0, text.length));
    }
    final points = cuts.toList()..sort();
    final children = <TextSpan>[];
    for (var i = 0; i + 1 < points.length; i++) {
      final a = points[i], b = points[i + 1];
      if (b <= a) continue;
      var st = base;
      for (final type in MikiMark.values) {
        if (_marks.any((m) => m.type == type && m.start <= a && m.end >= b)) st = styleOf!(type, st);
      }
      children.add(TextSpan(text: text.substring(a, b), style: st));
    }
    return TextSpan(style: base, children: children);
  }

  // ── To markdown and back ────────────────────────────────────────────────────

  /// The comment's markdown: the marks as `**bold**`, `*italic*`, `||spoiler||`, blocks as `:::spoiler Підпис` … `:::`
  /// lines; what was typed is kept as typed (`*`, `|`, `[` … escaped)
  String get markdown => toMarkdown(text, _marks);

  static String toMarkdown(String text, List<MikiMarkRange> marks) {
    final blocks = [for (final m in marks) if (m.type == MikiMark.block) m]..sort((a, b) => a.start.compareTo(b.start));
    final inline = [for (final m in marks) if (m.type != MikiMark.block) m];
    final out = StringBuffer();
    var at = 0;
    void lines(int from, int to) {
      if (to <= from) return;
      final parts = text.substring(from, to).split('\n');
      var p = from;
      for (var i = 0; i < parts.length; i++) {
        if (i > 0) out.write('\n');
        out.write(_line(text, p, p + parts[i].length, inline));
        p += parts[i].length + 1;
      }
    }

    for (final b in blocks) {
      if (b.start < at) continue;
      lines(at, b.start);
      // The block on lines of its own
      if (out.isNotEmpty && !out.toString().endsWith('\n')) out.write('\n');
      final label = (b.label ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
      out.write(':::spoiler ${label.isEmpty ? mikiBlockLabel : label}\n');
      lines(b.start, b.end);
      out.write('\n:::');
      at = b.end;
      if (at < text.length && text.codeUnitAt(at) == 0x0a) {
        at++;
      }
      if (at < text.length) out.write('\n');
    }
    lines(at, text.length);
    return out.toString();
  }

  /// One line: the spoilers outermost, inside them the stretches of one bold/italic look, the spaces at a mark's
  /// edges left outside it (a mark cannot open before a space or close after one)
  static String _line(String text, int from, int to, List<MikiMarkRange> inline) {
    bool on(MikiMark t, int a, int b) => inline.any((m) => m.type == t && m.start <= a && m.end >= b);
    final cuts = <int>{from, to};
    for (final m in inline) {
      if (m.start > from && m.start < to) cuts.add(m.start);
      if (m.end > from && m.end < to) cuts.add(m.end);
    }
    final points = cuts.toList()..sort();
    // Pieces with their look
    final pieces = <({String text, bool b, bool i, bool s})>[];
    for (var k = 0; k + 1 < points.length; k++) {
      final a = points[k], z = points[k + 1];
      if (z <= a) continue;
      pieces.add((text: text.substring(a, z), b: on(MikiMark.bold, a, z), i: on(MikiMark.italic, a, z), s: on(MikiMark.spoiler, a, z)));
    }
    final out = StringBuffer();
    var k = 0;
    var lastMarker = false; // the last thing written ends in a «*»
    while (k < pieces.length) {
      // A run of pieces under the same spoiler state
      final s = pieces[k].s;
      var r = k;
      while (r < pieces.length && pieces[r].s == s) {
        r++;
      }
      final inner = StringBuffer();
      var innerLast = false;
      var j = k;
      while (j < r) {
        // A run of the same bold/italic look
        final b = pieces[j].b, i = pieces[j].i;
        var e = j;
        final words = StringBuffer();
        while (e < r && pieces[e].b == b && pieces[e].i == i) {
          words.write(pieces[e].text);
          e++;
        }
        final w = words.toString();
        final marker = '${b ? '**' : ''}${i ? '*' : ''}';
        final body = w.trim();
        if (marker.isEmpty || body.isEmpty) {
          final esc = _escape(w);
          if (innerLast && esc.startsWith('*')) inner.write(_apart);
          inner.write(esc);
          innerLast = esc.endsWith('*') && !esc.endsWith('\\*');
        } else {
          final lead = w.substring(0, w.indexOf(body));
          final trail = w.substring(w.indexOf(body) + body.length);
          inner.write(lead);
          // Two runs of «*» side by side would read as one: [_apart] between them
          if (innerLast && lead.isEmpty) inner.write(_apart);
          inner
            ..write(marker)
            ..write(_escape(body))
            ..write(marker)
            ..write(trail);
          innerLast = trail.isEmpty;
        }
        j = e;
      }
      final str = inner.toString();
      if (s && str.trim().isNotEmpty) {
        final body = str.trim();
        final lead = str.substring(0, str.indexOf(body));
        final trail = str.substring(str.indexOf(body) + body.length);
        out
          ..write(lead)
          ..write('||')
          ..write(body)
          ..write('||')
          ..write(trail);
        lastMarker = false;
      } else {
        if (lastMarker && str.startsWith('*')) out.write(_apart);
        out.write(str);
        lastMarker = innerLast;
      }
      k = r;
    }
    var line = out.toString();
    // Line starts that would turn into a heading, a quote or a block
    if (RegExp(r'^\s*(#|>|:::)').hasMatch(line)) line = line.replaceFirstMapped(RegExp(r'^(\s*)([#>:])'), (m) => '${m[1]}\\${m[2]}');
    return line;
  }

  /// Typed characters that mean markdown stay characters; addresses are left as they are
  static String _escape(String s) {
    final out = StringBuffer();
    var i = 0;
    final url = RegExp(r'https?://\S+');
    while (i < s.length) {
      final m = url.matchAsPrefix(s, i);
      if (m != null) {
        out.write(m[0]);
        i = m.end;
        continue;
      }
      final c = s[i];
      final prev = i > 0 ? s[i - 1] : '';
      final next = i + 1 < s.length ? s[i + 1] : '';
      bool word(String x) => x.isNotEmpty && RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(x);
      if (c == '*' || c == '|' || c == '[' || c == ']' || c == '\\' || c == '`' || c == '&' || c == '<' || c == '~') {
        out.write('\\$c');
      } else if (c == '_' && !(word(prev) && word(next))) {
        out.write('\\_');
      } else {
        out.write(c);
      }
      i++;
    }
    return out.toString();
  }

  /// Markdown → the words and their marks (an edit of a written comment). What isn't our formatting stays as text
  static (String, List<MikiMarkRange>) fromMarkdown(String md) {
    final buf = StringBuffer();
    final marks = <MikiMarkRange>[];
    void addSpans(List<MdSpan> list) {
      for (final s in list) {
        final a = buf.length;
        // [_apart] comes back as a zero-width space: not a word
        final words = (s.url != null && s.text != s.url ? '${s.text} (${s.url})' : s.text).replaceAll('\u200B', '');
        buf.write(words);
        final z = buf.length;
        if (z == a || words == '\n') continue;
        if (s.bold) marks.add(MikiMarkRange(MikiMark.bold, a, z));
        if (s.italic) marks.add(MikiMarkRange(MikiMark.italic, a, z));
        if (s.spoiler != 0) marks.add(MikiMarkRange(MikiMark.spoiler, a, z));
      }
    }

    void blocks(List<MdBlock> list) {
      for (var i = 0; i < list.length; i++) {
        if (buf.isNotEmpty && !buf.toString().endsWith('\n')) buf.write('\n');
        switch (list[i]) {
          case MdParagraph(:final spans, :final heading):
            if (heading > 0) buf.write('${'#' * heading} ');
            addSpans(spans);
          case MdListItem(:final marker, spans: final s):
            buf.write('$marker ');
            addSpans(s);
          case MdQuote(blocks: final b):
            blocks(b);
          case MdSpoiler(blocks: final b, :final title):
            final a = buf.length;
            blocks(b);
            if (buf.length > a) marks.add(MikiMarkRange(MikiMark.block, a, buf.length, label: title ?? mikiBlockLabel));
        }
      }
    }

    blocks(HikkaMarkdown.parse(md));
    return (buf.toString(), _normalize(marks));
  }
}
