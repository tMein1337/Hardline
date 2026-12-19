// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../l10n/l10n.dart';

/// The panes of the settings screen, in sidebar order.
///
/// The sidebar renders from this enum rather than a hardcoded list, the same
/// way the appearance pane renders from `ColorSlot.all` — adding a pane is
/// one entry here and one `case` in the content switch, and it cannot be added
/// to one place while being forgotten in the other.
enum SettingsSection {
  account(Icons.person_outline, group: SettingsGroup.user),
  sessions(Icons.devices, group: SettingsGroup.user),
  security(Icons.shield_outlined, group: SettingsGroup.user),
  appearance(Icons.palette_outlined, group: SettingsGroup.app),
  chat(Icons.chat_bubble_outline, group: SettingsGroup.app),
  notifications(Icons.notifications_none, group: SettingsGroup.app),
  activity(Icons.bolt, group: SettingsGroup.app),
  voice(Icons.mic_none, group: SettingsGroup.app),
  overlay(Icons.layers_outlined, group: SettingsGroup.app),
  hotkeys(Icons.keyboard_outlined, group: SettingsGroup.app),
  system(Icons.computer_outlined, group: SettingsGroup.app),
  updates(Icons.system_update_alt, group: SettingsGroup.about),
  about(Icons.info_outline, group: SettingsGroup.about);

  const SettingsSection(this.icon, {required this.group});

  /// The panes this build shows. The web build leaves out what a browser
  /// cannot do rather than greying it out: calls (voice and video, and the
  /// overlay that shows one), system-wide chords, System (the language, all
  /// it would hold there, moves to Appearance), and the updater, since the
  /// server that serves the web app is what updates it.
  static List<SettingsSection> get shown => kIsWeb
      ? [
          for (final section in values)
            if (!_notOnWeb.contains(section)) section,
        ]
      : values;

  static const _notOnWeb = {voice, overlay, hotkeys, system, updates};

  String get label => switch (this) {
    SettingsSection.account => l10n.account,
    SettingsSection.sessions => l10n.sessions,
    SettingsSection.security => l10n.security,
    SettingsSection.appearance => l10n.appearance,
    SettingsSection.chat => l10n.chat,
    SettingsSection.notifications => l10n.notifications,
    SettingsSection.activity => l10n.activity,
    SettingsSection.voice => l10n.voiceVideo,
    SettingsSection.overlay => l10n.overlay,
    SettingsSection.hotkeys => l10n.hotkeys,
    SettingsSection.system => l10n.system,
    SettingsSection.updates => l10n.updates,
    SettingsSection.about => l10n.about,
  };

  final IconData icon;
  final SettingsGroup group;
}

/// Heading a run of sections in the settings sidebar.
enum SettingsGroup {
  user,
  app,
  about;

  String get label => switch (this) {
    SettingsGroup.user => l10n.userSettings,
    SettingsGroup.app => l10n.appSettings,
    SettingsGroup.about => 'Hardline',
  };
}
