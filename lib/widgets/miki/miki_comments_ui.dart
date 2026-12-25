// Comments under a title (the title page), in TikTok's manner. Closed — a tile: the count and one or two of the newest.
// A tap opens the whole feed: on a phone a sheet from below, on a PC a panel in place; both have «Коментарі: N»
// above, the list in between and the field pinned at the bottom. A comment: avatar, a grey name, the text, the date and
// «Відповісти» under it, a heart with the count on the right; a long press (a right click) — «Не подобається»,
// editing, deleting. (Reactions are kept for private messages and chats; comments have only the heart.) Replies hide behind «—— Переглянути відповіді: N ⌄»; an answer to a reply keeps a
// small quote of it above the text (as Telegram does), so the point is not lost. Hikka's comments: a small «H» on the
// avatar and «Hikka» by the name.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../models/comment_models.dart';
import '../../models/hikka_models.dart';
import '../../services/hikka_markdown.dart';
import '../../services/hikka_nav.dart';
import '../../services/miki_account.dart';
import '../../services/miki_comments.dart';
import '../../services/miki_rich_text.dart';
import '../../services/ui_theme_service.dart';
import '../../utils/platform_info.dart';
import '../app_animation_kit.dart';
import '../app_tones.dart';
import '../design_kit.dart';
import '../hikka/hikka_common.dart';
import '../hikka/hikka_markdown_view.dart';
import '../hikka/hikka_notifications_page.dart';
import '../hikka/hikka_user_profile.dart';
import 'miki_media_ui.dart';
import 'miki_presence_ui.dart';

/// Hikka's comments: the «H» mark and the word by the name
const Color hikkaCommentColor = Color(0xFF7C8CF8);

/// A one-line excerpt: no markup, a spoiler's words never ([спойлер] in their place)
String _plain(String s) => HikkaMarkdown.plain(s, separator: ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// The formats of the context menu: label and the mark
const List<(String, MikiMark)> mikiFormats = [
  ('Жирний', MikiMark.bold),
  ('Курсив', MikiMark.italic),
  ('Спойлер', MikiMark.spoiler),
  ('Висувний блок', MikiMark.block),
];

/// The field's own context menu, without the system's Share / Translate / Look up and the like: Вирізати, Копіювати,
/// Вставити and, over selected words, «Формат», whose page holds the marks (‹ back). A phone gets a pill over the
/// selection; a mouse — the usual menu at the pointer with the same items
class MikiComposerMenu extends StatefulWidget {
  final EditableTextState state;
  final double scale;
  final void Function(MikiMark mark) onFormat;

  const MikiComposerMenu({super.key, required this.state, required this.scale, required this.onFormat});

  @override
  State<MikiComposerMenu> createState() => _MikiComposerMenuState();
}

class _MikiComposerMenuState extends State<MikiComposerMenu> {
  bool _formats = false;

  static const _labels = {
    ContextMenuButtonType.cut: 'Вирізати',
    ContextMenuButtonType.copy: 'Копіювати',
    ContextMenuButtonType.paste: 'Вставити',
    ContextMenuButtonType.selectAll: 'Виділити все',
  };

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final scale = widget.scale;
    final sel = state.textEditingValue.selection;
    final selected = sel.isValid && !sel.isCollapsed;
    // Only the system's own edits, in our words; select all — only with nothing selected
    final basic = [
      for (final i in state.contextMenuButtonItems)
        if (_labels.containsKey(i.type) && !(selected && i.type == ContextMenuButtonType.selectAll)) ContextMenuButtonItem(type: i.type, label: _labels[i.type], onPressed: i.onPressed),
    ];
    if (!AppPlatform.isMobile) {
      return AdaptiveTextSelectionToolbar.buttonItems(
        anchors: state.contextMenuAnchors,
        buttonItems: [
          ...basic,
          if (selected)
            for (final (label, mark) in mikiFormats) ContextMenuButtonItem(label: label, onPressed: () => widget.onFormat(mark)),
        ],
      );
    }
    Widget item(String key, {String? label, IconData? icon, required VoidCallback? onTap}) => InkWell(
          key: ValueKey('menu-$key'),
          onTap: onTap,
          borderRadius: uiTheme.borderRadius(12 * scale),
          // As wide as the words (the toolbar measures its items to fit them in a row)
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: 44 * scale, minWidth: 44 * scale),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: (label != null ? 14 : 10) * scale),
              child: Center(
                widthFactor: 1,
                child: label != null
                    ? Text(label, style: hikkaStyle(14.5 * scale, weight: FontWeight.w500, color: uiTheme.textPrimary))
                    : Icon(icon, size: 21 * scale, color: uiTheme.textPrimary),
              ),
            ),
          ),
        );
    final children = _formats
        ? [
            item('back', icon: Symbols.chevron_left_rounded, onTap: () => setState(() => _formats = false)),
            item('bold', icon: Symbols.format_bold_rounded, onTap: () => widget.onFormat(MikiMark.bold)),
            item('italic', icon: Symbols.format_italic_rounded, onTap: () => widget.onFormat(MikiMark.italic)),
            item('spoiler', label: 'Спойлер', onTap: () => widget.onFormat(MikiMark.spoiler)),
            item('block', label: 'Висувний блок', onTap: () => widget.onFormat(MikiMark.block)),
          ]
        : [
            for (final i in basic) item(i.type.name, label: i.label, onTap: i.onPressed),
            if (selected) item('format', label: 'Формат', onTap: () => setState(() => _formats = true)),
          ];
    if (children.isEmpty) return const SizedBox.shrink();
    final anchors = state.contextMenuAnchors;
    return TextSelectionToolbar(
      anchorAbove: anchors.primaryAnchor,
      anchorBelow: anchors.secondaryAnchor ?? anchors.primaryAnchor,
      toolbarBuilder: (context, child) => Material(
        key: const ValueKey('composer-menu'),
        color: uiTheme.bgElevated,
        elevation: 6,
        shadowColor: Colors.black54,
        shape: RoundedRectangleBorder(borderRadius: uiTheme.borderRadius(16 * scale)),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: EdgeInsets.symmetric(horizontal: 4 * scale), child: child),
      ),
      children: children,
    );
  }
}

/// The comments of a title: a tile; open — a sheet (phone) or a panel in place (PC)
class MikiCommentsSection extends StatefulWidget {
  final TitleComments feed;
  final double scale;
  final double pad;

  /// Open at once (PC; the route remembers it)
  final bool open;
  final ValueChanged<bool>? onOpen;

  /// The clock (tests)
  final DateTime Function()? now;

  const MikiCommentsSection({super.key, required this.feed, required this.scale, required this.pad, this.open = false, this.onOpen, this.now});

  @override
  State<MikiCommentsSection> createState() => _MikiCommentsSectionState();
}

class _MikiCommentsSectionState extends State<MikiCommentsSection> {
  late bool _open = widget.open && !AppPlatform.isMobile;

  TitleComments get _feed => widget.feed;
  double get _scale => widget.scale;

  @override
  void initState() {
    super.initState();
    _feed.addListener(_changed);
    unawaited(_feed.start());
  }

  @override
  void didUpdateWidget(MikiCommentsSection old) {
    super.didUpdateWidget(old);
    if (old.feed != widget.feed) {
      old.feed.removeListener(_changed);
      widget.feed.addListener(_changed);
      unawaited(widget.feed.start());
    }
  }

  @override
  void dispose() {
    _feed.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _setOpen(bool v) {
    setState(() => _open = v);
    widget.onOpen?.call(v);
  }

  Future<void> _openFeed() async {
    if (!AppPlatform.isMobile) {
      _setOpen(true);
      return;
    }
    final scale = _scale;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      // The sheet's colour moves with the finger inside [MikiPullSheet]
      backgroundColor: Colors.transparent,
      elevation: 0,
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.88,
        child: MikiPullSheet(
          scale: scale,
          onClosed: () => Navigator.of(ctx).pop(),
          builder: (scroll) => MikiCommentsPanel(feed: _feed, scale: scale, now: widget.now, scroll: scroll, onClose: () => Navigator.of(ctx).pop()),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scale = _scale;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: widget.pad, vertical: 8 * scale),
      // A wide window: a column of reading width on the left, not lines across the whole page
      child: Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 860 * scale),
          child: AppAnimatedSize(
            duration: AppAnim.medium,
            alignment: Alignment.topCenter,
            child: DecoratedBox(
              key: const ValueKey('comments-tile'),
              decoration: BoxDecoration(color: uiTheme.bgSurface, borderRadius: uiTheme.borderRadius(16 * scale)),
              child: _open
                  ? SizedBox(height: 680 * scale, child: MikiCommentsPanel(feed: _feed, scale: scale, now: widget.now, onClose: () => _setOpen(false), inline: true))
                  : _tile(),
            ),
          ),
        ),
      ),
    );
  }

  /// Closed: the count and the newest one or two; nothing yet — the field to write the first
  Widget _tile() {
    final scale = _scale;
    final items = _feed.items.take(2).toList();
    final me = MikiAccount.instance.me;
    final count = _feed.count;
    return InkWell(
      key: const ValueKey('comments-open'),
      borderRadius: uiTheme.borderRadius(16 * scale),
      onTap: () => unawaited(_openFeed()),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16 * scale, 14 * scale, 16 * scale, 14 * scale),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Text('Коментарі', style: hikkaStyle(16 * scale, weight: FontWeight.bold)),
              if (count > 0) ...[
                SizedBox(width: 8 * scale),
                Text(HikkaText.compact(count), key: const ValueKey('comments-count'), style: hikkaStyle(14 * scale, color: uiTheme.textMuted)),
              ],
              const Spacer(),
              Icon(Symbols.unfold_more_rounded, size: 20 * scale, color: uiTheme.textMuted),
            ]),
            SizedBox(height: 12 * scale),
            if (_feed.loading && items.isEmpty)
              SizedBox(height: 36 * scale, child: Center(child: SizedBox.square(dimension: 18 * scale, child: CircularProgressIndicator(strokeWidth: 2, color: uiTheme.accentColor))))
            else if (items.isEmpty)
              Row(children: [
                HikkaProfileAvatar(name: me?.displayName ?? '?', avatar: me?.avatar ?? '', size: 32 * scale, scale: scale),
                SizedBox(width: 12 * scale),
                Expanded(
                  child: Container(
                    height: 36 * scale,
                    alignment: Alignment.centerLeft,
                    padding: EdgeInsets.symmetric(horizontal: 14 * scale),
                    decoration: BoxDecoration(color: AppTones.plate, borderRadius: BorderRadius.circular(18 * scale)),
                    child: Text('Додайте коментар…', style: hikkaStyle(13.5 * scale, color: uiTheme.textMuted)),
                  ),
                ),
              ])
            else
              for (final c in items) _preview(c),
          ],
        ),
      ),
    );
  }

  Widget _preview(FeedComment f) {
    final scale = _scale;
    final (name, avatar, text) = switch (f) {
      MikiFeedComment(:final c) => (
          c.author.displayName,
          c.author.avatar ?? '',
          c.deleted
              ? 'Коментар видалено'
              : [if (c.text.trim().isNotEmpty) _plain(MikiComment.plainQuote(c.text)), if (c.media != null) (c.media!.isGif ? '[ґіфка]' : '[стікер]')].join(' '),
        ),
      HikkaFeedComment(:final c) => (c.author.username, c.author.avatar, _plain(c.text)),
    };
    final hikka = f is HikkaFeedComment;
    return Padding(
      padding: EdgeInsets.only(bottom: 8 * scale),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HikkaProfileAvatar(name: name, avatar: avatar, size: 32 * scale, scale: scale),
          SizedBox(width: 12 * scale),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: name, style: hikkaStyle(13 * scale, weight: FontWeight.w600, color: hikka ? hikkaCommentColor : uiTheme.textMuted)),
                TextSpan(text: '  $text', style: hikkaStyle(13.5 * scale, color: uiTheme.textPrimary, height: 1.4)),
              ]),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// A phone sheet that a pull down closes: at the very top of the list the pull moves the whole sheet with the finger,
/// pushing back up moves it back before the list scrolls again; let go — it closes when pulled past a third or flung
/// down fast enough, else springs back. The speed of the fling sets how fast it leaves
class MikiPullSheet extends StatefulWidget {
  final double scale;
  final VoidCallback onClosed;
  final Widget Function(ScrollController scroll) builder;

  const MikiPullSheet({super.key, required this.scale, required this.onClosed, required this.builder});

  /// A fling faster than this (dp a second) closes whatever the distance
  static const double flingClose = 700;

  @override
  State<MikiPullSheet> createState() => _MikiPullSheetState();
}

class _MikiPullSheetState extends State<MikiPullSheet> with SingleTickerProviderStateMixin {
  final ScrollController _scroll = ScrollController();
  late final AnimationController _settle = AnimationController.unbounded(vsync: this)..addListener(() => setState(() => _drag = _settle.value));
  double _drag = 0;
  double _height = 1;
  bool _closing = false;

  @override
  void dispose() {
    _settle.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification n) {
    if (_closing || n.metrics.axis != Axis.vertical || !_ofList(n)) return false;
    if (n is OverscrollNotification && n.dragDetails != null && n.overscroll < 0 && n.metrics.pixels <= n.metrics.minScrollExtent) {
      // Pulling down at the top: the sheet follows the finger
      _settle.stop();
      setState(() => _drag = (_drag - n.overscroll).clamp(0.0, _height));
    } else if (n is ScrollUpdateNotification && n.dragDetails != null && _drag > 0 && n.metrics.pixels > n.metrics.minScrollExtent) {
      // Pushing back up while the sheet is lowered: the sheet rises first, the list stays at its top
      final back = n.metrics.pixels - n.metrics.minScrollExtent;
      _scroll.jumpTo(n.metrics.minScrollExtent);
      setState(() => _drag = (_drag - back).clamp(0.0, _height));
    } else if (n is ScrollEndNotification && _drag > 0) {
      _release(n.dragDetails?.primaryVelocity ?? 0);
    }
    return false;
  }

  /// Only the list of comments moves the sheet: the field's own scrolling (many lines) leaves it alone
  bool _ofList(ScrollNotification n) {
    final ctx = n.context;
    return ctx != null && Scrollable.maybeOf(ctx)?.widget.controller == _scroll;
  }

  void _release(double velocity) {
    final close = velocity > MikiPullSheet.flingClose || (_drag > _height / 3 && velocity > -MikiPullSheet.flingClose);
    if (close) {
      _closing = true;
      // The rest of the way at the fling's speed (not slower than a short slide)
      final left = _height - _drag;
      final speed = velocity > 0 ? velocity : 0.0;
      final ms = speed > 0 ? (left / speed * 1000).clamp(90.0, 260.0) : 220.0;
      _settle.value = _drag;
      unawaited(_settle.animateTo(_height, duration: Duration(milliseconds: ms.round()), curve: Curves.easeOutCubic).then((_) {
        if (mounted) widget.onClosed();
      }));
    } else {
      _settle.value = _drag;
      unawaited(_settle.animateTo(0, duration: const Duration(milliseconds: 260), curve: Curves.easeOutBack));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    return LayoutBuilder(builder: (context, box) {
      _height = box.maxHeight.isFinite ? box.maxHeight : 600;
      return Transform.translate(
        offset: Offset(0, _drag.clamp(0.0, _height)),
        child: DecoratedBox(
          key: const ValueKey('comments-sheet'),
          decoration: BoxDecoration(color: uiTheme.bgSurface, borderRadius: BorderRadius.vertical(top: Radius.circular(20 * scale))),
          child: ClipRRect(
            borderRadius: BorderRadius.vertical(top: Radius.circular(20 * scale)),
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              // No glow or stretch at the top: the pull moves the sheet instead
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(overscroll: false, physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics())),
                child: widget.builder(_scroll),
              ),
            ),
          ),
        ),
      );
    });
  }
}

/// The whole feed: «Коментарі: N» with a cross above, the list, the field pinned below. The same in a sheet (phone)
/// and a panel in place (PC, [inline])
class MikiCommentsPanel extends StatefulWidget {
  final TitleComments feed;
  final double scale;
  final VoidCallback onClose;
  final bool inline;
  final DateTime Function()? now;

  /// The list's controller from outside (the sheet that follows a pull down at the top)
  final ScrollController? scroll;

  const MikiCommentsPanel({super.key, required this.feed, required this.scale, required this.onClose, this.inline = false, this.now, this.scroll});

  @override
  State<MikiCommentsPanel> createState() => _MikiCommentsPanelState();
}

class _MikiCommentsPanelState extends State<MikiCommentsPanel> {
  /// The words with their formatting drawn in place; [MikiRichController.markdown] is what goes
  final MikiRichController _text = MikiRichController();
  final TextEditingController _blockLabel = TextEditingController();
  final FocusNode _blockLabelFocus = FocusNode();
  final FocusNode _focus = FocusNode();
  late final ScrollController _scroll = widget.scroll ?? ScrollController();
  ReplyTarget? _to;
  MikiComment? _editing;

  /// The words the editing started from: the same again leaves the comment alone (no «змінено»)
  String _editFrom = '';
  bool _sending = false;
  final Set<String> _branches = {};

  /// The sticker or GIF to go with the comment
  MikiPicked? _media;

  /// How the sticker or GIF goes: open, under a spoiler, or in a block with [_mediaLabel] on it
  MikiMediaHide? _mediaHide;
  final TextEditingController _mediaLabel = TextEditingController();

  TitleComments get _feed => widget.feed;
  double get _scale => widget.scale;

  @override
  void initState() {
    super.initState();
    _feed.addListener(_changed);
    _focus.addListener(_changed);
    _text.addListener(_changed);
    _text.styleOf = _markStyle;
    unawaited(_feed.start());
  }

  @override
  void dispose() {
    _feed.removeListener(_changed);
    _text.dispose();
    _blockLabel.dispose();
    _blockLabelFocus.dispose();
    _mediaLabel.dispose();
    _focus.dispose();
    if (widget.scroll == null) _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _reply(FeedComment to, FeedComment root) {
    setState(() {
      _editing = null;
      _to = ReplyTarget(to, root);
      _branches.add(root.key);
    });
    _focus.requestFocus();
  }

  void _startEdit(MikiComment c) {
    setState(() {
      _to = null;
      _editing = c;
      final (words, marks) = MikiRichController.fromMarkdown(c.text.replaceAllMapped(RegExp(r'<@([\w-]{6,128})>'), (m) => '@${c.mentions[m[1]]?.handle ?? '…'}'));
      _text.setRich(words, marks);
      _editFrom = _text.markdown.trim();
    });
    _focus.requestFocus();
  }

  /// The tab the picker opened on last time (stickers at first)
  static bool _lastGif = false;

  Future<void> _pickMedia() async {
    final picked = await showMikiMediaPicker(context, scale: _scale, gif: _lastGif);
    if (picked != null && mounted) {
      _lastGif = picked.pack.isGif;
      setState(() => _media = picked);
    }
  }

  /// How a mark looks in the field: the same as in the comment, a spoiler under a plate, a block's lines tinted
  TextStyle _markStyle(MikiMark mark, TextStyle base) => switch (mark) {
        MikiMark.bold => base.copyWith(fontWeight: FontWeight.w700),
        MikiMark.italic => base.copyWith(fontStyle: FontStyle.italic),
        MikiMark.spoiler => base.copyWith(backgroundColor: uiTheme.textMuted.withValues(alpha: .35)),
        MikiMark.block => base.copyWith(backgroundColor: uiTheme.accentColor.withValues(alpha: .22)),
      };

  /// The block the cursor is in: its label above the field, and «Прибрати» to take the block off
  Widget? _blockBar(double scale) {
    final sel = _text.selection;
    final block = sel.isValid ? _text.blockAt(sel.baseOffset) : null;
    if (block == null) return null;
    if (_blockLabel.text != (block.label ?? '') && !_blockLabelFocus.hasFocus) _blockLabel.text = block.label ?? '';
    return Padding(
      key: const ValueKey('composer-block'),
      padding: EdgeInsets.only(bottom: 6 * scale, left: 4 * scale),
      child: Row(children: [
        Icon(Symbols.visibility_rounded, size: 16 * scale, color: uiTheme.accentColor),
        SizedBox(width: 6 * scale),
        Text('Висувний блок:', style: hikkaStyle(12.5 * scale, color: uiTheme.textMuted)),
        SizedBox(width: 6 * scale),
        Expanded(
          child: TextField(
            key: const ValueKey('composer-block-label'),
            controller: _blockLabel,
            focusNode: _blockLabelFocus,
            maxLength: 40,
            style: hikkaStyle(13 * scale, color: uiTheme.textPrimary),
            onChanged: (v) {
              final now = _text.blockAt(_text.selection.baseOffset) ?? block;
              _text.setBlockLabel(now, v.trim().isEmpty ? mikiBlockLabel : v);
            },
            decoration: InputDecoration(
              isDense: true,
              counterText: '',
              hintText: mikiBlockLabel,
              hintStyle: hikkaStyle(13 * scale, color: uiTheme.textMuted),
              filled: true,
              fillColor: AppTones.plate,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10 * scale), borderSide: BorderSide.none),
              contentPadding: EdgeInsets.symmetric(horizontal: 10 * scale, vertical: 7 * scale),
            ),
          ),
        ),
        TextButton(
          key: const ValueKey('composer-block-remove'),
          onPressed: () => _text.removeMark(block),
          child: Text('Прибрати', style: hikkaStyle(12.5 * scale, weight: FontWeight.w600, color: uiTheme.textSecondary)),
        ),
      ]),
    );
  }

  /// Under the picked sticker or GIF: open, under a spoiler, or in a block (with a field for its label)
  Widget _mediaHideChoice(double scale) {
    Widget chip(MikiMediaHide? v, String label) {
      final on = _mediaHide == v;
      return InkWell(
        key: ValueKey('media-hide-${v?.name ?? 'none'}'),
        borderRadius: BorderRadius.circular(14 * scale),
        onTap: () => setState(() => _mediaHide = v),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: 10 * scale, vertical: 6 * scale),
          decoration: BoxDecoration(
            color: on ? AppTones.accentWash : AppTones.plate,
            borderRadius: BorderRadius.circular(14 * scale),
            border: Border.all(color: on ? uiTheme.accentColor.withValues(alpha: .6) : Colors.transparent),
          ),
          child: Text(label, style: hikkaStyle(12.5 * scale, weight: FontWeight.w600, color: on ? uiTheme.accentColor : uiTheme.textSecondary)),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Wrap(spacing: 6 * scale, runSpacing: 6 * scale, children: [
        chip(null, 'Відкрито'),
        chip(MikiMediaHide.spoiler, 'Спойлер'),
        chip(MikiMediaHide.block, 'Висувний блок'),
      ]),
      if (_mediaHide == MikiMediaHide.block)
        Padding(
          padding: EdgeInsets.only(top: 6 * scale),
          child: TextField(
            key: const ValueKey('media-label'),
            controller: _mediaLabel,
            maxLength: 40,
            style: hikkaStyle(13 * scale, color: uiTheme.textPrimary),
            decoration: InputDecoration(
              isDense: true,
              counterText: '',
              hintText: 'Підпис блоку (без нього — «Спойлер»)',
              hintStyle: hikkaStyle(13 * scale, color: uiTheme.textMuted),
              filled: true,
              fillColor: AppTones.plate,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10 * scale), borderSide: BorderSide.none),
              contentPadding: EdgeInsets.symmetric(horizontal: 10 * scale, vertical: 8 * scale),
            ),
          ),
        ),
    ]);
  }

  bool get _canSend => !_sending && (_text.text.trim().isNotEmpty || (_media != null && _editing == null));

  Future<void> _send() async {
    if (!_canSend) return;
    setState(() => _sending = true);
    final edit = _editing;
    bool ok;
    if (edit != null && _text.markdown.trim() == _editFrom) {
      ok = true;
    } else if (edit != null) {
      await _feed.edit(edit, _text.markdown);
      ok = _feed.sendError == null;
    } else {
      final m = _media;
      ok = await _feed.send(_text.markdown, to: _to, media: m == null ? null : (pack: m.pack.id, id: m.item.id, hide: _mediaHide, label: _mediaLabel.text));
    }
    if (!mounted) return;
    final top = _to == null && edit == null;
    setState(() {
      _sending = false;
      if (ok) {
        _text.clear();
        if (_to != null) _branches.add(_to!.root.key);
        _to = null;
        _editing = null;
        _media = null;
        _mediaHide = null;
        _mediaLabel.clear();
      }
    });
    // A new comment is at the top: show it
    if (ok && top && _scroll.hasClients) unawaited(_scroll.animateTo(0, duration: AppAnim.medium, curve: AppAnim.easeOut));
  }

  @override
  Widget build(BuildContext context) {
    final scale = _scale;
    final items = _feed.items;
    final mikiErr = _feed.mikiError;
    final hikkaErr = _feed.hikkaError;
    return Column(
      children: [
        // «Коментарі: N» in the middle, the cross on the right
        SizedBox(
          height: 52 * scale,
          width: double.infinity,
          child: Stack(alignment: Alignment.center, children: [
            Text(
              _feed.count > 0 ? 'Коментарі: ${HikkaText.count(_feed.count)}' : 'Коментарі',
              key: const ValueKey('comments-title'),
              style: hikkaStyle(15 * scale, weight: FontWeight.w700),
            ),
            Positioned(
              right: 8 * scale,
              child: IconButton(
                key: const ValueKey('comments-close'),
                tooltip: widget.inline ? 'Згорнути' : 'Закрити',
                onPressed: widget.onClose,
                style: IconButton.styleFrom(backgroundColor: AppTones.plate),
                icon: Icon(widget.inline ? Symbols.unfold_less_rounded : Symbols.close_rounded, size: 20 * scale, color: uiTheme.textSecondary),
              ),
            ),
          ]),
        ),
        Expanded(
          child: ListView(
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(14 * scale, 0, 14 * scale, 12 * scale),
            children: [
              if (mikiErr != null || hikkaErr != null)
                Padding(
                  padding: EdgeInsets.only(bottom: 8 * scale),
                  child: Text(
                    [if (mikiErr != null) 'Коментарі Miki Miki не завантажилися.', if (hikkaErr != null) 'Коментарі Hikka не завантажилися.'].join(' '),
                    style: hikkaStyle(12.5 * scale, color: AppTones.danger),
                  ),
                ),
              for (final f in items) ...[
                _CommentView(key: ValueKey('comment-${f.key}'), item: f, root: f, panel: this),
                ..._branch(f),
              ],
              if (!_feed.loading && items.isEmpty && mikiErr == null)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 40 * scale),
                  child: Text('Поки ніхто нічого не написав. Будьте першим!', key: const ValueKey('comments-empty'), textAlign: TextAlign.center, style: hikkaStyle(13.5 * scale, color: uiTheme.textMuted)),
                ),
              if (_feed.loading) HikkaLoading(scale: scale, height: 60),
              if (!_feed.loading && _feed.hasMore)
                Center(
                  child: TextButton(
                    key: const ValueKey('comments-more'),
                    onPressed: () => unawaited(_feed.more()),
                    child: Text('Показати ще', style: hikkaStyle(13 * scale, weight: FontWeight.w700, color: uiTheme.textSecondary)),
                  ),
                ),
            ],
          ),
        ),
        _composer(),
      ],
    );
  }

  /// A comment's replies behind «—— Переглянути відповіді: N ⌄»
  List<Widget> _branch(FeedComment top) {
    final scale = _scale;
    final n = _feed.replyCount(top);
    if (n == 0) return const [];
    final open = _branches.contains(top.key);
    final replies = _feed.repliesOf(top);
    final grey = uiTheme.textMuted;
    return [
      if (open) for (final r in replies) _CommentView(key: ValueKey('comment-${r.key}'), item: r, root: top, panel: this, small: true),
      Padding(
        padding: EdgeInsets.only(left: 50 * scale),
        child: InkWell(
          key: ValueKey('branch-${top.key}'),
          borderRadius: BorderRadius.circular(8 * scale),
          onTap: () {
            setState(() => open ? _branches.remove(top.key) : _branches.add(top.key));
            if (!open && top is HikkaFeedComment && replies.whereType<HikkaFeedComment>().length < top.c.totalReplies) {
              unawaited(_feed.loadHikkaBranch(top.c));
            }
          },
          child: SizedBox(
            height: 34 * scale,
            child: Row(children: [
              Container(width: 24 * scale, height: 1, color: AppTones.track),
              SizedBox(width: 10 * scale),
              Text(open ? 'Сховати' : 'Переглянути відповіді: $n', style: hikkaStyle(12.5 * scale, weight: FontWeight.w700, color: grey)),
              Icon(open ? Symbols.keyboard_arrow_up_rounded : Symbols.keyboard_arrow_down_rounded, size: 18 * scale, color: grey),
            ]),
          ),
        ),
      ),
    ];
  }

  /// A button inside the field: 40×44, the icon in the middle of the field's first line
  Widget _fieldButton({required Key key, required String tooltip, required IconData icon, required Color color, VoidCallback? onTap, bool fill = false}) {
    final scale = _scale;
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        key: key,
        onTap: onTap,
        radius: 20 * scale,
        child: SizedBox(width: 40 * scale, height: 44 * scale, child: Center(child: Icon(icon, size: 22 * scale, color: color, fill: fill ? 1 : 0))),
      ),
    );
  }

  Widget _composer() {
    final scale = _scale;
    final account = MikiAccount.instance;
    final to = _to;
    final edit = _editing;
    final onHikka = to != null && to.root is HikkaFeedComment && _feed.answersOnHikka;
    final canWrite = account.signedIn || onHikka;
    final keyboard = widget.inline ? 0.0 : MediaQuery.of(context).viewInsets.bottom;
    final bar = Container(
      padding: EdgeInsets.fromLTRB(12 * scale, 8 * scale, 12 * scale, 10 * scale),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: AppTones.track))),
      child: !canWrite
          ? InkWell(
              key: const ValueKey('comments-sign-in'),
              borderRadius: BorderRadius.circular(22 * scale),
              onTap: () {
                widget.onClose();
                HikkaNav.instance.setMain(MainTab.profile);
              },
              child: Container(
                height: 44 * scale,
                padding: EdgeInsets.symmetric(horizontal: 16 * scale),
                alignment: Alignment.centerLeft,
                decoration: BoxDecoration(color: AppTones.plate, borderRadius: BorderRadius.circular(22 * scale)),
                child: Text('Увійдіть в акаунт Miki Miki, щоб писати', style: hikkaStyle(13.5 * scale, color: uiTheme.textMuted)),
              ),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (to != null || edit != null)
                  Padding(
                    key: const ValueKey('composer-target'),
                    padding: EdgeInsets.only(bottom: 6 * scale, left: 4 * scale),
                    child: Row(children: [
                      Expanded(
                        child: Text(
                          edit != null
                              ? 'Редагування коментаря'
                              : onHikka
                                  ? 'Відповідь для ${to.name} — опублікується на Hikka'
                                  : to!.root is HikkaFeedComment
                                      ? 'Відповідь для ${to.name} — у Miki Miki (увійдіть у Hikka, щоб відповідати там)'
                                      : 'Відповідь для ${to.name}',
                          style: hikkaStyle(12.5 * scale, color: uiTheme.textMuted),
                        ),
                      ),
                      InkWell(
                        key: const ValueKey('composer-cancel'),
                        onTap: () => setState(() {
                          _to = null;
                          if (_editing != null) _text.clear();
                          _editing = null;
                        }),
                        child: Padding(padding: EdgeInsets.all(4 * scale), child: Icon(Symbols.close_rounded, size: 16 * scale, color: uiTheme.textMuted)),
                      ),
                    ]),
                  ),
                if (_blockBar(scale) case final bar?) bar,
                if (_media != null)
                  Padding(
                    key: const ValueKey('composer-media'),
                    padding: EdgeInsets.only(bottom: 6 * scale, left: 4 * scale),
                    child: Row(children: [
                      SizedBox(
                        width: 64 * scale,
                        height: 64 * scale,
                        child: ClipRRect(borderRadius: BorderRadius.circular(10 * scale), child: MikiMediaImage(url: _media!.item.url, scale: scale, fit: _media!.pack.isGif ? BoxFit.cover : BoxFit.contain)),
                      ),
                      SizedBox(width: 8 * scale),
                      Expanded(child: _mediaHideChoice(scale)),
                      InkWell(
                        key: const ValueKey('composer-media-remove'),
                        onTap: () => setState(() {
                          _media = null;
                          _mediaHide = null;
                        }),
                        child: Padding(padding: EdgeInsets.all(6 * scale), child: Icon(Symbols.close_rounded, size: 16 * scale, color: uiTheme.textMuted)),
                      ),
                    ]),
                  ),
                Container(
                  padding: EdgeInsets.only(left: 16 * scale, right: 4 * scale),
                  decoration: BoxDecoration(color: AppTones.plate, borderRadius: BorderRadius.circular(22 * scale)),
                  // One height for the field's line and its buttons: they stand level with the text (and stay at the
                  // last line while it grows)
                  child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('composer-field'),
                        controller: _text,
                        focusNode: _focus,
                        minLines: 1,
                        maxLines: 5,
                        maxLength: 2000,
                        style: hikkaStyle(14 * scale, color: uiTheme.textPrimary, height: 1.4),
                        // Formatting lives in the selection's menu: select words — «Жирний», «Курсив», «Спойлер»…
                        contextMenuBuilder: (context, state) => MikiComposerMenu(
                          state: state,
                          scale: scale,
                          onFormat: (mark) {
                            _text.toggle(mark);
                            state.hideToolbar();
                          },
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          counterText: '',
                          border: InputBorder.none,
                          hintText: to != null ? 'Відповідь для ${to.name}…' : 'Додати коментар…',
                          hintStyle: hikkaStyle(14 * scale, color: uiTheme.textMuted),
                          contentPadding: EdgeInsets.symmetric(vertical: 12 * scale),
                        ),
                      ),
                    ),
                    // Stickers and GIFs in one button (emoji are the keyboard's; not while editing: an edit changes the words only)
                    if (edit == null)
                      _fieldButton(
                        key: const ValueKey('composer-sticker'),
                        tooltip: 'Стікери й ґіфки',
                        icon: Symbols.sticker_rounded,
                        color: uiTheme.textMuted,
                        onTap: () => unawaited(_pickMedia()),
                      ),
                    _fieldButton(
                      key: const ValueKey('composer-send'),
                      tooltip: edit != null ? 'Зберегти' : 'Надіслати',
                      icon: edit != null ? Symbols.check_rounded : Symbols.send_rounded,
                      color: _canSend ? uiTheme.accentColor : uiTheme.textDarkMuted,
                      fill: true,
                      onTap: _canSend ? () => unawaited(_send()) : null,
                    ),
                  ]),
                ),
                if (_feed.sendError != null)
                  Padding(
                    padding: EdgeInsets.only(left: 6 * scale, top: 5 * scale),
                    child: Text(
                      _feed.sendError!,
                      key: const ValueKey('composer-note'),
                      style: hikkaStyle(11.5 * scale, color: _feed.sendError != null ? AppTones.danger : uiTheme.textDarkMuted, height: 1.35),
                    ),
                  ),
              ],
            ),
    );
    return Padding(padding: EdgeInsets.only(bottom: keyboard), child: bar);
  }
}

/// One comment in TikTok's manner: avatar, a grey name (with the role, badges, «Hikka»), the quote it answers, the
/// text; under it the date and «Відповісти», on the right a heart with the count. A long press (a right click):
/// «Не подобається», editing, deleting
class _CommentView extends StatelessWidget {
  final FeedComment item;
  final FeedComment root;
  final _MikiCommentsPanelState panel;
  final bool small;

  const _CommentView({super.key, required this.item, required this.root, required this.panel, this.small = false});

  MikiComment? get _m => item is MikiFeedComment ? (item as MikiFeedComment).c : null;
  HikkaComment? get _h => item is HikkaFeedComment ? (item as HikkaFeedComment).c : null;
  double get _scale => panel._scale;
  bool get _canAct => _m != null && !_m!.deleted && MikiAccount.instance.signedIn;

  (String, String) get _who => switch (item) {
        MikiFeedComment(:final c) => (c.author.displayName, c.author.avatar ?? ''),
        HikkaFeedComment(:final c) => (c.author.username, c.author.avatar),
      };

  void _openAuthor() {
    final m = _m;
    if (m != null) {
      HikkaNav.instance.openMikiUser(m.author.uid);
    } else {
      HikkaNav.instance.openUser(_h!.author.username, seed: _h!.author);
    }
  }

  /// The avatar; Hikka's carries a small «H» at its corner
  Widget _avatar(double size) {
    final (name, avatar) = _who;
    final pic = GestureDetector(onTap: _openAuthor, child: HikkaProfileAvatar(name: name, avatar: avatar, size: size, scale: _scale));
    if (_h == null) return pic;
    final mark = (size * 0.4).clamp(12.0 * _scale, 16.0 * _scale);
    return SizedBox.square(
      dimension: size,
      child: Stack(clipBehavior: Clip.none, children: [
        pic,
        Positioned(
          right: -2 * _scale,
          bottom: -2 * _scale,
          child: Container(
            key: const ValueKey('comment-hikka'),
            width: mark,
            height: mark,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: hikkaCommentColor, shape: BoxShape.circle, border: Border.all(color: uiTheme.bgSurface, width: 1.5 * _scale)),
            child: Text('H', style: hikkaStyle(mark * 0.6, weight: FontWeight.w800, color: Colors.white, height: 1)),
          ),
        ),
      ]),
    );
  }

  /// The long-press menu: «Не подобається», then one's own editing / deleting
  Future<void> _menu(BuildContext ctx, Offset? at) async {
    final m = _m;
    final h = _h;
    if (h != null) return _hikkaMenu(ctx, at, h);
    if (m == null || m.deleted || !_canAct && !m.canEdit && !m.canDelete) return;
    final box = ctx.findRenderObject() as RenderBox;
    final anchor = at != null ? (at & const Size(1, 1)) : appRectOf(ctx);
    final what = await showAppMenu<String>(
      ctx,
      scale: _scale,
      anchor: box.hasSize ? anchor : appRectOf(ctx),
      width: 230,
      entries: [
        if (_canAct) AppMenuEntry('down', m.myVote == -1 ? 'Прибрати «не подобається»' : 'Не подобається', icon: (c) => Icon(Symbols.thumb_down_rounded, size: 18 * _scale, color: c)),
        if (m.canEdit) AppMenuEntry('edit', 'Редагувати', icon: (c) => Icon(Symbols.edit_rounded, size: 18 * _scale, color: c)),
        if (m.canDelete) AppMenuEntry('delete', 'Видалити', danger: true, icon: (c) => Icon(Symbols.delete_rounded, size: 18 * _scale, color: c)),
      ],
    );
    if (what == null) return;
    if (what == 'down') unawaited(panel._feed.vote(m, -1));
    if (what == 'edit') panel._startEdit(m);
    if (what == 'delete') unawaited(panel._feed.delete(m));
  }

  /// A link in the comment: a mention — only one the server made; Hikka's pages — in the app; anything else leaves
  /// the app only after a look at the whole address (the words of a link can say one site and lead to another)
  Future<void> _openLink(BuildContext context, String url) async {
    if (url.startsWith('miki-user:')) {
      final uid = url.substring('miki-user:'.length);
      if (_m?.mentions.containsKey(uid) ?? false) HikkaNav.instance.openMikiUser(uid);
      return;
    }
    final target = HikkaLinkTarget.classify(url);
    if (target.isInternal) {
      unawaited(HikkaNav.instance.openLink(url));
      return;
    }
    final uri = Uri.tryParse(target.url.trim());
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) return;
    final go = await showAppConfirm(
      context,
      scale: _scale,
      title: 'Відкрити посилання?',
      message: '${uri.host}\n\n${uri.toString()}',
      action: 'Відкрити',
    );
    if (go) unawaited(HikkaNav.instance.openLink(uri.toString()));
  }

  /// Hikka's comment: «Не подобається» on Hikka itself
  Future<void> _hikkaMenu(BuildContext ctx, Offset? at, HikkaComment h) async {
    final feed = panel._feed;
    if (feed.hikkaVoteBlock(h) != null) return;
    final what = await showAppMenu<String>(
      ctx,
      scale: _scale,
      anchor: at != null ? (at & const Size(1, 1)) : appRectOf(ctx),
      width: 230,
      entries: [
        AppMenuEntry('down', h.myScore == -1 ? 'Прибрати «не подобається»' : 'Не подобається', icon: (c) => Icon(Symbols.thumb_down_rounded, size: 18 * _scale, color: c)),
      ],
    );
    if (what == 'down') unawaited(feed.voteHikka(h, -1));
  }

  /// The heart: Miki Miki's comment — a vote here; Hikka's — on Hikka; when it can't be given, says why
  VoidCallback? _heartTap() {
    final m = _m;
    final h = _h;
    final feed = panel._feed;
    if (h != null) return () => unawaited(feed.voteHikka(h, 1));
    if (m == null || m.deleted) return null;
    if (!MikiAccount.instance.signedIn) return () => feed.say('Щоб ставити вподобайки, увійдіть в акаунт Miki Miki.');
    return () => unawaited(feed.vote(m, 1));
  }

  @override
  Widget build(BuildContext context) {
    final scale = _scale;
    final m = _m;
    final h = _h;
    final now = (panel.widget.now ?? DateTime.now)();
    final (name, _) = _who;
    final grey = uiTheme.textMuted;
    final edited = m?.editedAt != null || (h != null && h.updated > h.created + 60);
    final score = m?.score ?? h?.score ?? 0;
    final liked = (m?.myVote ?? h?.myScore) == 1;
    final disliked = (m?.myVote ?? h?.myScore) == -1;
    final accent = uiTheme.accentColor;

    final body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // Name (grey) · role · badges · Hikka
      Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 5 * scale, runSpacing: 2 * scale, children: [
        GestureDetector(onTap: _openAuthor, child: Text(name, style: hikkaStyle(13 * scale, weight: FontWeight.w600, color: grey))),
        if (m?.author.role != null) MikiRoleBadge(role: m!.author.role!, scale: scale),
        for (final b in m?.author.badges ?? const <MikiBadge>[]) _Badge(badge: b, scale: scale),
        if (h != null) Text('Hikka', style: hikkaStyle(11.5 * scale, weight: FontWeight.w700, color: hikkaCommentColor)),
      ]),
      if (m?.quote != null) _Quote(quote: m!.quote!, scale: scale),
      SizedBox(height: 3 * scale),
      if (m != null && m.deleted)
        Text('Коментар видалено', style: hikkaStyle(14 * scale, color: grey).copyWith(fontStyle: FontStyle.italic))
      else if (m == null || m.text.trim().isNotEmpty)
        HikkaMarkdownView(
          source: m != null ? m.shownText : mikiSafeMarkdown(h!.text),
          scale: scale,
          fontSize: 14.5,
          lineHeight: 1.4,
          blockGap: 6,
          trimEnd: true,
          color: uiTheme.textPrimary,
          onLink: (url) => unawaited(_openLink(context, url)),
        ),
      if (m?.media != null && !m!.deleted) MikiMediaView(media: m.media!, scale: scale),
      SizedBox(height: 4 * scale),
      // Date · Відповісти … heart with the count
      Row(children: [
        Expanded(
          child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 14 * scale, runSpacing: 4 * scale, children: [
            Text('${HikkaNotificationsPage.ago(DateTime.fromMillisecondsSinceEpoch(item.at), now)}${edited ? ' · змінено' : ''}', style: hikkaStyle(12.5 * scale, color: grey)),
            if (!(m?.deleted ?? false))
              InkWell(
                key: ValueKey('reply-${item.key}'),
                onTap: () => panel._reply(item, root),
                child: Padding(padding: EdgeInsets.symmetric(vertical: 4 * scale), child: Text('Відповісти', style: hikkaStyle(12.5 * scale, weight: FontWeight.w700, color: grey))),
              ),
          ]),
        ),
        // The heart: Miki Miki's — a vote (again — taken back); Hikka's — its score
        InkWell(
          key: ValueKey(m != null ? 'vote-up-${m.id}' : 'vote-up-hk-${h!.reference}'),
          borderRadius: BorderRadius.circular(16 * scale),
          onTap: _heartTap(),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 6 * scale, vertical: 4 * scale),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(disliked ? Symbols.heart_broken_rounded : Symbols.favorite_rounded, size: 19 * scale, fill: liked ? 1 : 0, color: liked ? accent : (disliked ? AppTones.danger : grey)),
              SizedBox(width: 4 * scale),
              Text(score == 0 ? '' : (score > 0 ? HikkaText.compact(score) : '−${HikkaText.compact(-score)}'), key: ValueKey('score-text-${item.key}'), style: hikkaStyle(12.5 * scale, color: liked ? accent : grey)),
            ]),
          ),
        ),
      ]),
    ]);

    return Builder(builder: (ctx) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPressStart: (d) => unawaited(_menu(ctx, d.globalPosition)),
        onSecondaryTapUp: (d) => unawaited(_menu(ctx, d.globalPosition)),
        child: Padding(
          padding: EdgeInsets.only(left: small ? 50 * scale : 0, top: (small ? 6 : 12) * scale, bottom: 2 * scale),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _avatar((small ? 26 : 38) * scale),
            SizedBox(width: (small ? 10 : 12) * scale),
            Expanded(child: body),
          ]),
        ),
      );
    });
  }
}

/// What a reply answers: the author and the beginning of the text, behind a stripe
class _Quote extends StatelessWidget {
  final MikiQuote quote;
  final double scale;

  const _Quote({required this.quote, required this.scale});

  @override
  Widget build(BuildContext context) {
    final accent = uiTheme.accentColor;
    return Container(
      key: ValueKey('quote-${quote.id}'),
      margin: EdgeInsets.only(top: 6 * scale),
      padding: EdgeInsets.fromLTRB(10 * scale, 5 * scale, 10 * scale, 6 * scale),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: uiTheme.borderRadius(8 * scale),
        border: Border(left: BorderSide(color: accent, width: 3 * scale)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(quote.authorName, maxLines: 1, overflow: TextOverflow.ellipsis, style: hikkaStyle(12.5 * scale, weight: FontWeight.w700, color: accent)),
          Text(
            quote.deleted ? 'Коментар видалено' : (quote.text.trim().isEmpty ? 'Стікер або ґіфка' : _plain(MikiComment.plainQuote(quote.text))),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: hikkaStyle(12.5 * scale, color: uiTheme.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// A badge by a nickname: its own colour (or the plate's), maybe an icon
class _Badge extends StatelessWidget {
  final MikiBadge badge;
  final double scale;

  const _Badge({required this.badge, required this.scale});

  @override
  Widget build(BuildContext context) {
    final hex = badge.color;
    final color = hex != null ? Color(int.parse('FF${hex.substring(1)}', radix: 16)) : uiTheme.textSecondary;
    return Container(
      key: ValueKey('badge-${badge.id}'),
      padding: EdgeInsets.symmetric(horizontal: 6 * scale, vertical: 1 * scale),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: uiTheme.borderRadius(5 * scale)),
      child: Text(badge.label, style: hikkaStyle(10.5 * scale, weight: FontWeight.w700, color: color)),
    );
  }
}
