import 'dart:async';

import 'package:flutter/material.dart';

import '../../constants/app_identity.dart';
import '../../models/hikka_profile_models.dart';
import '../../services/admin_api.dart';
import '../../services/app_updater.dart';
import '../../services/hikka_auth.dart';
import '../../services/settings_sync.dart';
import '../../services/hikka_nav.dart';
import '../../services/miki_account.dart';
import '../../services/storage_service.dart';
import '../../services/ui_theme_service.dart';
import '../app_animation_kit.dart';
import '../app_settings_dialog.dart';
import '../design_kit.dart';
import '../line_icons.dart';
import '../settings_kit.dart' show SettingsSwitch;
import 'hikka_account_ui.dart';
import 'hikka_common.dart';
import 'hikka_page_kit.dart';
import 'hikka_user_profile.dart';
import '../app_ui_kit.dart';
import '../miki/miki_account_ui.dart';
import '../miki/miki_guest_panel.dart';

/// The "Профіль" tab. "Завантаження" and the gear are the header's buttons, unless the app's side menu holds them
/// ([appInSidebar]: PC, wide screens): each lives in one place only. After sign-in, the Hikka profile as a showcase
/// ([HikkaUserProfile]: the card, "Зараз дивлюсь", favorites, "Активність", articles, collections, "Історія"), and
/// "Застосунок" (the local media library when enabled in "Розробник", the admin panel; shown only with rows) and
/// "Акаунт" (sync switches, signing out after a question): on a phone at the very end, on a wide window under the card.
/// A guest sees a sign-in block, "Застосунок" with "Про Miki Miki".
class HikkaProfilePage extends StatefulWidget {
  final double scale;
  final double bottomInset;

  /// App settings (from a specific tab if needed, see `AppSettingsDialog.tabAbout`)
  final void Function({int? tab}) onOpenSettings;

  /// Another value means the profile loads anew ("Оновити дані")
  final int refreshToken;

  /// Pull-down refresh (phone)
  final Future<void> Function()? onRefresh;

  /// The app's side menu holds "Завантаження" and "Налаштування": the header has no buttons for them
  final bool appInSidebar;

  const HikkaProfilePage({
    super.key,
    required this.scale,
    required this.onOpenSettings,
    this.bottomInset = 0,
    this.refreshToken = 0,
    this.onRefresh,
    this.appInSidebar = false,
  });

  @override
  State<HikkaProfilePage> createState() => _HikkaProfilePageState();
}

class _HikkaProfilePageState extends State<HikkaProfilePage> {
  final ScrollController _scroll = AppSmoothScrollController();

  /// Signed in to Hikka only: the Miki Miki form opened in its invitation
  bool _inviteOpen = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// "Застосунок": "Про Miki Miki" for a guest, the local media library (when switched on in "Розробник") and the admin
  /// panel. Downloads and settings are not here (on a phone they are the header's buttons, on a wide screen the side
  /// menu's items); with no rows left the group is not shown at all.
  List<Widget> _app(double scale, double inset, {required bool guest}) => [
        ValueListenableBuilder<bool>(
          valueListenable: StorageService.localLibraryListenable,
          builder: (context, local, _) {
            final rows = <Widget>[
              if (local)
                AppLineRow(
                  scale: scale,
                  inset: inset,
                  icon: LineIcon.folder,
                  title: 'Локальна медіатека',
                  subtitle: 'Файли, папки, потоки',
                  chevron: true,
                  onTap: HikkaNav.instance.openLocalLibrary,
                ),
              // Only the account the server knows as the admin sees the panel (the server checks it again on every request)
              if (!guest && AdminApi.instance.visible)
                AppLineRow(
                  key: const ValueKey('profile-admin'),
                  scale: scale,
                  inset: inset,
                  icon: LineIcon.shield,
                  title: 'Адмін-панель',
                  subtitle: 'Сповіщення користувачам застосунку',
                  chevron: true,
                  onTap: HikkaNav.instance.openAdmin,
                ),
              if (guest)
                ValueListenableBuilder<UpdateState>(
                  valueListenable: AppUpdater.instance.state,
                  builder: (context, up, _) => AppLineRow(
                    key: const ValueKey('profile-about'),
                    scale: scale,
                    inset: inset,
                    icon: LineIcon.info,
                    title: 'Про ${AppIdentity.name}',
                    subtitle: up is UpdateAvailable ? 'Версія ${AppIdentity.version} · доступна ${up.info.version}' : 'Версія ${AppIdentity.version}',
                    chevron: true,
                    onTap: () => widget.onOpenSettings(tab: AppSettingsDialog.tabAbout),
                  ),
                ),
            ];
            if (rows.isEmpty) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [AppGroupCaption(scale: scale, text: 'Застосунок', inset: inset), ...rows],
            );
          },
        ),
      ];

  /// "Акаунт Miki Miki": the e-mail (confirmed or not) and signing out; then Hikka's rows
  List<Widget> _mikiAccount(double scale, double inset) {
    final miki = MikiAccount.instance;
    return [
      AppGroupCaption(scale: scale, text: 'Акаунт Miki Miki', inset: inset),
      AppLineRow(
        key: const ValueKey('profile-miki-email'),
        scale: scale,
        inset: inset,
        icon: LineIcon.person,
        title: miki.email ?? 'Акаунт Miki Miki',
        subtitle: miki.verified ? 'Пошту підтверджено' : 'Пошта ще не підтверджена: перевірте лист від Miki Miki',
      ),
      AppLineRow(
        key: const ValueKey('profile-miki-signout'),
        scale: scale,
        inset: inset,
        icon: LineIcon.logout,
        title: 'Вийти з Miki Miki',
        danger: true,
        onTap: () async {
          final ok = await showAppConfirm(
            context,
            scale: scale,
            title: 'Вийти з акаунта Miki Miki?',
            message: 'Профіль і підписки лишаться на сервері. Вхід у Hikka це не змінить.',
            action: 'Вийти',
            destructive: true,
          );
          if (ok) unawaited(miki.signOut());
        },
      ),
      if (HikkaAuth.instance.signedIn)
        ..._account(scale, inset, caption: 'Hikka')
      else ...[
        AppGroupCaption(scale: scale, text: 'Hikka', inset: inset),
        AppLineRow(
          key: const ValueKey('profile-hikka-login'),
          scale: scale,
          inset: inset,
          icon: LineIcon.list,
          title: 'Увійти в Hikka',
          subtitle: 'Списки, оцінки й прогрес перегляду',
          chevron: true,
          onTap: () => unawaited(HikkaLoginDialog.show(context, scale: scale)),
        ),
      ],
    ];
  }

  /// "Акаунт": the sync switches and signing out (after a question)
  List<Widget> _account(double scale, double inset, {String caption = 'Акаунт'}) {
    final auth = HikkaAuth.instance;
    final sync = SettingsSync.instance;
    return [
      AppGroupCaption(scale: scale, text: caption, inset: inset),
      ListenableBuilder(
        listenable: Listenable.merge([auth, sync]),
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              toggled: sync.enabled,
              child: AppLineRow(
                scale: scale,
                inset: inset,
                icon: LineIcon.sync,
                title: 'Синхронізувати налаштування й теми',
                subtitle: 'Вигляд, мови, субтитри й місце зупинки однакові на телефоні та ПК',
                trailing: SettingsSwitch(scale: scale, value: sync.enabled),
                onTap: () => sync.enabled = !sync.enabled,
              ),
            ),
            Semantics(
              toggled: auth.syncProgress,
              child: AppLineRow(
                scale: scale,
                inset: inset,
                icon: LineIcon.list,
                title: 'Передавати прогрес у списки',
                subtitle: 'Переглянута серія додається в «Дивлюсь» і рахується на Hikka',
                trailing: SettingsSwitch(scale: scale, value: auth.syncProgress),
                onTap: () => auth.syncProgress = !auth.syncProgress,
              ),
            ),
            AppLineRow(
              scale: scale,
              inset: inset,
              icon: LineIcon.logout,
              title: caption == 'Акаунт' ? 'Вийти з акаунта' : 'Вийти з Hikka',
              danger: true,
              onTap: () async {
                final ok = await showAppConfirm(
                  context,
                  scale: scale,
                  title: 'Вийти з акаунта Hikka?',
                  message: 'Прогрес перегляду на цьому пристрої лишиться, але перестане передаватися на Hikka.',
                  action: 'Вийти',
                  destructive: true,
                );
                if (ok) unawaited(auth.signOut());
              },
            ),
          ],
        ),
      ),
    ];
  }

  /// Signed in to Hikka only: what a Miki Miki account gives, and its buttons
  Widget _mikiInvite(double scale, double pad) => Padding(
        padding: EdgeInsets.fromLTRB(pad, 6 * scale, pad, 8 * scale),
        child: Container(
          key: const ValueKey('profile-miki-invite'),
          padding: EdgeInsets.all(16 * scale),
          decoration: BoxDecoration(
            color: uiTheme.bgSurface,
            borderRadius: uiTheme.borderRadius(16 * scale),
            border: Border.all(color: uiTheme.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Профіль Miki Miki', style: hikkaStyle(16 * scale, weight: FontWeight.bold)),
              SizedBox(height: 6 * scale),
              Text(
                'Власні аватар, банер, опис і підписки — незалежно від Hikka. Списки лишаються з Hikka, а профіль можна заповнити з неї одним натисканням.',
                style: hikkaStyle(13 * scale, color: uiTheme.textMuted, height: 1.45),
              ),
              SizedBox(height: 12 * scale),
              if (_inviteOpen)
                MikiSignInForm(key: const ValueKey('invite-form'), scale: scale, modeSwitch: MikiModeSwitch.segmented)
              else
                AppAccentButton(
                  key: const ValueKey('invite-miki-open'),
                  scale: scale,
                  solid: true,
                  label: 'Увійти або створити акаунт',
                  onTap: () => setState(() => _inviteOpen = true),
                ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final pad = HikkaLayout.sidePad(context, scale);
    final inset = pad + 2 * scale;
    final auth = HikkaAuth.instance;
    return HikkaCollapsingHeader(
      maxWidth: HikkaLayout.maxContent(scale),
      // With the side menu its items open downloads and settings: the header is just the title
      header: widget.appInSidebar
          ? HikkaTabHeader(scale: scale, title: 'Профіль')
          : ValueListenableBuilder<UpdateState>(
        valueListenable: AppUpdater.instance.state,
        builder: (context, up, _) {
          final update = up is UpdateAvailable;
          // "Про застосунок" is a tab in settings: a dot on the gear when an update exists
          return HikkaTabHeader(
            scale: scale,
            title: 'Профіль',
            actions: [
              HikkaLineButton(
                key: const ValueKey('profile-downloads-button'),
                scale: scale,
                icon: LineIcon.download,
                tooltip: 'Завантаження',
                onTap: HikkaNav.instance.openDownloads,
              ),
              HikkaLineButton(
                scale: scale,
                icon: LineIcon.gear,
                tooltip: update ? 'Налаштування застосунку · є оновлення' : 'Налаштування застосунку',
                dot: update,
                onTap: () => widget.onOpenSettings(tab: update ? AppSettingsDialog.tabAbout : null),
              ),
            ],
          );
        },
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([auth, MikiAccount.instance]),
        builder: (context, _) {
          final me = auth.signedIn ? auth.me : null;
          final miki = MikiAccount.instance.me;
          // The showcase (lists, activity) is the linked Hikka account's, else the one signed in here
          final name = miki != null ? (miki.hikka ?? me?.username ?? '') : (me?.username ?? '');
          final profile = name.isNotEmpty || miki != null;
          return HikkaPageFrame(
            scale: scale,
            controller: _scroll,
            bottomInset: widget.bottomInset,
            onRefresh: profile ? widget.onRefresh : null,
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: profile ? double.infinity : MikiGuestPanel.maxWidth * scale + pad * 2),
                  child: miki != null
                      ? HikkaUserProfile(
                          key: ValueKey('miki-me-${miki.uid}-$name'),
                          username: name,
                          miki: miki,
                          scale: scale,
                          own: true,
                          reloadKey: widget.refreshToken,
                          corner: HikkaProfilePencil(key: const ValueKey('profile-edit'), scale: scale, onTap: HikkaNav.instance.openMikiEdit),
                          extra: (rowInset) => [..._app(scale, rowInset, guest: false), ..._mikiAccount(scale, rowInset)],
                        )
                      : profile
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _mikiInvite(scale, pad),
                            HikkaUserProfile(
                              key: ValueKey('me-$name'),
                              username: name,
                              seed: HikkaUser.fromMe(me!),
                              scale: scale,
                              own: true,
                              reloadKey: widget.refreshToken,
                              extra: (rowInset) => [..._app(scale, rowInset, guest: false), ..._account(scale, rowInset)],
                            ),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            MikiGuestPanel(scale: scale, pad: pad),
                            SizedBox(height: 8 * scale),
                            ..._app(scale, inset, guest: true),
                            SizedBox(height: 18 * scale),
                            Center(child: Text('Дані: Hikka · зображення: AniList', style: hikkaStyle(11 * scale, color: uiTheme.textDarkMuted))),
                            SizedBox(height: 16 * scale),
                          ],
                        ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
