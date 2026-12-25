// Stickers and GIFs: the picker (a sheet: «Стікери» / «ГІФ», a search by the words, the sets, a grid), the picture
// in a comment, and the admin's page of the sets (`HikkaRouteKind.mikiMedia`).

import 'dart:ui' as ui;
import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../models/comment_models.dart';
import '../hikka/hikka_markdown_view.dart' show HikkaSpoilerBox;
import '../../models/miki_profile_models.dart';
import '../../services/hikka_nav.dart';
import '../../services/miki_account.dart';
import '../../services/hikka_images.dart';
import '../../services/miki_media.dart';
import '../../services/ui_theme_service.dart';
import '../app_animation_kit.dart';
import '../app_tones.dart';
import '../app_ui_kit.dart';
import '../design_kit.dart';
import '../hikka/hikka_common.dart';
import '../hikka/hikka_page_kit.dart';
import 'miki_account_ui.dart';

/// What was picked: the set and the picture
typedef MikiPicked = ({MikiMediaPack pack, MikiMediaItem item});

/// A picture from the net, fitted into its box; a quiet plate while it loads or when it does not come
class MikiMediaImage extends StatelessWidget {
  final String url;
  final double scale;
  final BoxFit fit;

  const MikiMediaImage({super.key, required this.url, required this.scale, this.fit = BoxFit.contain});

  @override
  // Through the image cache on disk: a sticker or a GIF is downloaded once, then opens at once (animations too)
  Widget build(BuildContext context) => Image(
        image: HikkaImage(url),
        fit: fit,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        frameBuilder: (context, child, frame, sync) => sync || frame != null ? child : ColoredBox(color: AppTones.plate),
        errorBuilder: (context, error, stack) => ColoredBox(
          color: AppTones.plate,
          child: Center(child: Icon(Symbols.broken_image_rounded, size: 22 * scale, color: uiTheme.textDarkMuted)),
        ),
      );
}

/// A sticker or a GIF in a comment: a sticker up to 140 dp, a GIF up to 260 dp wide, rounded
class MikiMediaView extends StatelessWidget {
  final MikiMedia media;
  final double scale;

  const MikiMediaView({super.key, required this.media, required this.scale});

  @override
  Widget build(BuildContext context) {
    final maxW = (media.isGif ? 260 : 140) * scale;
    final maxH = (media.isGif ? 260 : 140) * scale;
    var w = maxW, h = maxW / media.aspect;
    if (h > maxH) {
      h = maxH;
      w = maxH * media.aspect;
    }
    final pic = SizedBox(width: w, height: h, child: MikiMediaImage(url: media.url, scale: scale, fit: media.isGif ? BoxFit.cover : BoxFit.contain));
    final shown = media.isGif ? ClipRRect(borderRadius: BorderRadius.circular(12 * scale), child: pic) : pic;
    return Padding(
      key: const ValueKey('comment-media'),
      padding: EdgeInsets.only(top: 4 * scale),
      child: switch (media.hide) {
        null => shown,
        MikiMediaHide.spoiler => _MediaSpoiler(width: w, height: h, scale: scale, child: shown),
        MikiMediaHide.block => ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 320 * scale),
            child: HikkaSpoilerBox(
              key: const ValueKey('media-block'),
              scale: scale,
              title: media.label,
              childBuilder: () => Align(alignment: Alignment.centerLeft, child: Padding(padding: EdgeInsets.only(bottom: 6 * scale), child: shown)),
            ),
          ),
      },
    );
  }
}

/// A sticker or GIF under a spoiler: blurred and darkened with an eye on it until a tap; a tap again hides it back
class _MediaSpoiler extends StatefulWidget {
  final double width;
  final double height;
  final double scale;
  final Widget child;

  const _MediaSpoiler({required this.width, required this.height, required this.scale, required this.child});

  @override
  State<_MediaSpoiler> createState() => _MediaSpoilerState();
}

class _MediaSpoilerState extends State<_MediaSpoiler> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final r = BorderRadius.circular(12 * scale);
    return Semantics(
      button: true,
      label: _open ? 'Сховати спойлер' : 'Спойлер: показати',
      child: GestureDetector(
        key: const ValueKey('media-spoiler'),
        onTap: () => setState(() => _open = !_open),
        child: ClipRRect(
          borderRadius: r,
          child: SizedBox(
            width: widget.width,
            height: widget.height,
            child: Stack(fit: StackFit.expand, children: [
              ImageFiltered(
                enabled: !_open,
                imageFilter: ui.ImageFilter.blur(sigmaX: 22 * scale, sigmaY: 22 * scale, tileMode: TileMode.decal),
                child: widget.child,
              ),
              if (!_open) ...[
                const ColoredBox(color: Color(0x8C000000)),
                Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Symbols.visibility_rounded, size: 26 * scale, color: Colors.white),
                    SizedBox(height: 4 * scale),
                    Text('Спойлер', style: hikkaStyle(12.5 * scale, weight: FontWeight.w700, color: Colors.white)),
                  ]),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

/// The picker in a sheet; null — closed without a pick. [gif] — opens on «ГІФ»
Future<MikiPicked?> showMikiMediaPicker(BuildContext context, {required double scale, bool gif = false}) => showModalBottomSheet<MikiPicked>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: uiTheme.bgSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20 * scale))),
      builder: (ctx) => SizedBox(height: MediaQuery.of(ctx).size.height * 0.6, child: MikiMediaPicker(scale: scale, gif: gif)),
    );

class MikiMediaPicker extends StatefulWidget {
  final double scale;
  final bool gif;
  final MikiMediaApi? api;

  const MikiMediaPicker({super.key, required this.scale, this.gif = false, this.api});

  @override
  State<MikiMediaPicker> createState() => _MikiMediaPickerState();
}

class _MikiMediaPickerState extends State<MikiMediaPicker> {
  late bool _gif = widget.gif;
  final TextEditingController _q = TextEditingController();
  List<MikiMediaPack>? _packs;
  Object? _error;
  String? _pack;

  MikiMediaApi get _api => widget.api ?? MikiMediaApi.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final p = await _api.packs();
      if (mounted) setState(() => _packs = p);
    } catch (e) {
      if (mounted) setState(() => _error = e is MikiError ? e.text : e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final packs = [for (final p in _packs ?? const <MikiMediaPack>[]) if (p.isGif == _gif) p];
    final shown = _pack == null ? packs : packs.where((p) => p.id == _pack).toList();
    final found = mikiMediaSearch(shown, _q.text);
    return Column(children: [
      Padding(
        padding: EdgeInsets.fromLTRB(14 * scale, 12 * scale, 14 * scale, 8 * scale),
        child: MikiSegmented(
          scale: scale,
          labels: const ['Стікери', 'ГІФ'],
          keys: const ['picker-stickers', 'picker-gifs'],
          selected: _gif ? 1 : 0,
          onSelect: (i) => setState(() {
            _gif = i == 1;
            _pack = null;
          }),
        ),
      ),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: 14 * scale),
        child: HikkaSearchField(key: const ValueKey('picker-search'), scale: scale, controller: _q, hint: _gif ? 'Пошук ґіфок за словами' : 'Пошук стікерів за словами', onChanged: (_) => setState(() {})),
      ),
      if (packs.length > 1)
        SizedBox(
          height: 44 * scale,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.fromLTRB(14 * scale, 8 * scale, 14 * scale, 0),
            children: [
              Padding(padding: EdgeInsets.only(right: 6 * scale), child: AppPillTab(scale: scale, label: 'Усі', selected: _pack == null, onTap: () => setState(() => _pack = null))),
              for (final p in packs)
                Padding(
                  padding: EdgeInsets.only(right: 6 * scale),
                  child: AppPillTab(key: ValueKey('picker-pack-${p.id}'), scale: scale, label: p.title, selected: _pack == p.id, onTap: () => setState(() => _pack = p.id)),
                ),
            ],
          ),
        ),
      SizedBox(height: 8 * scale),
      Expanded(
        child: _error != null
            ? Center(child: Text('Не вдалося завантажити: $_error', style: hikkaStyle(13 * scale, color: AppTones.danger)))
            : _packs == null
                ? HikkaLoading(scale: scale, height: 80)
                : found.isEmpty
                    ? Center(
                        child: Text(
                          packs.isEmpty ? (_gif ? 'Ґіфок поки немає.' : 'Стікерів поки немає.') : 'За цими словами нічого.',
                          key: const ValueKey('picker-empty'),
                          style: hikkaStyle(13.5 * scale, color: uiTheme.textMuted),
                        ),
                      )
                    : GridView.builder(
                        padding: EdgeInsets.fromLTRB(14 * scale, 0, 14 * scale, 14 * scale),
                        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: (_gif ? 150 : 96) * scale, mainAxisSpacing: 8 * scale, crossAxisSpacing: 8 * scale),
                        itemCount: found.length,
                        itemBuilder: (context, i) {
                          final (p, it) = found[i];
                          return InkWell(
                            key: ValueKey('picker-item-${it.id}'),
                            borderRadius: BorderRadius.circular(10 * scale),
                            onTap: () => Navigator.of(context).pop<MikiPicked>((pack: p, item: it)),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10 * scale),
                              child: MikiMediaImage(url: it.url, scale: scale, fit: _gif ? BoxFit.cover : BoxFit.contain),
                            ),
                          );
                        },
                      ),
      ),
    ]);
  }
}

/// The admin's sets (`HikkaRouteKind.mikiMedia`): make a set, upload pictures (several at once), give each its words,
/// hide or remove; a tap on a picture — its words, a long press — remove it
class MikiMediaAdminPage extends StatefulWidget {
  final HikkaRoute route;
  final double scale;
  final double bottomInset;
  final MikiMediaApi? api;

  /// Files (tests); by default the system picker
  final Future<List<Uint8List>> Function()? pickFiles;

  /// Tests: the files every page picks
  @visibleForTesting
  static Future<List<Uint8List>> Function()? debugPickFiles;

  const MikiMediaAdminPage({super.key, required this.route, required this.scale, this.bottomInset = 0, this.api, this.pickFiles});

  @override
  State<MikiMediaAdminPage> createState() => _MikiMediaAdminPageState();
}

class _MikiMediaAdminPageState extends State<MikiMediaAdminPage> {
  late final ScrollController _scroll = AppSmoothScrollController();
  final TextEditingController _title = TextEditingController();
  bool _newGif = false;
  List<MikiMediaPack>? _packs;
  Object? _error;
  String? _busy;

  MikiMediaApi get _api => widget.api ?? MikiMediaApi.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    _title.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final p = await _api.adminPacks();
      if (mounted) {
        setState(() {
          _packs = p;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e is MikiError ? e.text : e);
    }
  }

  Future<void> _run(String what, Future<void> Function() body) async {
    setState(() => _busy = what);
    try {
      await body();
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e is MikiError ? e.text : e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<List<Uint8List>> _pick() async {
    final own = widget.pickFiles ?? MikiMediaAdminPage.debugPickFiles;
    if (own != null) return own();
    final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp', 'gif']);
    return [for (final f in r) await f.readAsBytes()];
  }

  Future<void> _upload(MikiMediaPack p) async {
    final files = await _pick();
    if (files.isEmpty) return;
    await _run('upload-${p.id}', () async {
      for (final b in files) {
        await _api.addItem(p.id, b);
      }
    });
  }

  Future<void> _tags(MikiMediaPack p, MikiMediaItem it) async {
    final tags = await showDialog<List<String>>(context: context, builder: (ctx) => _TagsDialog(item: it, scale: widget.scale));
    if (tags != null) await _run('tags', () => _api.setTags(p.id, it.id, tags));
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final pad = HikkaLayout.sidePad(context, scale);
    final admin = MikiAccount.instance.me?.role == MikiRole.admin;
    final packs = _packs;
    return HikkaPageFrame(
      scale: scale,
      controller: _scroll,
      bottomInset: widget.bottomInset,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 8 * scale, pad, 4 * scale),
          child: Text(
            'Набори стікерів і ґіфок. Користувачі лише обирають із них; ґіфки й стікери шукаються за словами, які ви дасте кожному (дотик до картинки). Довге натискання — прибрати.',
            style: hikkaStyle(13 * scale, color: uiTheme.textMuted, height: 1.45),
          ),
        ),
        if (!admin)
          Padding(padding: EdgeInsets.all(pad), child: Text('Це лише для адміністраторів Miki Miki.', style: hikkaStyle(14 * scale, color: AppTones.danger))),
        if (_error != null)
          Padding(padding: EdgeInsets.symmetric(horizontal: pad, vertical: 6 * scale), child: Text('$_error', key: const ValueKey('media-error'), style: hikkaStyle(13 * scale, color: AppTones.danger))),
        // A new set
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 12 * scale, pad, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            MikiField(key: const ValueKey('media-new-title'), scale: scale, label: 'Новий набір', hint: 'Назва, напр. «Фрірен»', controller: _title, max: 40),
            SizedBox(height: 8 * scale),
            Row(children: [
              Expanded(
                child: MikiSegmented(scale: scale, labels: const ['Стікери', 'ГІФ'], keys: const ['media-new-sticker', 'media-new-gif'], selected: _newGif ? 1 : 0, onSelect: (i) => setState(() => _newGif = i == 1)),
              ),
              SizedBox(width: 10 * scale),
              AppAccentButton(
                key: const ValueKey('media-new-save'),
                scale: scale,
                icon: Symbols.add_rounded,
                label: 'Створити',
                onTap: _busy != null || _title.text.trim().isEmpty
                    ? () {}
                    : () => unawaited(_run('new', () async {
                          await _api.savePack(title: _title.text.trim(), kind: _newGif ? 'gif' : 'sticker');
                          _title.clear();
                        })),
              ),
            ]),
          ]),
        ),
        if (packs == null && _error == null) HikkaLoading(scale: scale, height: 80),
        for (final p in packs ?? const <MikiMediaPack>[])
          Padding(
            key: ValueKey('media-pack-${p.id}'),
            padding: EdgeInsets.fromLTRB(pad, 18 * scale, pad, 0),
            child: Container(
              padding: EdgeInsets.all(12 * scale),
              decoration: BoxDecoration(color: uiTheme.bgSurface, borderRadius: uiTheme.borderRadius(14 * scale)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(
                    child: Text.rich(TextSpan(children: [
                      TextSpan(text: p.title, style: hikkaStyle(15 * scale, weight: FontWeight.bold)),
                      TextSpan(text: '  ${p.isGif ? 'ГІФ' : 'Стікери'} · ${p.items.length}${p.active ? '' : ' · сховано'}', style: hikkaStyle(12.5 * scale, color: uiTheme.textMuted)),
                    ])),
                  ),
                  IconButton(
                    key: ValueKey('media-pack-hide-${p.id}'),
                    tooltip: p.active ? 'Сховати від користувачів' : 'Показати користувачам',
                    onPressed: () => unawaited(_run('hide', () => _api.savePack(id: p.id, title: p.title, active: !p.active))),
                    icon: Icon(p.active ? Symbols.visibility_rounded : Symbols.visibility_off_rounded, size: 20 * scale, color: uiTheme.textMuted),
                  ),
                  IconButton(
                    key: ValueKey('media-pack-remove-${p.id}'),
                    tooltip: 'Видалити набір',
                    onPressed: () async {
                      final yes = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          backgroundColor: uiTheme.bgSurface,
                          title: Text('Видалити «${p.title}»?', style: hikkaStyle(16 * scale, weight: FontWeight.bold)),
                          content: Text('Набір і всі ${p.items.length} картинок зникнуть. У вже написаних коментарях вони лишаться.', style: hikkaStyle(13.5 * scale, color: uiTheme.textSecondary)),
                          actions: [
                            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Скасувати')),
                            TextButton(key: const ValueKey('media-pack-remove-yes'), onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Видалити')),
                          ],
                        ),
                      );
                      if (yes == true) await _run('remove', () => _api.removePack(p.id));
                    },
                    icon: Icon(Symbols.delete_rounded, size: 20 * scale, color: uiTheme.textMuted),
                  ),
                ]),
                SizedBox(height: 8 * scale),
                Wrap(spacing: 8 * scale, runSpacing: 8 * scale, children: [
                  for (final it in p.items)
                    InkWell(
                      key: ValueKey('media-item-${it.id}'),
                      borderRadius: BorderRadius.circular(10 * scale),
                      onTap: () => unawaited(_tags(p, it)),
                      onLongPress: () => unawaited(_run('remove-item', () => _api.removeItem(p.id, it.id))),
                      child: SizedBox(
                        width: 84 * scale,
                        child: Column(children: [
                          SizedBox(width: 84 * scale, height: 84 * scale, child: ClipRRect(borderRadius: BorderRadius.circular(10 * scale), child: MikiMediaImage(url: it.url, scale: scale, fit: p.isGif ? BoxFit.cover : BoxFit.contain))),
                          SizedBox(height: 3 * scale),
                          Text(it.tags.isEmpty ? 'без слів' : it.tags.join(', '), maxLines: 1, overflow: TextOverflow.ellipsis, style: hikkaStyle(11 * scale, color: it.tags.isEmpty ? AppTones.danger : uiTheme.textMuted)),
                        ]),
                      ),
                    ),
                  InkWell(
                    key: ValueKey('media-upload-${p.id}'),
                    borderRadius: BorderRadius.circular(10 * scale),
                    onTap: _busy != null ? null : () => unawaited(_upload(p)),
                    child: Container(
                      width: 84 * scale,
                      height: 84 * scale,
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(10 * scale), border: Border.all(color: AppTones.track, width: 1.5)),
                      child: _busy == 'upload-${p.id}'
                          ? Center(child: SizedBox.square(dimension: 20 * scale, child: CircularProgressIndicator(strokeWidth: 2, color: uiTheme.accentColor)))
                          : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                              Icon(Symbols.add_photo_alternate_rounded, size: 24 * scale, color: uiTheme.accentColor),
                              Text('Додати', style: hikkaStyle(11.5 * scale, color: uiTheme.textMuted)),
                            ]),
                    ),
                  ),
                ]),
              ]),
            ),
          ),
        SizedBox(height: 24 * scale),
      ],
    );
  }
}

/// A picture's words: the field lives as long as the dialog (closing — the words, or null)
class _TagsDialog extends StatefulWidget {
  final MikiMediaItem item;
  final double scale;

  const _TagsDialog({required this.item, required this.scale});

  @override
  State<_TagsDialog> createState() => _TagsDialogState();
}

class _TagsDialogState extends State<_TagsDialog> {
  late final TextEditingController _c = TextEditingController(text: widget.item.tags.join(', '));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    return AlertDialog(
      backgroundColor: uiTheme.bgSurface,
      title: Text('Слова для пошуку', style: hikkaStyle(16 * scale, weight: FontWeight.bold)),
      content: SizedBox(
        width: 320 * scale,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: SizedBox(width: 120 * scale, height: 120 * scale, child: MikiMediaImage(url: widget.item.url, scale: scale))),
            SizedBox(height: 12 * scale),
            MikiField(key: const ValueKey('media-tags'), scale: scale, label: 'Слова через кому', hint: 'привіт, фрірен, плаче', controller: _c, max: 300, minLines: 2, maxLines: 4),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Скасувати')),
        TextButton(key: const ValueKey('media-tags-save'), onPressed: () => Navigator.of(context).pop(mikiTagsOf(_c.text)), child: const Text('Зберегти')),
      ],
    );
  }
}
