// The Miki Miki account in the app: signing in (e-mail, Google), editing the own profile, following somebody.
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../models/miki_profile_models.dart';
import '../../services/app_log.dart';
import '../../services/hikka_auth.dart';
import '../../services/miki_account.dart';
import '../../services/ui_theme_service.dart';
import '../app_animation_kit.dart';
import '../app_tones.dart';
import '../app_ui_kit.dart';
import '../design_kit.dart';
import '../hikka/hikka_common.dart';
import '../hikka/hikka_user_profile.dart' show HikkaProfileAvatar;
import '../hikka/hikka_watch_dialogs.dart';

// ── A text field ──────────────────────────────────────────────────────────────

/// A labelled field with a counter, a prefix («@») and an error line under it
class MikiField extends StatefulWidget {
  final double scale;
  final String label;
  final String hint;
  final TextEditingController controller;
  final int? max;
  final int minLines;
  final int maxLines;
  final String? error;
  final String? note;
  final String? prefix;
  final TextInputType? keyboard;
  final bool obscure;
  final Iterable<String>? autofill;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;

  const MikiField({
    super.key,
    required this.scale,
    required this.label,
    required this.controller,
    this.hint = '',
    this.max,
    this.minLines = 1,
    this.maxLines = 1,
    this.error,
    this.note,
    this.prefix,
    this.keyboard,
    this.obscure = false,
    this.autofill,
    this.onSubmitted,
    this.onChanged,
  });

  @override
  State<MikiField> createState() => _MikiFieldState();
}

class _MikiFieldState extends State<MikiField> {
  final FocusNode _focus = FocusNode();
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_refresh);
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final max = widget.max;
    final length = widget.controller.text.characters.length;
    final error = widget.error;
    final text = hikkaStyle(14 * scale, color: uiTheme.textPrimary, height: 1.4);
    final plain = widget.keyboard != null || widget.obscure || widget.prefix != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(bottom: 6 * scale),
          child: Row(
            children: [
              Expanded(child: Text(widget.label, style: hikkaStyle(12.5 * scale, color: AppTones.caption, weight: FontWeight.w700))),
              if (max != null && widget.maxLines > 1)
                Text('$length/$max', style: hikkaStyle(11.5 * scale, color: length >= max ? AppTones.danger : uiTheme.textDarkMuted)),
            ],
          ),
        ),
        AppAnimatedContainer(
          duration: AppAnim.fast,
          curve: AppAnim.easeOut,
          padding: EdgeInsets.symmetric(horizontal: 12 * scale),
          decoration: BoxDecoration(
            color: uiTheme.bgElevated,
            borderRadius: uiTheme.borderRadius(12 * scale),
            border: Border.all(color: error != null ? AppTones.danger : (_focus.hasFocus ? uiTheme.accentBorder : uiTheme.borderSubtle)),
          ),
          child: Row(
            crossAxisAlignment: widget.maxLines > 1 ? CrossAxisAlignment.start : CrossAxisAlignment.center,
            children: [
              if (widget.prefix != null)
                Padding(padding: EdgeInsets.only(right: 2 * scale), child: Text(widget.prefix!, style: text.copyWith(color: uiTheme.textMuted))),
              Expanded(
                child: TextField(
                  controller: widget.controller,
                  focusNode: _focus,
                  minLines: widget.obscure ? 1 : widget.minLines,
                  maxLines: widget.obscure ? 1 : widget.maxLines,
                  obscureText: widget.obscure && !_shown,
                  autocorrect: !plain,
                  enableSuggestions: !plain,
                  autofillHints: widget.autofill,
                  keyboardType: widget.keyboard ?? (widget.maxLines > 1 ? TextInputType.multiline : TextInputType.text),
                  textCapitalization: plain ? TextCapitalization.none : TextCapitalization.sentences,
                  inputFormatters: [if (max != null) LengthLimitingTextInputFormatter(max)],
                  cursorColor: uiTheme.accentColor,
                  style: text,
                  onSubmitted: widget.onSubmitted,
                  onChanged: (v) {
                    widget.onChanged?.call(v);
                    if (max != null) setState(() {});
                  },
                  decoration: InputDecoration(
                    hintText: widget.hint,
                    hintStyle: hikkaStyle(14 * scale, color: uiTheme.textDarkMuted, height: 1.4),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(vertical: 11 * scale),
                  ),
                ),
              ),
              if (widget.obscure)
                IconButton(
                  tooltip: _shown ? 'Сховати пароль' : 'Показати пароль',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(_shown ? Symbols.visibility_off_rounded : Symbols.visibility_rounded, size: 19 * scale, color: uiTheme.textMuted, weight: 300),
                  onPressed: () => setState(() => _shown = !_shown),
                ),
            ],
          ),
        ),
        if (error != null)
          Padding(
            padding: EdgeInsets.only(top: 6 * scale),
            child: Text(error, style: hikkaStyle(12 * scale, color: AppTones.danger, height: 1.35)),
          )
        else if (widget.note != null)
          Padding(
            padding: EdgeInsets.only(top: 6 * scale),
            child: Text(widget.note!, style: hikkaStyle(12 * scale, color: uiTheme.textDarkMuted, height: 1.4)),
          ),
      ],
    );
  }
}

// ── Signing in ────────────────────────────────────────────────────────────────

enum _SignMode { signIn, signUp, reset }

/// How the form switches between signing in and a new account: pill tabs over the fields, a line of text under the
/// button («Немає акаунта? Створити»), or a full-width two-part switch at the very top
enum MikiModeSwitch { pills, links, segmented }

/// The Miki Miki sign-in form, right on a page: Google (in the browser) or e-mail and password; registering; a reset
/// letter. [google] — its own Google button; [googleSolid] — Google is the page's main (accent) action and the e-mail
/// button is a quiet one; [onDone] — somebody signed in
class MikiSignInForm extends StatefulWidget {
  final double scale;
  final bool signUp;
  final bool google;
  final bool googleSolid;
  final MikiModeSwitch modeSwitch;
  final VoidCallback? onDone;

  const MikiSignInForm({
    super.key,
    required this.scale,
    this.signUp = false,
    this.google = true,
    this.googleSolid = false,
    this.modeSwitch = MikiModeSwitch.pills,
    this.onDone,
  });

  @override
  State<MikiSignInForm> createState() => _MikiSignInFormState();
}

class _MikiSignInFormState extends State<MikiSignInForm> {
  late _SignMode _mode = widget.signUp ? _SignMode.signUp : _SignMode.signIn;
  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _repeat = TextEditingController();
  String? _local;
  bool _resetSent = false;

  MikiAccount get _account => MikiAccount.instance;
  double get _scale => widget.scale;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  void _setMode(_SignMode m) => setState(() {
        _mode = m;
        _local = null;
        _resetSent = false;
      });

  Future<void> _submit() async {
    final email = _email.text.trim();
    setState(() => _local = null);
    if (!email.contains('@')) return setState(() => _local = 'Перевірте адресу пошти.');
    switch (_mode) {
      case _SignMode.reset:
        if (await _account.resetPassword(email) && mounted) setState(() => _resetSent = true);
      case _SignMode.signUp:
        if (_password.text.length < 8) return setState(() => _local = 'Пароль має бути щонайменше 8 символів.');
        if (_password.text != _repeat.text) return setState(() => _local = 'Паролі не збігаються.');
        if (await _account.signUp(email, _password.text)) widget.onDone?.call();
      case _SignMode.signIn:
        if (_password.text.isEmpty) return setState(() => _local = 'Введіть пароль.');
        if (await _account.signIn(email, _password.text)) widget.onDone?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scale = _scale;
    return ListenableBuilder(
      listenable: _account,
      builder: (context, _) {
        final busy = _account.busy;
        final waiting = _account.waitingGoogle;
        final error = _local ?? (waiting ? null : _account.error);
        final muted = hikkaStyle(12.5 * scale, color: uiTheme.textDarkMuted, height: 1.45);
        if (waiting) return MikiGoogleWaiting(scale: scale);
        return AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.modeSwitch == MikiModeSwitch.segmented && _mode != _SignMode.reset) ...[
                MikiSegmented(
                  scale: scale,
                  labels: const ['Увійти', 'Новий акаунт'],
                  keys: const ['miki-mode-signin', 'miki-mode-signup'],
                  selected: _mode == _SignMode.signUp ? 1 : 0,
                  onSelect: (i) => _setMode(i == 0 ? _SignMode.signIn : _SignMode.signUp),
                ),
                SizedBox(height: 16 * scale),
              ],
              if (widget.google && _mode != _SignMode.reset) ...[
                MikiGoogleButton(scale: scale, solid: widget.googleSolid, onDone: widget.onDone),
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 14 * scale),
                  child: Row(
                    children: [
                      Expanded(child: Divider(color: AppTones.track, height: 1)),
                      Padding(padding: EdgeInsets.symmetric(horizontal: 10 * scale), child: Text('або поштою', style: muted)),
                      Expanded(child: Divider(color: AppTones.track, height: 1)),
                    ],
                  ),
                ),
              ],
              if (_mode != _SignMode.reset && widget.modeSwitch == MikiModeSwitch.pills)
                Padding(
                  padding: EdgeInsets.only(bottom: 14 * scale),
                  child: Wrap(
                    spacing: 8 * scale,
                    children: [
                      AppPillTab(key: const ValueKey('miki-mode-signin'), scale: scale, label: 'Вхід', selected: _mode == _SignMode.signIn, onTap: () => _setMode(_SignMode.signIn)),
                      AppPillTab(key: const ValueKey('miki-mode-signup'), scale: scale, label: 'Новий акаунт', selected: _mode == _SignMode.signUp, onTap: () => _setMode(_SignMode.signUp)),
                    ],
                  ),
                )
              else if (_mode == _SignMode.reset) ...[
                Text('Скидання пароля', style: hikkaStyle(15 * scale, weight: FontWeight.bold)),
                SizedBox(height: 6 * scale),
                Text('Надішлемо лист із посиланням, за яким можна задати новий пароль.', style: muted),
                SizedBox(height: 12 * scale),
              ],
              MikiField(
                key: const ValueKey('miki-email'),
                scale: scale,
                label: 'Пошта',
                hint: 'name@example.com',
                controller: _email,
                keyboard: TextInputType.emailAddress,
                autofill: const [AutofillHints.email],
                onSubmitted: (_) => unawaited(_submit()),
              ),
              if (_mode != _SignMode.reset) ...[
                SizedBox(height: 12 * scale),
                MikiField(
                  key: const ValueKey('miki-password'),
                  scale: scale,
                  label: 'Пароль',
                  controller: _password,
                  obscure: true,
                  note: _mode == _SignMode.signUp ? 'Щонайменше 8 символів.' : null,
                  autofill: [_mode == _SignMode.signUp ? AutofillHints.newPassword : AutofillHints.password],
                  onSubmitted: (_) => unawaited(_submit()),
                ),
              ],
              if (_mode == _SignMode.signUp) ...[
                SizedBox(height: 12 * scale),
                MikiField(
                  key: const ValueKey('miki-repeat'),
                  scale: scale,
                  label: 'Пароль ще раз',
                  controller: _repeat,
                  obscure: true,
                  autofill: const [AutofillHints.newPassword],
                  onSubmitted: (_) => unawaited(_submit()),
                ),
              ],
              if (_resetSent) ...[
                SizedBox(height: 12 * scale),
                Text('Якщо акаунт із цією поштою є, лист уже надіслано. Перевірте й «Спам».',
                    key: const ValueKey('miki-reset-sent'), style: hikkaStyle(13 * scale, color: uiTheme.textSecondary, height: 1.4)),
              ],
              if (error != null) ...[
                SizedBox(height: 12 * scale),
                Text(error, key: const ValueKey('miki-sign-error'), style: hikkaStyle(12.5 * scale, color: AppTones.danger, height: 1.4)),
              ],
              SizedBox(height: 16 * scale),
              if (widget.googleSolid && widget.google && _mode != _SignMode.reset)
                AppSecondaryButton(
                  key: const ValueKey('miki-submit'),
                  scale: scale,
                  icon: busy ? Symbols.hourglass_top_rounded : Symbols.mail_rounded,
                  label: _mode == _SignMode.signUp ? 'Створити акаунт' : 'Увійти поштою',
                  onTap: busy ? () {} : () => unawaited(_submit()),
                )
              else
                AppAccentButton(
                  key: const ValueKey('miki-submit'),
                  scale: scale,
                  solid: true,
                  expand: true,
                  icon: busy ? Symbols.hourglass_top_rounded : null,
                  label: switch (_mode) { _SignMode.signIn => 'Увійти', _SignMode.signUp => 'Створити акаунт', _SignMode.reset => 'Надіслати лист' },
                  onTap: busy ? () {} : () => unawaited(_submit()),
                ),
              SizedBox(height: 12 * scale),
              if (_mode == _SignMode.reset)
                Center(child: QuietAction(label: 'Назад до входу', scale: scale, onTap: () => _setMode(_SignMode.signIn)))
              else if (widget.modeSwitch == MikiModeSwitch.links)
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  runSpacing: 6 * scale,
                  children: [
                    _mode == _SignMode.signIn
                        ? QuietAction(key: const ValueKey('miki-mode-signup'), label: 'Немає акаунта? Створити', scale: scale, onTap: () => _setMode(_SignMode.signUp))
                        : QuietAction(key: const ValueKey('miki-mode-signin'), label: 'Вже є акаунт? Увійти', scale: scale, onTap: () => _setMode(_SignMode.signIn)),
                    if (_mode == _SignMode.signIn) QuietAction(label: 'Забули пароль?', scale: scale, onTap: () => _setMode(_SignMode.reset)),
                  ],
                )
              else if (_mode == _SignMode.signIn)
                Center(child: QuietAction(label: 'Забули пароль?', scale: scale, onTap: () => _setMode(_SignMode.reset))),
            ],
          ),
        );
      },
    );
  }
}

/// «Увійти через Google»: the browser opens; the page waits (with a «Скасувати»). [solid] — the page's main button
class MikiGoogleButton extends StatelessWidget {
  final double scale;
  final bool solid;
  final VoidCallback? onDone;

  const MikiGoogleButton({super.key, required this.scale, this.solid = false, this.onDone});

  void _go() => unawaited(MikiAccount.instance.signInWithGoogle().then((ok) {
        if (ok) onDone?.call();
      }));

  @override
  Widget build(BuildContext context) => solid
      ? AppAccentButton(key: const ValueKey('miki-google'), scale: scale, solid: true, expand: true, icon: Symbols.account_circle_rounded, label: 'Увійти через Google', onTap: _go)
      : AppSecondaryButton(key: const ValueKey('miki-google'), scale: scale, icon: Symbols.account_circle_rounded, label: 'Увійти через Google', onTap: _go);
}

/// A full-width switch of two or more parts (one chosen): the chosen part on an accent wash
class MikiSegmented extends StatelessWidget {
  final double scale;
  final List<String> labels;
  final List<String> keys;
  final int selected;
  final ValueChanged<int> onSelect;

  const MikiSegmented({super.key, required this.scale, required this.labels, required this.selected, required this.onSelect, this.keys = const []});

  @override
  Widget build(BuildContext context) {
    final accent = uiTheme.accentColor;
    return Container(
      height: 44 * scale,
      padding: EdgeInsets.all(4 * scale),
      decoration: BoxDecoration(color: uiTheme.bgElevated, borderRadius: uiTheme.borderRadius(14 * scale), border: Border.all(color: uiTheme.borderSubtle)),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == selected,
                child: InkWell(
                  key: i < keys.length ? ValueKey(keys[i]) : null,
                  borderRadius: uiTheme.borderRadius(10 * scale),
                  onTap: () => onSelect(i),
                  child: AnimatedContainer(
                    duration: AppAnim.fast,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: i == selected ? AppTones.accentWash : Colors.transparent,
                      borderRadius: uiTheme.borderRadius(10 * scale),
                      border: Border.all(color: i == selected ? accent : Colors.transparent),
                    ),
                    child: Text(labels[i], style: hikkaStyle(13.5 * scale, weight: FontWeight.w600, color: i == selected ? accent : uiTheme.textSecondary)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Waiting for Google in the browser
class MikiGoogleWaiting extends StatelessWidget {
  final double scale;

  const MikiGoogleWaiting({super.key, required this.scale});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(width: 18 * scale, height: 18 * scale, child: CircularProgressIndicator(strokeWidth: 2.2, color: uiTheme.accentColor)),
              SizedBox(width: 12 * scale),
              Expanded(child: Text('Чекаю на вхід у браузері…', style: hikkaStyle(13.5 * scale, weight: FontWeight.w600))),
            ],
          ),
          SizedBox(height: 10 * scale),
          Text('Відкрилась сторінка Google. Оберіть акаунт, і вхід завершиться тут сам.', style: hikkaStyle(12.5 * scale, color: uiTheme.textDarkMuted, height: 1.45)),
          SizedBox(height: 12 * scale),
          Align(alignment: Alignment.centerLeft, child: QuietAction(label: 'Скасувати', scale: scale, onTap: MikiAccount.instance.cancelGoogle)),
        ],
      );
}

/// The sign-in form in a window (from a «Стежити» of a guest)
class MikiSignInDialog extends StatelessWidget {
  final double scale;
  final bool signUp;

  const MikiSignInDialog({super.key, required this.scale, this.signUp = false});

  /// `true` if somebody signed in
  static Future<bool> show(BuildContext context, {required double scale, bool signUp = false}) async {
    final ok = await AppDialogs.show<bool>(context, builder: (_) => MikiSignInDialog(scale: scale, signUp: signUp)) == true;
    MikiAccount.instance.cancelGoogle();
    return ok;
  }

  @override
  Widget build(BuildContext context) => WatchDialogFrame(
        scale: scale,
        title: 'Вхід у Miki Miki',
        icon: Symbols.person_rounded,
        body: MikiSignInForm(scale: scale, signUp: signUp, onDone: () => Navigator.of(context).pop(true)),
        actions: [QuietAction(label: 'Закрити', scale: scale, onTap: () => Navigator.of(context).pop(false))],
      );
}

// ── Editing the own profile ──────────────────────────────────────────────────

/// The own profile's form, on a page of its own (`HikkaNav.openMikiEdit`): banner, avatar, name, nickname, about,
/// links; «Взяти з Hikka»
class MikiProfileEditForm extends StatefulWidget {
  final double scale;

  /// Picks a picture (tests give their own); null — the system file picker
  final Future<Uint8List?> Function()? pickImage;

  /// Leaves the page (saved or cancelled)
  final VoidCallback onClose;

  const MikiProfileEditForm({super.key, required this.scale, required this.onClose, this.pickImage});

  @override
  State<MikiProfileEditForm> createState() => _MikiProfileEditFormState();
}

class _LinkRow {
  final TextEditingController title;
  final TextEditingController url;
  _LinkRow(MikiLink l)
      : title = TextEditingController(text: l.title),
        url = TextEditingController(text: l.url);
  MikiLink get value => MikiLink(title: title.text.trim(), url: _withScheme(url.text.trim()));
  bool get empty => url.text.trim().isEmpty;
  void dispose() {
    title.dispose();
    url.dispose();
  }

  static String _withScheme(String u) => u.isEmpty || u.contains('://') ? u : 'https://$u';
}

class _MikiProfileEditFormState extends State<MikiProfileEditForm> {
  MikiAccount get _account => MikiAccount.instance;
  late final MikiUser _start = _account.me!;
  late final TextEditingController _name = TextEditingController(text: _start.name);
  late final TextEditingController _handle = TextEditingController(text: _start.handle);
  late final TextEditingController _bio = TextEditingController(text: _start.bio);
  late final List<_LinkRow> _links = [for (final l in _start.links) _LinkRow(l)];
  MikiImageKind? _uploading;
  String? _handleError;
  late MikiPresenceVisibility _visibility = _start.presenceVisibility;

  double get _scale => widget.scale;

  @override
  void dispose() {
    _name.dispose();
    _handle.dispose();
    _bio.dispose();
    for (final l in _links) {
      l.dispose();
    }
    super.dispose();
  }

  Future<Uint8List?> _pick() async {
    final own = widget.pickImage;
    if (own != null) return own();
    final r = await FilePicker.pickFile(type: FileType.image);
    return r?.readAsBytes();
  }

  Future<void> _image(MikiImageKind kind) async {
    final bytes = await _pick();
    if (bytes == null || !mounted) return;
    setState(() => _uploading = kind);
    await _account.setImage(kind, bytes);
    if (mounted) setState(() => _uploading = null);
  }

  Future<void> _remove(MikiImageKind kind) async {
    setState(() => _uploading = kind);
    await _account.removeImage(kind);
    if (mounted) setState(() => _uploading = null);
  }

  Future<void> _save() async {
    final me = _account.me ?? _start;
    final links = [for (final l in _links) if (!l.empty) l.value];
    final handle = _handle.text.trim().toLowerCase().replaceFirst(RegExp('^@'), '');
    setState(() => _handleError = null);
    if (handle != me.handle && !RegExp(r'^[a-z0-9_.]{3,20}$').hasMatch(handle)) {
      setState(() => _handleError = mikiErrorText('handle_bad'));
      return;
    }
    final ok = await _account.updateProfile(
      name: _name.text.trim() == me.name ? null : _name.text.trim(),
      bio: _bio.text.trim() == me.bio ? null : _bio.text.trim(),
      links: listEquals(links, me.links) ? null : links,
      handle: handle == me.handle ? null : handle,
      presenceVisibility: _visibility == me.presenceVisibility ? null : _visibility,
    );
    if (!mounted) return;
    if (ok) {
      AppLog.i('акаунт', 'профіль збережено');
      widget.onClose();
    } else if ((_account.error ?? '').contains('Нік') || (_account.error ?? '').contains('нік')) {
      setState(() => _handleError = _account.error);
    }
  }

  Widget _pictures(MikiUser me) {
    final scale = _scale;
    final avatar = 76 * scale;
    Widget spinner() => Center(child: SizedBox.square(dimension: 22 * scale, child: CircularProgressIndicator(strokeWidth: 2.2, color: uiTheme.accentColor)));
    return LayoutBuilder(builder: (context, box) {
      // The top of the card: the banner (4:5) fills the whole card, so here it shows from its top edge
      final cover = box.maxWidth * 0.6;
      return SizedBox(
        height: cover + avatar / 2 + 4 * scale,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: cover,
              child: ClipRRect(
                borderRadius: uiTheme.borderRadius(14 * scale),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (me.cover != null)
                      HikkaPoster(url: me.cover, scale: scale, aspect: 1 / 0.6, radius: 0, border: false, icon: Symbols.image_rounded, alignment: Alignment.topCenter)
                    else
                      ColoredBox(color: AppTones.accentWash),
                    if (_uploading == MikiImageKind.cover) ColoredBox(color: Colors.black38, child: spinner()),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 14 * scale,
              top: cover - avatar / 2,
              child: Container(
                padding: EdgeInsets.all(3 * scale),
                decoration: BoxDecoration(color: uiTheme.bgSurface, shape: BoxShape.circle),
                child: Stack(
                  children: [
                    HikkaProfileAvatar(name: me.displayName, avatar: me.avatar ?? '', size: avatar, scale: scale),
                    if (_uploading == MikiImageKind.avatar)
                      SizedBox.square(dimension: avatar, child: DecoratedBox(decoration: const BoxDecoration(color: Colors.black38, shape: BoxShape.circle), child: spinner())),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    });
  }

  Widget _pictureButtons(MikiUser me) {
    final scale = _scale;
    final idle = _uploading == null;
    return Wrap(
      spacing: 8 * scale,
      runSpacing: 8 * scale,
      children: [
        AppSecondaryButton(key: const ValueKey('edit-avatar'), scale: scale, expand: false, icon: Symbols.account_circle_rounded, label: 'Аватар', onTap: idle ? () => unawaited(_image(MikiImageKind.avatar)) : () {}),
        AppSecondaryButton(key: const ValueKey('edit-cover'), scale: scale, expand: false, icon: Symbols.panorama_rounded, label: 'Банер', onTap: idle ? () => unawaited(_image(MikiImageKind.cover)) : () {}),
        if (me.avatar != null) QuietAction(label: 'Прибрати аватар', scale: scale, onTap: () => idle ? unawaited(_remove(MikiImageKind.avatar)) : null),
        if (me.cover != null) QuietAction(label: 'Прибрати банер', scale: scale, onTap: () => idle ? unawaited(_remove(MikiImageKind.cover)) : null),
      ],
    );
  }

  Widget _linksBlock() {
    final scale = _scale;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Посилання', style: hikkaStyle(12.5 * scale, color: AppTones.caption, weight: FontWeight.w700)),
        SizedBox(height: 6 * scale),
        for (var i = 0; i < _links.length; i++)
          Padding(
            key: ObjectKey(_links[i]),
            padding: EdgeInsets.only(bottom: 8 * scale),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                SizedBox(width: 120 * scale, child: MikiField(scale: scale, label: 'Назва', hint: 'GitHub', controller: _links[i].title, max: 30)),
                SizedBox(width: 8 * scale),
                Expanded(child: MikiField(scale: scale, label: 'Адреса', hint: 'https://…', controller: _links[i].url, keyboard: TextInputType.url)),
                IconButton(
                  tooltip: 'Прибрати посилання',
                  icon: Icon(Symbols.close_rounded, size: 20 * scale, color: uiTheme.textMuted, weight: 300),
                  onPressed: () => setState(() => _links.removeAt(i).dispose()),
                ),
              ],
            ),
          ),
        if (_links.length < 6)
          Align(
            alignment: Alignment.centerLeft,
            child: QuietAction(label: '+ Додати посилання', scale: scale, onTap: () => setState(() => _links.add(_LinkRow(const MikiLink(url: ''))))),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scale = _scale;
    return ListenableBuilder(
      listenable: _account,
      builder: (context, _) {
        final me = _account.me ?? _start;
        final busy = _account.busy && _uploading == null;
        final hikka = HikkaAuth.instance.signedIn;
        final pictures = <Widget>[
              _pictures(me),
              SizedBox(height: 10 * scale),
              _pictureButtons(me),
              Padding(
                padding: EdgeInsets.only(top: 8 * scale),
                child: Text('Банер — тло всієї картки профілю (4:5, 1200×1500), аватар — коло. Картинка до 8 МБ.', style: hikkaStyle(12 * scale, color: uiTheme.textDarkMuted, height: 1.4)),
              ),
              if (hikka) ...[
                SizedBox(height: 12 * scale),
                AppSecondaryButton(
                  key: const ValueKey('edit-import-hikka'),
                  scale: scale,
                  icon: Symbols.download_rounded,
                  label: 'Взяти з Hikka',
                  onTap: () => unawaited(_account.importHikka().then((ok) {
                    if (!ok || !mounted) return;
                    final u = _account.me!;
                    setState(() {
                      _bio.text = u.bio;
                      for (final l in _links) {
                        l.dispose();
                      }
                      _links
                        ..clear()
                        ..addAll([for (final l in u.links) _LinkRow(l)]);
                      _handle.text = u.handle;
                    });
                  })),
                ),
              ],
              if (hikka)
                Padding(
                  padding: EdgeInsets.only(top: 6 * scale),
                  child: Text('Аватар, банер, опис і посилання скопіюються з Hikka один раз; далі вони ваші.', style: hikkaStyle(12 * scale, color: uiTheme.textDarkMuted, height: 1.4)),
                ),
        ];
        final fields = <Widget>[
              MikiField(key: const ValueKey('edit-name'), scale: scale, label: 'Імʼя', hint: 'Як вас називати', controller: _name, max: 40),
              SizedBox(height: 12 * scale),
              MikiField(
                key: const ValueKey('edit-handle'),
                scale: scale,
                label: 'Нік',
                prefix: '@',
                controller: _handle,
                max: 20,
                error: _handleError,
                note: 'Латинські літери, цифри, «_» і «.». Змінювати — раз на 14 днів; старий нік ще 30 днів веде до вас.',
              ),
              SizedBox(height: 12 * scale),
              MikiField(key: const ValueKey('edit-bio'), scale: scale, label: 'Про себе', controller: _bio, max: 500, minLines: 3, maxLines: 8),
              SizedBox(height: 16 * scale),
              _linksBlock(),
              SizedBox(height: 16 * scale),
              Text('Хто бачить, що я в мережі й що дивлюсь', style: hikkaStyle(12.5 * scale, color: AppTones.caption, weight: FontWeight.w700)),
              SizedBox(height: 6 * scale),
              MikiSegmented(
                scale: scale,
                labels: [for (final v in MikiPresenceVisibility.values) v.label],
                keys: [for (final v in MikiPresenceVisibility.values) 'edit-presence-${v.name}'],
                selected: _visibility.index,
                onSelect: (i) => setState(() => _visibility = MikiPresenceVisibility.values[i]),
              ),
              Padding(
                padding: EdgeInsets.only(top: 6 * scale),
                child: Text(
                  'Зелене коло біля аватарки — в мережі, акцентне — дивиться. Рядок «Переглядає …» показує тайтл і час серії; власні файли не показуються ніколи.',
                  style: hikkaStyle(12 * scale, color: uiTheme.textDarkMuted, height: 1.4),
                ),
              ),
              if (_account.error != null && _handleError == null) ...[
                SizedBox(height: 12 * scale),
                Text(_account.error!, key: const ValueKey('edit-error'), style: hikkaStyle(12.5 * scale, color: AppTones.danger, height: 1.4)),
              ],
              SizedBox(height: 20 * scale),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  QuietAction(label: 'Скасувати', scale: scale, onTap: widget.onClose),
                  SizedBox(width: 14 * scale),
                  AppAccentButton(
                    key: const ValueKey('edit-save'),
                    scale: scale,
                    solid: true,
                    icon: busy ? Symbols.hourglass_top_rounded : Symbols.check_rounded,
                    label: 'Зберегти',
                    onTap: busy || _uploading != null ? () {} : () => unawaited(_save()),
                  ),
                ],
              ),
        ];
        // A wide page: the pictures as wide as the profile card on the left, the fields on the right
        return LayoutBuilder(builder: (context, box) {
          if (box.maxWidth < 720 * scale) {
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...pictures, SizedBox(height: 18 * scale), ...fields]);
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 340 * scale, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: pictures)),
              SizedBox(width: 28 * scale),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: fields)),
            ],
          );
        });
      },
    );
  }
}

// ── Following ─────────────────────────────────────────────────────────────────

/// «Стежити» / «Ви стежите»: by id; a guest gets the sign-in window
class MikiFollowButton extends StatefulWidget {
  final double scale;
  final String uid;
  final bool following;

  /// The other one's profile with the new counters
  final ValueChanged<MikiUser>? onChanged;
  final bool compact;

  const MikiFollowButton({super.key, required this.scale, required this.uid, required this.following, this.onChanged, this.compact = false});

  @override
  State<MikiFollowButton> createState() => _MikiFollowButtonState();
}

class _MikiFollowButtonState extends State<MikiFollowButton> {
  late bool _following = widget.following;
  bool _busy = false;

  @override
  void didUpdateWidget(MikiFollowButton old) {
    super.didUpdateWidget(old);
    if (old.following != widget.following || old.uid != widget.uid) _following = widget.following;
  }

  Future<void> _toggle() async {
    if (_busy) return;
    if (!MikiAccount.instance.signedIn) {
      await MikiSignInDialog.show(context, scale: widget.scale);
      return;
    }
    final want = !_following;
    setState(() {
      _busy = true;
      _following = want;
    });
    try {
      final user = await MikiSocial.instance.setFollow(widget.uid, want);
      MikiAccount.instance.noteFollowing(want ? 1 : -1);
      widget.onChanged?.call(user);
    } on MikiError catch (e) {
      if (mounted) {
        setState(() => _following = !want);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(e.text)));
      }
    } catch (e) {
      AppLog.w('акаунт', 'стежити: $e');
      if (mounted) setState(() => _following = !want);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    if (_following) {
      return AppSecondaryButton(
        key: ValueKey('follow-${widget.uid}'),
        scale: scale,
        expand: false,
        icon: Symbols.check_rounded,
        label: widget.compact ? 'Стежите' : 'Ви стежите',
        onTap: () => unawaited(_toggle()),
      );
    }
    return AppAccentButton(
      key: ValueKey('follow-${widget.uid}'),
      scale: scale,
      solid: !widget.compact,
      icon: Symbols.person_add_rounded,
      label: 'Стежити',
      onTap: () => unawaited(_toggle()),
    );
  }
}
