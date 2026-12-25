import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../constants/app_identity.dart';
import '../services/app_updater.dart';
import '../services/downloads/download_manager.dart';
import '../services/hikka_auth.dart';
import '../services/hikka_nav.dart';
import '../services/storage_service.dart';
import '../services/ui_theme_service.dart';
import '../utils/platform_info.dart';
import 'app_animation_kit.dart';
import 'app_settings_dialog.dart' show AppSettingsDialog;
import 'app_ui_kit.dart';
import 'downloads/downloads_page.dart' show OfflineStrip;
import 'hikka/hikka_common.dart' show HikkaAvatar;
import 'hikka/hikka_hub.dart';
import 'line_icons.dart';
import 'local_library.dart';
import 'settings_kit.dart';
import 'update_prompt.dart';
import 'app_hover.dart';

/// The Miki Miki app shell: four main tabs ("Головна", "Огляд", "Списки", "Профіль") with Hikka
/// content. A phone in portrait gets the bottom navigation, PC and wide screens a side menu. The content itself and open
/// pages live in [HikkaHub]; this widget only switches tabs and gives the player screen a "Back" handler.
class HomeHub extends StatefulWidget {
  /// Height of the narrow-screen bottom navigation (phone in portrait), dp
  static const double bottomNavHeight = 64;

  /// The main screen's "Back" button handler: true means the press was consumed (a page or panel closed,
  /// returned from another tab to "Головна"). Set while the screen is in place; the player screen calls it.
  static bool Function()? backHandler;

  @visibleForTesting
  static void debugReset() {
    backHandler = null;
  }

  /// Phone in portrait: the bottom navigation replaces the side menu, and the cards stack in a column
  static bool isCompact(BuildContext context) =>
      AppPlatform.isMobile && AppLayout(MediaQuery.sizeOf(context)).isCompactWidth;

  /// The main tab icon (bottom navigation and side menu)
  static IconData iconOf(MainTab tab) => switch (tab) {
        MainTab.home => Symbols.home_rounded,
        MainTab.discover => Symbols.explore_rounded,
        MainTab.lists => Symbols.bookmarks_rounded,
        MainTab.profile => Symbols.account_circle_rounded,
      };

  /// The bottom navigation's icon: the design's line drawing
  static LineIcon lineIconOf(MainTab tab) => switch (tab) {
        MainTab.home => LineIcon.home,
        MainTab.discover => LineIcon.search,
        MainTab.lists => LineIcon.bookmark,
        MainTab.profile => LineIcon.person,
      };

  final double scale;
  final ValueChanged<String> onOpenFile;
  final ValueChanged<List<String>> onOpenMultipleFiles;
  final void Function(List<Map<String, String>> items, int startIndex) onOpenQueue;

  /// App settings; [tab] opens the needed tab at once (see `AppSettingsDialog.tab*`)
  final void Function({int? tab}) onOpenSettings;

  /// Extra bottom padding in lists (phone: so the collapsed player does not cover the end of the list)
  final double reserveBottom;

  /// Settings as a page inside the app (phone, portrait). Without it, settings open as a window
  final WidgetBuilder? settingsBuilder;

  const HomeHub({
    super.key,
    required this.scale,
    required this.onOpenFile,
    required this.onOpenMultipleFiles,
    required this.onOpenQueue,
    required this.onOpenSettings,
    this.reserveBottom = 0,
    this.settingsBuilder,
  });

  @override
  State<HomeHub> createState() => _HomeHubState();
}

class _HomeHubState extends State<HomeHub> {
  final HikkaNav _nav = HikkaNav.instance;

  /// The side menu folded into the narrow rail (remembered between launches)
  bool _rail = StorageService.getSidebarRail();

  void _toggleRail() {
    setState(() => _rail = !_rail);
    StorageService.saveSidebarRail(_rail);
  }

  @override
  void initState() {
    super.initState();
    HomeHub.backHandler = _handleBack;
    _nav.addListener(_onNav);
    _updater.state.addListener(_maybePromptUpdate);
    _updater.downloadsDone.addListener(_onDownloadDone);
    _updater.promptRequests.addListener(_onPromptRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _onPromptRequest();
      _onDownloadDone();
      _maybePromptUpdate();
    });
  }

  final AppUpdater _updater = AppUpdater.instance;

  /// The update window is shown once per version per launch: when a newer version is known that was not skipped
  static String _promptedVersion = '';

  /// The last request to show the window and the last finished download that were answered: a notification tap may
  /// come before this screen exists, and a download may finish while the full player hides it
  static int _seenRequests = 0;
  static int _seenDone = 0;
  static AppUpdater? _seenFor;

  void _syncSeen() {
    if (identical(_seenFor, _updater)) return;
    _seenFor = _updater;
    _seenRequests = 0;
    _seenDone = 0;
  }

  void _maybePromptUpdate() {
    if (!mounted) return;
    final st = _updater.state.value;
    if (st is! UpdateAvailable || !_updater.shouldPrompt(st.info) || _promptedVersion == st.info.version) return;
    _promptedVersion = st.info.version;
    if (!UpdatePrompt.isOpen) UpdatePrompt.show(context, scale: widget.scale, info: st.info, updater: _updater);
  }

  /// A tap on a "new version" notification or a `miki://open/update` link: the window, whatever the check finds
  void _onPromptRequest() {
    _syncSeen();
    if (!mounted || _updater.promptRequests.value == _seenRequests) return;
    _seenRequests = _updater.promptRequests.value;
    final st = _updater.state.value;
    if (st is UpdateAvailable) _promptedVersion = st.info.version;
    if (!UpdatePrompt.isOpen) UpdatePrompt.show(context, scale: widget.scale, info: st is UpdateAvailable ? st.info : null, updater: _updater);
  }

  /// A download sent to the background has finished: the window offers to install (one already open installs it itself)
  void _onDownloadDone() {
    _syncSeen();
    if (!mounted || _updater.downloadsDone.value == _seenDone) return;
    _seenDone = _updater.downloadsDone.value;
    final st = _updater.state.value;
    if (UpdatePrompt.isOpen || st is! UpdateAvailable || _updater.readyFor(st.info.version) == null) return;
    _promptedVersion = st.info.version;
    UpdatePrompt.show(context, scale: widget.scale, info: st.info, updater: _updater);
  }

  @override
  void dispose() {
    _nav.removeListener(_onNav);
    _updater.state.removeListener(_maybePromptUpdate);
    _updater.downloadsDone.removeListener(_onDownloadDone);
    _updater.promptRequests.removeListener(_onPromptRequest);
    if (HomeHub.backHandler == _handleBack) HomeHub.backHandler = null;
    super.dispose();
  }

  void _onNav() {
    if (mounted) setState(() {});
  }

  /// "Back": first closes an open page or panel, from another tab's root returns to "Головна".
  /// false: already on "Головна": the player screen decides whether to exit the app.
  bool _handleBack() => _nav.back();

  Widget _localLibrary(BuildContext context) => LocalLibrary(
        scale: widget.scale,
        onOpenFile: widget.onOpenFile,
        onOpenMultipleFiles: widget.onOpenMultipleFiles,
        onOpenQueue: widget.onOpenQueue,
        reserveBottom: widget.reserveBottom,
      );

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final compact = HomeHub.isCompact(context);
    // Phone: the camera cutout and system bars must not cover the content
    final EdgeInsets safe = AppPlatform.isMobile ? MediaQuery.paddingOf(context) : EdgeInsets.zero;
    // The title page lays itself under the status bar
    final double topPad = HikkaNav.immersive(_nav.top) ? 0 : safe.top;

    // The catalog takes the Arial look everywhere (a phone has no Arial: the bundled Liberation Sans with its metrics)
    final content = SettingsFont(
      child: HikkaHub(
      scale: scale,
      bottomInset: widget.reserveBottom,
      onOpenSettings: ({int? tab}) {
        // Phone in portrait: settings (from the needed section if required) are a page over the tab, navigation visible; otherwise a window
        if (compact && widget.settingsBuilder != null) {
          _nav.openSettings(tab: tab);
        } else {
          widget.onOpenSettings(tab: tab);
        }
      },
      settingsBuilder: widget.settingsBuilder,
      localLibraryBuilder: _localLibrary,
      // With the side menu, downloads and settings are its items: "Профіль" does not repeat them
      appInSidebar: !compact,
    ),
    );

    if (compact) {
      return Container(
        color: uiTheme.bgPrimary,
        padding: EdgeInsets.only(top: topPad, left: safe.left, right: safe.right),
        child: Column(
          children: [
            Expanded(child: content),
            // No internet: a strip with the way to the downloads (hidden while online)
            OfflineStrip(scale: scale),
            // With the keyboard open the navigation is not needed: otherwise it rises with it and covers the content
            if (MediaQuery.viewInsetsOf(context).bottom == 0) _buildBottomNav(safe.bottom),
          ],
        ),
      );
    }

    return Container(
      color: uiTheme.bgPrimary,
      padding: EdgeInsets.only(top: topPad, left: safe.left, right: safe.right, bottom: safe.bottom),
      child: Row(
        children: [
          _buildSidebar(scale),
          Expanded(
            child: Column(
              children: [
                Expanded(child: content),
                OfflineStrip(scale: scale),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Bottom navigation (phone, portrait) ─────────────────────────────────────

  Widget _buildBottomNav(double bottomInset) {
    Widget item(MainTab tab) {
      final bool selected = _nav.main == tab;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          label: tab.label,
          excludeSemantics: true,
          child: InkWell(
            onTap: () => _nav.setMain(tab),
            splashColor: Colors.transparent,
            highlightColor: uiTheme.touchHighlight,
            hoverColor: Colors.transparent,
            child: AppHover(child: SizedBox(
              height: HomeHub.bottomNavHeight,
              // 0 → 1 on selection: the icon and label smoothly turn yellow, the icon "bounces" a little
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(end: selected ? 1 : 0),
                duration: AppAnim.medium,
                curve: AppAnim.easeOut,
                builder: (context, t, _) {
                  final Color fg = Color.lerp(uiTheme.textDarkMuted, uiTheme.accentColor, t)!;
                  final double pop = 1 + 0.1 * math.sin(math.pi * t.clamp(0.0, 1.0));
                  return Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Transform.scale(scale: pop, child: LineIconView(HomeHub.lineIconOf(tab), size: 25, color: fg)),
                      const SizedBox(height: 4),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            tab.label,
                            maxLines: 1,
                            style: TextStyle(fontFamily: 'Arial', fontFamilyFallback: kUiFontFallback, color: fg, fontSize: 12),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            )),
          ),
        ),
      );
    }

    return Container(
      padding: EdgeInsets.only(bottom: bottomInset),
      decoration: BoxDecoration(
        color: uiTheme.bgSidebar,
        border: Border(top: BorderSide(color: uiTheme.borderSubtle, width: 1.0)),
      ),
      child: Row(children: [for (final tab in MainTab.values) item(tab)]),
    );
  }

  // ── Side menu (PC, wide screens) ─────────────────────────────────────────

  /// The signed-in person at the top of the side menu (avatar and name; a guest sees a grey avatar and "Гість"): it is
  /// the way to "Профіль", lit while that tab is open
  Widget _profileItem(double scale, {required bool rail, required bool selected}) => ListenableBuilder(
        listenable: HikkaAuth.instance,
        builder: (context, _) {
          final auth = HikkaAuth.instance;
          final me = auth.signedIn ? auth.me : null;
          final name = me?.username ?? '';
          return AppNavItem(
            key: const ValueKey('sidebar-profile'),
            scale: scale,
            rail: rail,
            leading: HikkaAvatar(url: me?.avatar, size: (rail ? 28 : 30) * scale, scale: scale),
            label: name.isNotEmpty ? name : 'Гість',
            subtitle: name.isNotEmpty ? 'Профіль' : 'Увійти в Hikka',
            fitLabel: false,
            isSelected: selected,
            onTap: () => _nav.setMain(MainTab.profile),
          );
        },
      );

  /// The side menu: the person (the way to "Профіль") with the fold button at the top, the tabs, then "Завантаження"
  /// and "Налаштування" at the bottom (the only place for them on a wide screen: "Профіль" does not repeat them).
  /// Folded ([_rail]) it is a narrow rail: icons with their labels under them.
  Widget _buildSidebar(double scale) {
    final rail = _rail;
    // "Завантаження" is a page over the tab: while it (or a page opened from it) is open, its item is the lit one
    final bool downloads = _nav.routes.any((r) => r.kind == HikkaRouteKind.downloads);
    final toggle = _SidebarToggle(scale: scale, rail: rail, onTap: _toggleRail);
    final profile = _profileItem(scale, rail: rail, selected: !downloads && _nav.main == MainTab.profile);
    return AppSidebar(
      scale: scale,
      rail: rail,
      width: rail ? AppSidebar.railWidth : 220,
      // The person's tile lines up with the items; the fold button is a small control beside it (on the rail above it)
      headerPadding: EdgeInsets.only(bottom: 8 * scale),
      header: rail
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [Center(child: toggle), SizedBox(height: 4 * scale), profile],
            )
          : Row(
              children: [
                Expanded(child: profile),
                SizedBox(width: 4 * scale),
                Padding(padding: EdgeInsets.only(bottom: 4 * scale), child: toggle),
              ],
            ),
      footer: Column(
        crossAxisAlignment: rail ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
        children: [
          ListenableBuilder(
            listenable: DownloadManager.instance,
            builder: (context, _) {
              final m = DownloadManager.instance;
              final bool active = m.pending.any((i) => i.isActive);
              final double? f = m.current?.fraction;
              return AppNavItem(
                key: const ValueKey('sidebar-downloads'),
                scale: scale,
                rail: rail,
                icon: Symbols.download_rounded,
                label: 'Завантаження',
                isSelected: downloads,
                // Something downloads: the current episode's percent beside the label, on the rail a dot
                trailing: !rail && active && f != null ? '${(f * 100).floor()} %' : null,
                dot: rail && active,
                onTap: _nav.openDownloads,
              );
            },
          ),
          ListenableBuilder(
            listenable: Listenable.merge([_updater.state, _updater.download]),
            builder: (context, _) {
              // An update (found, loading, ready): a dot on the gear, the state in the hint, and settings open on
              // "Про застосунок"
              final String? update = UpdatePrompt.statusLine(_updater);
              final item = AppNavItem(
                key: const ValueKey('sidebar-settings'),
                scale: scale,
                rail: rail,
                icon: Symbols.settings_rounded,
                label: 'Налаштування',
                dot: update != null,
                onTap: () => widget.onOpenSettings(tab: update != null ? AppSettingsDialog.tabAbout : null),
              );
              return update == null ? item : Tooltip(message: update, child: item);
            },
          ),
          Padding(
            padding: EdgeInsets.only(left: rail ? 0 : 8 * scale, top: 4 * scale),
            child: Text(
              'v${AppIdentity.version}',
              textAlign: rail ? TextAlign.center : TextAlign.start,
              style: TextStyle(fontFamily: 'Arial', color: uiTheme.textDarkMuted, fontSize: (rail ? 10 : 11) * scale),
            ),
          ),
        ],
      ),
      children: [
        // "Профіль" is the person's tile at the top
        for (final tab in MainTab.values)
          if (tab != MainTab.profile) AppNavItem(
            scale: scale,
            rail: rail,
            icon: HomeHub.iconOf(tab),
            label: tab.label,
            isSelected: !downloads && _nav.main == tab,
            onTap: () => _nav.setMain(tab),
          ),
      ],
    );
  }
}

/// The side menu's fold button: folds it into the narrow rail (icons with their labels under them) and back
class _SidebarToggle extends StatelessWidget {
  final double scale;
  final bool rail;
  final VoidCallback onTap;

  const _SidebarToggle({required this.scale, required this.rail, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final r = uiTheme.borderRadius(8 * scale);
    final String hint = rail ? 'Розгорнути бічну панель' : 'Згорнути бічну панель';
    return Tooltip(
      message: hint,
      child: Semantics(
        button: true,
        label: hint,
        excludeSemantics: true,
        child: Material(
          color: Colors.transparent,
          borderRadius: r,
          child: InkWell(
            key: const ValueKey('sidebar-toggle'),
            borderRadius: r,
            splashColor: Colors.transparent,
            highlightColor: uiTheme.touchHighlight,
            hoverColor: Colors.transparent,
            onTap: onTap,
            child: AppHover(
              radius: r,
              child: SizedBox(
                width: 30 * scale,
                height: 30 * scale,
                child: Icon(
                  rail ? Symbols.left_panel_open_rounded : Symbols.left_panel_close_rounded,
                  size: 19 * scale,
                  color: uiTheme.textDarkMuted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
