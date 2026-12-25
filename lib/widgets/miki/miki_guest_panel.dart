// "Профіль" of a guest: signing in to Miki Miki right on the page, no cards, no windows: «Гість» on the left, a
// two-part switch «Увійти / Новий акаунт» on top, Google, the e-mail form; Hikka is a quiet row under it.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/hikka_auth.dart';
import '../../services/ui_theme_service.dart';
import '../app_tones.dart';
import '../design_kit.dart';
import '../hikka/hikka_account_ui.dart';
import '../hikka/hikka_common.dart';
import '../line_icons.dart';
import 'miki_account_ui.dart';

class MikiGuestPanel extends StatelessWidget {
  final double scale;
  final double pad;

  const MikiGuestPanel({super.key, required this.scale, required this.pad});

  Widget _person(double size) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: AppTones.plate),
        alignment: Alignment.center,
        child: LineIconView(LineIcon.person, size: size * 0.45, color: uiTheme.textMuted),
      );

  /// Hikka: a quiet row, not a second big button
  Widget _hikka(BuildContext context) {
    final auth = HikkaAuth.instance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppLineRow(
          key: const ValueKey('guest-hikka'),
          scale: scale,
          inset: pad + 2 * scale,
          icon: LineIcon.list,
          title: 'Підключити Hikka',
          subtitle: 'Списки, оцінки й прогрес перегляду. Можна й без акаунта Miki Miki',
          chevron: true,
          onTap: () => unawaited(HikkaLoginDialog.show(context, scale: scale)),
        ),
        if (auth.error != null)
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 4 * scale, pad, 0),
            child: Text(auth.error!, style: hikkaStyle(12.5 * scale, color: AppTones.danger, height: 1.4)),
          ),
      ],
    );
  }

  /// On a wide window the form does not stretch: fields of a readable width, centred
  static const double maxWidth = 460;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth * scale + pad * 2), child: _panel(context)),
      );

  Widget _panel(BuildContext context) {
    final head = Row(
      children: [
        _person(56 * scale),
        SizedBox(width: 14 * scale),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Гість', style: hikkaStyle(20 * scale, weight: FontWeight.bold)),
              SizedBox(height: 3 * scale),
              Text('Увійдіть, щоб мати свій профіль', style: hikkaStyle(12.5 * scale, color: uiTheme.textMuted)),
            ],
          ),
        ),
      ],
    );
    return Column(
      key: const ValueKey('guest-miki-form'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 12 * scale, pad, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              head,
              SizedBox(height: 22 * scale),
              MikiSignInForm(scale: scale, modeSwitch: MikiModeSwitch.segmented),
            ],
          ),
        ),
        SizedBox(height: 18 * scale),
        Padding(padding: EdgeInsets.symmetric(horizontal: pad), child: Divider(height: 1, color: AppTones.track)),
        SizedBox(height: 6 * scale),
        _hikka(context),
      ],
    );
  }
}
