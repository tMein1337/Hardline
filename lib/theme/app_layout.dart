// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers/injected_providers.dart';
import '../l10n/l10n.dart';

/// Which arrangement of the main window is in use.
///
/// [simple] and [informationRich] are the floating layouts: the conversation
/// as a base plate with cards laid over it. [legacy] is the three fixed
/// columns Hardline had before 1.0, kept exactly as they were for anyone who
/// prefers them.
enum AppLayout {
  /// Spaces dock and room card run the full height, the account sits in the
  /// room card, one side card. The default.
  simple,

  /// Shorter dock and room card, the account in a card of its own, and the
  /// "Live now" and "For you" cards in the space that frees up.
  informationRich,

  /// The fixed columns: space rail, room list, chat.
  legacy;

  bool get isFloating => this != legacy;

  String get label => switch (this) {
    simple => l10n.simple,
    informationRich => 'Information-rich',
    legacy => l10n.legacy,
  };
}

const _prefsKey = 'app_layout_v1';

/// The chosen layout, per computer rather than per account: it is about the
/// screen in front of you, like the text size.
class LayoutController extends Notifier<AppLayout> {
  @override
  AppLayout build() {
    final raw = ref.watch(prefsProvider).getString(_prefsKey);
    // Unknown or missing names fall back to the default rather than failing,
    // so a value written by a newer build cannot keep the window from opening.
    return AppLayout.values.where((l) => l.name == raw).firstOrNull ??
        AppLayout.simple;
  }

  Future<void> set(AppLayout layout) async {
    if (layout == state) return;
    state = layout;
    await ref.read(prefsProvider).setString(_prefsKey, layout.name);
  }
}

final layoutProvider = NotifierProvider<LayoutController, AppLayout>(
  LayoutController.new,
);

/// Whether the phone layout is on screen (`phone_shell.dart`), which uses the
/// floating rules whatever layout is chosen.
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

/// The layout whose rules decide where a room is filed: the chosen one, or
/// Simple while the phone layout shows the floating dock and room lists in
/// its place.
final placementLayoutProvider = Provider<AppLayout>((ref) {
  final layout = ref.watch(layoutProvider);
  if (!layout.isFloating && ref.watch(phoneLayoutActiveProvider)) {
    return AppLayout.simple;
  }
  return layout;
});
