// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme/theme_context.dart';
import '../accounts/account_actions.dart';
import '../accounts/account_windows.dart';
import '../shell/floating/floating_card.dart';
import '../phone/phone_layout.dart';
import '../shell/widgets/shell_divider.dart';
import '../../theme/app_layout.dart';
import 'panes/about_pane.dart';
import 'panes/account_pane.dart';
import 'panes/activity_pane.dart';
import 'panes/appearance_pane.dart';
import 'panes/hotkeys_pane.dart';
import 'panes/system_pane.dart';
import 'panes/overlay_pane.dart';
import 'panes/security_pane.dart';
import 'panes/updates_pane.dart';
import 'panes/sessions_pane.dart';
import 'panes/chat_pane.dart';
import 'panes/voice_pane.dart';
import 'settings_section.dart';
import '../../l10n/l10n.dart';

/// The full-screen settings surface.
///
/// A route rather than a dialog: the sessions list and the appearance grid both
/// want the whole window, and a desktop client of this density
/// settles for nothing less. It sits above the shell, so the call keeps running
/// and the sync keeps arriving underneath.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.initialSection});

  final SettingsSection? initialSection;

  static Future<void> open(BuildContext context, {SettingsSection? section}) {
    return Navigator.of(context).push(
      PageRouteBuilder(
        // Opaque: nothing of the shell should show through, and an opaque route
        // lets Flutter stop painting what is behind it.
        opaque: true,
        transitionDuration: const Duration(milliseconds: 140),
        reverseTransitionDuration: const Duration(milliseconds: 100),
        pageBuilder: (_, _, _) => SettingsScreen(initialSection: section),
        transitionsBuilder: (_, animation, _, child) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween(begin: 1.04, end: 1.0).animate(
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late SettingsSection _section =
      widget.initialSection ?? SettingsSection.account;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return CallbackShortcuts(
      // Nothing inside wants Esc for itself — the pickers and prompts are
      // dialogs, which take the key first because they are the focused route.
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: isPhoneLayout(context)
            ? _phone(context)
            : context.shapes.floating
            ? _floating(context)
            : Scaffold(
                backgroundColor: colors.timelineBackground,
                body: Row(
                  children: [
                    _Sidebar(
                      selected: _section,
                      onSelect: (section) => setState(() => _section = section),
                    ),
                    const ShellDivider(),
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(child: _paneFor(_section)),
                          Positioned(
                            top: 20,
                            right: 20,
                            child: const _CloseButton(),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  /// A phone has no room for the page list beside the page: the list is
  /// the You tab, and this shows the one page picked there, under the way
  /// back.
  Widget _phone(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.timelineBackground,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 48,
              child: Row(
                children: [
                  IconButton(
                    key: const Key('settings_back'),
                    tooltip: l10n.back,
                    onPressed: () => Navigator.of(context).maybePop(),
                    constraints: const BoxConstraints.tightFor(
                      width: kPhoneTouchTarget,
                      height: kPhoneTouchTarget,
                    ),
                    padding: EdgeInsets.zero,
                    iconSize: 20,
                    color: colors.textMuted,
                    icon: const Icon(Icons.arrow_back_ios_new),
                  ),
                  // The page names itself just below.
                ],
              ),
            ),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: context.shapes.floating
                    ? FloatingSettingsTheme(child: _paneFor(_section))
                    : _paneFor(_section),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The design's settings: the page list on a card of its own, the page
  /// on the base plate beside it, and an Esc pill in the corner.
  Widget _floating(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.timelineBackground,
      body: Stack(
        children: [
          Positioned(
            left: kCardMargin,
            top: kCardMargin,
            bottom: kCardMargin,
            width: 220,
            child: _FloatingNav(
              selected: _section,
              onSelect: (section) => setState(() => _section = section),
            ),
          ),
          Positioned(
            left: 220 + kCardMargin * 2 + 4,
            top: 0,
            right: 0,
            bottom: 0,
            child: FloatingSettingsTheme(child: _paneFor(_section)),
          ),
          const Positioned(top: 16, right: 20, child: _EscPill()),
        ],
      ),
    );
  }

  Widget _paneFor(SettingsSection section) {
    // Once per computer, so set in the main window: see `account_windows.dart`.
    if (ref.watch(isAccountWindowProvider) &&
        (section == SettingsSection.overlay ||
            section == SettingsSection.hotkeys ||
            section == SettingsSection.updates)) {
      return const _MainWindowOnly();
    }
    return _paneForSection(section);
  }

  Widget _paneForSection(SettingsSection section) => switch (section) {
    SettingsSection.account => const AccountPane(),
    SettingsSection.sessions => const SessionsPane(),
    SettingsSection.chat => const ChatPane(),
    SettingsSection.voice => const VoicePane(),
    SettingsSection.overlay => const OverlayPane(),
    SettingsSection.hotkeys => const HotkeysPane(),
    SettingsSection.system => const SystemPane(),
    SettingsSection.activity => const ActivityPane(),
    SettingsSection.appearance => const AppearancePane(),
    SettingsSection.security => const SecurityPane(),
    SettingsSection.updates => const UpdatesPane(),
    SettingsSection.about => const AboutPane(),
  };
}

class _Sidebar extends ConsumerWidget {
  const _Sidebar({required this.selected, required this.onSelect});

  final SettingsSection selected;
  final ValueChanged<SettingsSection> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    // The floating layouts list the pages flat; Log out sits beside each
    // account on the Account page.
    if (ref.watch(layoutProvider).isFloating) {
      return Container(
        key: const Key('settings_nav'),
        width: 220,
        color: colors.roomSidebar,
        padding: const EdgeInsets.only(top: 60, bottom: 16),
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          children: [
            for (final section in SettingsSection.shown)
              _SidebarItem(
                section: section,
                selected: section == selected,
                onTap: () => onSelect(section),
              ),
          ],
        ),
      );
    }

    return Container(
      width: 232,
      color: colors.roomSidebar,
      padding: const EdgeInsets.only(top: 60, bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                for (final group in SettingsGroup.values) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                    child: Text(
                      group.label.toUpperCase(),
                      style: context.text.sectionHeader,
                    ),
                  ),
                  for (final section in SettingsSection.shown)
                    if (section.group == group)
                      _SidebarItem(
                        section: section,
                        selected: section == selected,
                        onTap: () => onSelect(section),
                      ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
          Divider(color: colors.divider, height: 17),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 10),
            child: _SignOutItem(),
          ),
        ],
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.section,
    required this.selected,
    required this.onTap,
  });

  final SettingsSection section;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final radius = BorderRadius.circular(
      context.shapes.floating
          ? context.shapes.rowRadius
          : context.metrics.rowRadius,
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected
            ? (context.shapes.floating
                  ? colors.cardSelected
                  : colors.listItemSelected)
            : Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          hoverColor: colors.listItemHover,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Icon(
                  section.icon,
                  size: 18,
                  color: selected ? colors.textHeader : colors.textMuted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    section.label,
                    style: selected
                        ? context.text.channelNameActive
                        : context.text.channelName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Signing out closes settings on its own, because the router replaces
/// everything below this route the moment the session goes.
class _SignOutItem extends ConsumerWidget {
  const _SignOutItem();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final radius = BorderRadius.circular(context.metrics.rowRadius);

    return Material(
      color: Colors.transparent,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        hoverColor: colors.danger.withValues(alpha: 0.12),
        onTap: () async {
          final choice = await confirmSignOut(context);
          if (choice == null || !context.mounted) return;
          Navigator.of(context).pop();
          await ref
              .read(accountActionsProvider.notifier)
              .signOutActive(keepSettings: choice.keepSettings);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.logout, size: 18, color: colors.danger),
              const SizedBox(width: 10),
              Text(
                l10n.logOut,
                style: context.text.channelName.copyWith(color: colors.danger),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shared by the sidebar and the account pane, so the warning is worded once.
/// Asks before signing out. Null: cancelled. Otherwise whether to keep the
/// account's settings here, encrypted, rather than delete them.
Future<SignOutChoice?> confirmSignOut(
  BuildContext context, {
  String? account,
}) async {
  final colors = context.colors;
  var keep = false;
  return showDialog<SignOutChoice>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        backgroundColor: colors.floatingSurface,
        title: Text(l10n.logOut2, style: context.text.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              account == null
                  ? l10n.deviceWillSignedOut
                  : l10n.signsAccountOutDevice(account),
              style: context.text.subtitle,
            ),
            const SizedBox(height: 12),
            CheckboxListTile(
              key: const Key('sign_out_keep_settings'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: keep,
              onChanged: (value) => setState(() => keep = value ?? false),
              title: Text(
                l10n.keepSettingsEncrypted,
                style: context.text.messageBody,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
          ),
          TextButton(
            key: const Key('sign_out_confirm'),
            onPressed: () =>
                Navigator.of(context).pop(SignOutChoice(keepSettings: keep)),
            child: Text(l10n.logOut, style: TextStyle(color: colors.danger)),
          ),
        ],
      ),
    ),
  );
}

/// What the sign-out dialog was answered with.
class SignOutChoice {
  const SignOutChoice({required this.keepSettings});

  final bool keepSettings;
}

class _CloseButton extends StatelessWidget {
  const _CloseButton();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Column(
      children: [
        IconButton(
          tooltip: l10n.closeSettings,
          onPressed: () => Navigator.of(context).maybePop(),
          icon: Icon(Icons.close, color: colors.textMuted),
        ),
        Text('ESC', style: context.text.fieldLabel),
      ],
    );
  }
}

/// The page list in the floating layouts: a card with the title "Settings"
/// and one plain row per page.
class _FloatingNav extends StatelessWidget {
  const _FloatingNav({required this.selected, required this.onSelect});

  final SettingsSection selected;
  final ValueChanged<SettingsSection> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return FloatingCard(
      key: const Key('settings_nav'),
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
            child: Text(
              l10n.settings,
              style: context.text.title.copyWith(
                fontSize: context.text.sized(16),
                fontWeight: FontWeight.w700,
                color: colors.textHeader,
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                for (final section in SettingsSection.shown)
                  _FloatingNavItem(
                    section: section,
                    selected: section == selected,
                    onTap: () => onSelect(section),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FloatingNavItem extends StatefulWidget {
  const _FloatingNavItem({
    required this.section,
    required this.selected,
    required this.onTap,
  });

  final SettingsSection section;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_FloatingNavItem> createState() => _FloatingNavItemState();
}

class _FloatingNavItemState extends State<_FloatingNavItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final selected = widget.selected;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(
              // Neutral, like the selected space: the accent is not a
              // selection colour in the floating layouts.
              color: colors.textHeader.withValues(
                alpha: selected ? 0.10 : (_hovered ? 0.07 : 0),
              ),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              widget.section.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.messageBody.copyWith(
                color: selected || _hovered
                    ? colors.textHeader
                    : colors.textPrimary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Esc" and a round close button, top right.
class _EscPill extends StatefulWidget {
  const _EscPill();

  @override
  State<_EscPill> createState() => _EscPillState();
}

class _EscPillState extends State<_EscPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: l10n.closeSettings,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          key: const Key('settings_close'),
          onTap: () => Navigator.of(context).maybePop(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 32,
            padding: const EdgeInsets.fromLTRB(11, 0, 5, 0),
            decoration: BoxDecoration(
              color: colors.textHeader.withValues(
                alpha: _hovered ? 0.12 : 0.07,
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Esc',
                  style: context.text.timestamp.copyWith(
                    fontSize: context.text.sized(12),
                    color: _hovered ? colors.textHeader : colors.textMuted,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: colors.textHeader.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.close, size: 13, color: colors.textHeader),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Buttons, sliders and switches in the floating settings, as the design
/// draws them: small pill buttons on a faint fill, the accent only for the
/// one main action.
class FloatingSettingsTheme extends StatelessWidget {
  const FloatingSettingsTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context);
    final label = context.text.buttonLabel.copyWith(
      fontSize: context.text.sized(12.5),
      fontWeight: FontWeight.w600,
    );
    final pill = RoundedRectangleBorder(borderRadius: BorderRadius.circular(9));
    WidgetStateProperty<Color?> fill(double rest, double hover) =>
        WidgetStateProperty.resolveWith(
          (states) => colors.textHeader.withValues(
            alpha: states.contains(WidgetState.disabled)
                ? rest / 2
                : states.contains(WidgetState.hovered)
                ? hover
                : rest,
          ),
        );
    final neutral = ButtonStyle(
      backgroundColor: fill(0.08, 0.14),
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? colors.textFaint
            : colors.textHeader,
      ),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      textStyle: WidgetStatePropertyAll(label),
      minimumSize: const WidgetStatePropertyAll(Size(0, 30)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 12),
      ),
      shape: WidgetStatePropertyAll(pill),
      side: const WidgetStatePropertyAll(BorderSide.none),
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Theme(
      data: theme.copyWith(
        textButtonTheme: TextButtonThemeData(style: neutral),
        outlinedButtonTheme: OutlinedButtonThemeData(style: neutral),
        filledButtonTheme: FilledButtonThemeData(
          style: neutral.copyWith(
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? colors.accent.withValues(alpha: 0.5)
                  : states.contains(WidgetState.hovered)
                  ? colors.accentHover
                  : colors.accent,
            ),
            foregroundColor: WidgetStatePropertyAll(colors.textOnAccent),
          ),
        ),
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStatePropertyAll(colors.textHeader),
          trackColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? colors.accent
                : colors.textHeader.withValues(alpha: 0.16),
          ),
          trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        ),
        sliderTheme: theme.sliderTheme.copyWith(
          activeTrackColor: colors.accent,
          inactiveTrackColor: colors.textHeader.withValues(alpha: 0.14),
          thumbColor: colors.textHeader,
          overlayColor: colors.textHeader.withValues(alpha: 0.08),
          trackHeight: 4,
          thumbShape: const RoundSliderThumbShape(
            enabledThumbRadius: 8,
            elevation: 1,
            pressedElevation: 2,
          ),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
          tickMarkShape: SliderTickMarkShape.noTickMark,
          showValueIndicator: ShowValueIndicator.never,
        ),
      ),
      child: child,
    );
  }
}

/// What the overlay, shortcut and update pages show in a window opened with
/// "Open in new window", which runs none of the three.
class _MainWindowOnly extends StatelessWidget {
  const _MainWindowOnly();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            l10n.accountWindowHint,
            key: const Key('settings_main_window_only'),
            style: context.text.subtitle,
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}
