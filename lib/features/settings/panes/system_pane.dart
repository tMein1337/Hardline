// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../system/autostart.dart';
import '../system/network_prefs.dart';
import '../system/system_prefs.dart';
import '../system/window_geometry.dart';
import '../transfer/settings_transfer.dart';
import '../widgets/settings_layout.dart';
import '../../shell/chat_windows.dart';
import '../../../l10n/l10n.dart';

/// How Hardline sits on this computer: starting with it, the tray, and the
/// way out to the network.
class SystemPane extends ConsumerWidget {
  const SystemPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SettingsPane(
      title: l10n.system,
      description: l10n.startingComputerTrayNetwork,
      children: [
        SettingsLabel(l10n.language),
        const SettingsCard(
          key: Key('settings_system_language'),
          child: LanguageSettings(),
        ),
        const SizedBox(height: 22),
        if (Autostart.supported ||
            trayAvailable ||
            windowGeometrySupported ||
            chatWindowsSupported) ...[
          SettingsLabel(l10n.startingClosing),
          const SettingsCard(
            key: Key('settings_system_start'),
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: _StartSettings(),
          ),
          const SizedBox(height: 22),
        ],
        // In a browser the browser's own proxy applies, and the settings
        // file is read and written through dart:io, which it does not have.
        if (!kIsWeb) ...[
          SettingsLabel(l10n.proxy),
          const SettingsCard(
            key: Key('settings_system_proxy'),
            child: _ProxySettings(),
          ),
          const SizedBox(height: 22),
          SettingsLabel(l10n.settingsFile),
          const SettingsCard(
            key: Key('settings_system_transfer'),
            child: SettingsTransferCard(),
          ),
        ],
      ],
    );
  }
}

/// Which language the app is shown in: the system's, or one picked here.
///
/// Under System on the desktop; in a browser, which has no System page, at
/// the top of Appearance.
class LanguageSettings extends ConsumerWidget {
  const LanguageSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final picked = ref.watch(systemPrefsProvider.select((p) => p.language));
    final languages = [
      for (final locale in kSupportedLocales)
        (
          tag: locale.toLanguageTag(),
          name: lookupAppLocalizations(locale).languageName,
        ),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsRow(
          title: l10n.appLanguage,
          subtitle: l10n.appLanguageHint,
          trailing: DropdownButton<String?>(
            key: const Key('settings_language'),
            value: languages.any((l) => l.tag == picked) ? picked : null,
            dropdownColor: colors.floatingSurface,
            underline: const SizedBox.shrink(),
            items: [
              DropdownMenuItem(value: null, child: Text(l10n.systemLanguage)),
              for (final language in languages)
                DropdownMenuItem(
                  value: language.tag,
                  child: Text(language.name),
                ),
            ],
            onChanged: (tag) => ref
                .read(systemPrefsProvider.notifier)
                .update((p) => p.copyWith(language: () => tag)),
          ),
        ),
        const SizedBox(height: 6),
        Text(l10n.translationsWelcome, style: context.text.timestamp),
      ],
    );
  }
}

class _StartSettings extends ConsumerStatefulWidget {
  const _StartSettings();

  @override
  ConsumerState<_StartSettings> createState() => _StartSettingsState();
}

class _StartSettingsState extends ConsumerState<_StartSettings> {
  /// Asked of the system, not stored: the entry can be removed outside
  /// Hardline (Task Manager's Startup tab, for one).
  bool? _autostart;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (Autostart.supported) {
      Autostart.isEnabled().then((on) {
        if (mounted) setState(() => _autostart = on);
      });
    }
  }

  Future<void> _setAutostart(bool on, {required bool minimized}) async {
    setState(() => _error = null);
    try {
      await Autostart.setEnabled(on, minimized: minimized);
      if (mounted) setState(() => _autostart = on);
    } catch (error) {
      if (mounted) {
        setState(() => _error = l10n.systemDidNotAllow(error));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(systemPrefsProvider);
    Future<void> update(SystemPrefs Function(SystemPrefs) change) =>
        ref.read(systemPrefsProvider.notifier).update(change);
    final autostart = _autostart;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (Autostart.supported) ...[
          SettingsSwitchTile(
            key: const Key('settings_autostart'),
            value: autostart ?? false,
            title: l10n.startHardlineWhenI,
            onChanged: autostart == null
                ? null
                : (on) => _setAutostart(on, minimized: prefs.startMinimized),
          ),
          SettingsSwitchTile(
            key: const Key('settings_start_minimized'),
            value: prefs.startMinimized,
            title: l10n.startMinimised,
            subtitle: trayAvailable && prefs.closeToTray
                ? null
                : l10n.taskbarDockRatherThan,
            onChanged: autostart != true
                ? null
                : (on) async {
                    await update((p) => p.copyWith(startMinimized: on));
                    // The entry carries the flag, so it is written again.
                    await _setAutostart(true, minimized: on);
                  },
          ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Text(
                error,
                style: context.text.timestamp.copyWith(
                  color: context.colors.danger,
                ),
              ),
            ),
        ],
        if (trayAvailable)
          SettingsSwitchTile(
            key: const Key('settings_close_to_tray'),
            value: prefs.closeToTray,
            title: l10n.keepRunningTrayWhen,
            subtitle: l10n.callsNotificationsGoQuit,
            onChanged: (on) => update((p) => p.copyWith(closeToTray: on)),
          ),
        if (windowGeometrySupported)
          SettingsSwitchTile(
            key: const Key('settings_remember_window'),
            value: prefs.rememberWindow,
            title: l10n.rememberWindowSizePosition,
            onChanged: (on) => update((p) => p.copyWith(rememberWindow: on)),
          ),
        if (chatWindowsSupported)
          SettingsSwitchTile(
            key: const Key('settings_reopen_chat_windows'),
            value: prefs.reopenChatWindows,
            title: l10n.reopenChatWindows,
            onChanged: (on) => update((p) => p.copyWith(reopenChatWindows: on)),
          ),
      ],
    );
  }
}

class _ProxySettings extends ConsumerStatefulWidget {
  const _ProxySettings();

  @override
  ConsumerState<_ProxySettings> createState() => _ProxySettingsState();
}

class _ProxySettingsState extends ConsumerState<_ProxySettings> {
  late NetworkPrefs _saved;
  late NetworkPrefs _draft;
  late final TextEditingController _proxy;

  /// What was in effect when the app started; a difference needs a restart.
  static NetworkPrefs? _atStart;

  @override
  void initState() {
    super.initState();
    _saved = NetworkPrefs.read(ref.read(prefsProvider));
    _atStart ??= _saved;
    _draft = _saved;
    _proxy = TextEditingController(text: _saved.proxy);
  }

  @override
  void dispose() {
    _proxy.dispose();
    super.dispose();
  }

  bool get _valid =>
      _draft.mode != ProxyMode.manual || parseProxy(_draft.proxy) != null;

  Future<void> _save() async {
    await _draft.save(ref.read(prefsProvider));
    if (mounted) setState(() => _saved = _draft);
  }

  @override
  Widget build(BuildContext context) {
    final muted = context.text.timestamp;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsChoice<ProxyMode>(
          key: const Key('settings_proxy_mode'),
          values: ProxyMode.values,
          selected: _draft.mode,
          labelOf: (mode) => mode.label,
          onChanged: (mode) => setState(
            () => _draft = NetworkPrefs(mode: mode, proxy: _draft.proxy),
          ),
        ),
        const SizedBox(height: 10),
        Text(switch (_draft.mode) {
          ProxyMode.environment => l10n.usesHTTPSPROXYHTTP,
          ProxyMode.none => l10n.alwaysConnectsDirectly,
          ProxyMode.manual => l10n.httpProxyNamePassword,
        }, style: muted),
        if (_draft.mode == ProxyMode.manual) ...[
          const SizedBox(height: 8),
          TextField(
            key: const Key('settings_proxy_field'),
            controller: _proxy,
            decoration: InputDecoration(
              hintText: 'proxy.example.org:3128',
              errorText: _proxy.text.trim().isEmpty || _valid
                  ? null
                  : l10n.expectedHostPort,
            ),
            onChanged: (text) => setState(
              () => _draft = NetworkPrefs(mode: _draft.mode, proxy: text),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Text(l10n.coversMessagesMediaLink, style: muted),
        const SizedBox(height: 10),
        Row(
          children: [
            if (_saved != _atStart)
              Expanded(
                child: Text(
                  l10n.takesEffectNextTime,
                  style: muted.copyWith(color: context.colors.accent),
                ),
              )
            else
              const Spacer(),
            FilledButton(
              key: const Key('settings_proxy_save'),
              onPressed: _draft != _saved && _valid ? _save : null,
              child: Text(l10n.save),
            ),
          ],
        ),
      ],
    );
  }
}
