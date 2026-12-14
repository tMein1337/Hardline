// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../system/autostart.dart';
import '../system/network_prefs.dart';
import '../system/system_prefs.dart';
import '../widgets/settings_layout.dart';

/// How Hardline sits on this computer: starting with it, the tray, and the
/// way out to the network.
class SystemPane extends ConsumerWidget {
  const SystemPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SettingsPane(
      title: 'System',
      description: 'Starting with your computer, the tray, and the network.',
      children: [
        if (Autostart.supported || trayAvailable) ...[
          const SettingsLabel('Starting and closing'),
          const SettingsCard(
            key: Key('settings_system_start'),
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: _StartSettings(),
          ),
          const SizedBox(height: 22),
        ],
        const SettingsLabel('Proxy'),
        const SettingsCard(
          key: Key('settings_system_proxy'),
          child: _ProxySettings(),
        ),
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
        setState(() => _error = 'Your system did not allow it: $error');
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
            title: 'Start Hardline when I sign in to this computer',
            onChanged: autostart == null
                ? null
                : (on) => _setAutostart(on, minimized: prefs.startMinimized),
          ),
          SettingsSwitchTile(
            key: const Key('settings_start_minimized'),
            value: prefs.startMinimized,
            title: 'Start it minimised',
            subtitle: trayAvailable && prefs.closeToTray
                ? null
                : 'In the taskbar or dock rather than in front.',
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
            title: 'Keep running in the tray when I close the window',
            subtitle:
                'Calls and notifications go on. Quit from the tray icon’s '
                'menu.',
            onChanged: (on) => update((p) => p.copyWith(closeToTray: on)),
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
          ProxyMode.environment =>
            'Uses HTTPS_PROXY, HTTP_PROXY and NO_PROXY if they are set, '
                'otherwise connects directly.',
          ProxyMode.none => 'Always connects directly.',
          ProxyMode.manual =>
            'An HTTP proxy. A name and password go in front: '
                'name:password@host:port.',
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
                  : 'Expected host:port',
            ),
            onChanged: (text) => setState(
              () => _draft = NetworkPrefs(mode: _draft.mode, proxy: text),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Text(
          'Covers messages, media, link previews and updates. Voice and video '
          'connect on their own and do not use it.',
          style: muted,
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            if (_saved != _atStart)
              Expanded(
                child: Text(
                  'Takes effect the next time Hardline starts.',
                  style: muted.copyWith(color: context.colors.accent),
                ),
              )
            else
              const Spacer(),
            FilledButton(
              key: const Key('settings_proxy_save'),
              onPressed: _draft != _saved && _valid ? _save : null,
              child: const Text('Save'),
            ),
          ],
        ),
      ],
    );
  }
}
