// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers/injected_providers.dart';
import '../l10n/l10n.dart';

/// Which arrangement of the main window is in use.
///
/// Both are floating layouts: the conversation as a base plate with cards laid
/// over it. The fixed columns Hardline had before 1.0 are gone; a setting
/// still naming them opens [simple].
enum AppLayout {
  /// Spaces dock and room card run the full height, the account sits in the
  /// room card, one side card. The default.
  simple,

  /// Shorter dock and room card, the account in a card of its own, and the
  /// "Live now" and "For you" cards in the space that frees up.
  informationRich;

  String get label => switch (this) {
    simple => l10n.simple,
    informationRich => l10n.informationRich,
  };
}

/// Where the chosen layout is stored.
const kLayoutPrefsKey = 'app_layout_v1';

/// What [kLayoutPrefsKey] holds for someone who last used the fixed columns
/// removed after 1.0. Read as [AppLayout.simple].
const kRemovedLegacyLayout = 'legacy';

/// The chosen layout, per computer rather than per account: it is about the
/// screen in front of you, like the text size.
class LayoutController extends Notifier<AppLayout> {
  @override
  AppLayout build() {
    final raw = ref.watch(prefsProvider).getString(kLayoutPrefsKey);
    // Unknown or missing names fall back to the default rather than failing,
    // so a value written by a newer build cannot keep the window from opening.
    // That includes "legacy", the fixed columns removed after 1.0.
    return AppLayout.values.where((l) => l.name == raw).firstOrNull ??
        AppLayout.simple;
  }

  Future<void> set(AppLayout layout) async {
    if (layout == state) return;
    state = layout;
    await ref.read(prefsProvider).setString(kLayoutPrefsKey, layout.name);
  }
}

final layoutProvider = NotifierProvider<LayoutController, AppLayout>(
  LayoutController.new,
);

/// Whether the phone layout is on screen (`phone_shell.dart`): one chat at a
/// time, no split, no side card.
class PhoneLayoutActive extends Notifier<bool> {
  @override
  bool build() => false;

  // Shells that are on screen. A shell that replaces another in the same
  // frame may say so before the old one says it is gone.
  int _shells = 0;

  /// A phone shell is on screen.
  void enter() {
    _shells++;
    if (ref.mounted) state = true;
  }

  /// A phone shell is gone; also called when the app may be closing.
  void leave() {
    if (_shells > 0) _shells--;
    if (ref.mounted) state = _shells > 0;
  }
}

final phoneLayoutActiveProvider = NotifierProvider<PhoneLayoutActive, bool>(
  PhoneLayoutActive.new,
);
