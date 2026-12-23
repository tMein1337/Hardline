// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme/theme_context.dart';
import '../accounts/account_windows.dart';
import '../shell/floating/floating_card.dart';
import '../phone/phone_layout.dart';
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
import 'panes/notifications_pane.dart';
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

  /// From inside the settings this goes to the [section] there: a second
  /// screen on top would outlive signing out, which closes one. The page it
  /// was on stays as it is, unsaved text included, and on a phone the way back
  /// leads there.
  static Future<void> open(BuildContext context, {SettingsSection? section}) {
    final here = context.findAncestorStateOfType<_SettingsScreenState>();
    if (here != null) {
      if (section != null) here._visit(section);
      return Future.value();
    }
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

  /// The page [_visit] left.
  SettingsSection? _from;

  void _show(SettingsSection section) => setState(() {
    _section = section;
    _from = null;
  });

  void _visit(SettingsSection section) {
    if (section == _section) return;
    setState(() {
      _from = _section;
      _section = section;
    });
  }

  Widget get _page => FloatingSettingsTheme(
    child: Stack(
      fit: StackFit.expand,
      children: [
        for (final section in {?_from, _section})
          Offstage(
            key: ValueKey(section),
            offstage: section != _section,
            child: TickerMode(
              enabled: section == _section,
              child: ExcludeFocus(
                excluding: section != _section,
                child: _paneFor(section),
              ),
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      // Nothing inside wants Esc for itself — the pickers and prompts are
      // dialogs, which take the key first because they are the focused route.
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: isPhoneLayout(context) ? _phone(context) : _floating(context),
      ),
    );
  }

  /// A phone has no room for the page list beside the page: the list is
  /// the You tab, and this shows the one page picked there, under the way
  /// back.
  Widget _phone(BuildContext context) {
    final colors = context.colors;
    final from = _from;
    return PopScope(
      canPop: from == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && from != null) _show(from);
      },
      child: Scaffold(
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
                  child: _page,
                ),
              ),
            ],
          ),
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
            child: _FloatingNav(selected: _section, onSelect: _show),
          ),
          Positioned(
            left: 220 + kCardMargin * 2 + 4,
            top: 0,
            right: 0,
            bottom: 0,
            child: _page,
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
    SettingsSection.notifications => const NotificationsPane(),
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

/// Shared by the sidebar and the account pane, so the warning is worded once.
/// Asks before signing out. Null: cancelled. Otherwise whether to keep the
/// account's settings here, encrypted, rather than delete them.
///
/// [removesSynced] says that a browser forgets the settings that came here
/// with the account, which the other accounts in it use too.
///
/// [endsLead] says that the other accounts here sync less without it.
///
/// [send] runs before the answer counts and says whether the last changes
/// arrived; if not, the dialog says so, and [why], and asks once more. [unsent] is what
/// it says about changes that are known to be missing.
Future<SignOutChoice?> confirmSignOut(
  BuildContext context, {
  String? account,
  bool removesSynced = false,
  bool endsLead = false,
  Future<bool> Function()? send,
  String? Function()? why,
  String? unsent,
}) async {
  final colors = context.colors;
  var keep = false;
  var sending = false;
  return showDialog<SignOutChoice>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        scrollable: true,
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
            if (removesSynced) ...[
              const SizedBox(height: 12),
              Text(l10n.signOutRemovesSynced, style: context.text.subtitle),
            ],
            if (endsLead) ...[
              const SizedBox(height: 12),
              Text(l10n.leadEnds, style: context.text.subtitle),
            ],
            if (sending || unsent != null) ...[
              const SizedBox(height: 12),
              Text(
                sending ? l10n.syncSending : unsent!,
                key: const Key('sign_out_unsent'),
                style: context.text.messageBody,
              ),
            ],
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
            onPressed: sending
                ? null
                : () async {
                    if (send != null && unsent == null) {
                      setState(() => sending = true);
                      var sent = false;
                      try {
                        sent = await send();
                      } catch (error) {
                        debugPrint('Could not send the settings: $error');
                      }
                      // Cancelled meanwhile, it is there a moment longer.
                      if (!context.mounted) return;
                      final route = ModalRoute.of(context);
                      if (route == null || !route.isActive) return;
                      // Not when another dialog lies on top: that one would
                      // go. Pressed again, it is sent already.
                      if (!sent || !route.isCurrent) {
                        setState(() {
                          sending = false;
                          if (sent) return;
                          unsent = [
                            l10n.signOutUnsentLost,
                            ?why?.call(),
                          ].join(' ');
                        });
                        return;
                      }
                    }
                    Navigator.of(
                      context,
                    ).pop(SignOutChoice(keepSettings: keep));
                  },
            child: Text(
              unsent == null ? l10n.logOut : l10n.logOutAnyway,
              style: TextStyle(
                color: sending ? colors.textMuted : colors.danger,
              ),
            ),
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
    final phone = isPhoneLayout(context);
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
      minimumSize: WidgetStatePropertyAll(Size(0, phone ? 36 : 30)),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: phone ? 14 : 12),
      ),
      shape: WidgetStatePropertyAll(pill),
      side: const WidgetStatePropertyAll(BorderSide.none),
      visualDensity: phone ? VisualDensity.standard : VisualDensity.compact,
      // Drawn smaller than a finger needs, but reaching past the edges.
      tapTargetSize: phone
          ? MaterialTapTargetSize.padded
          : MaterialTapTargetSize.shrinkWrap,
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
          thumbColor: WidgetStatePropertyAll(colors.switchThumb),
          trackColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? colors.switchOn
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
