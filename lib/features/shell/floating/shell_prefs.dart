// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/setting_stored.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../l10n/l10n.dart';

/// What a tab of the side card shows.
enum SideTab {
  members,
  media,
  threads,
  pinned,
  activity;

  const SideTab();

  /// The tabs this build offers. Media lists what the local search index
  /// holds, and the web build has none, so it leaves the tab out.
  static List<SideTab> get shown => kIsWeb
      ? [
          for (final tab in values)
            if (tab != media) tab,
        ]
      : values;

  String get label => switch (this) {
    SideTab.members => l10n.members,
    SideTab.media => l10n.media,
    SideTab.threads => l10n.threads,
    SideTab.pinned => l10n.pinnedTab,
    SideTab.activity => l10n.activity,
  };
}

/// How the floating layouts arrange themselves, per computer.
///
/// Like the layout itself this is about the screen in front of you, so it is
/// not namespaced by account. Every field has a default that is only a
/// suggestion: each card can be pinned or hidden.
@immutable
class ShellPrefs {
  const ShellPrefs({
    this.dockAutoHide = true,
    this.dockAutoHideWide = false,
    this.dragFillEdge = true,
    this.fillHeight,
    this.showLiveNow = true,
    this.showForYou = true,
    this.showSecondSideCard = true,
    this.sideCardOpen = false,
    this.sideCardOpenWide = true,
    this.sideTab = SideTab.members,
    this.secondTab = SideTab.activity,
    this.portraitBelow = kDefaultPortraitBelow,
    this.ultrawideAbove = kDefaultUltrawideAbove,
    this.maxChatWidth = kDefaultMaxChatWidth,
    this.roomCardWidth = kDefaultRoomCardWidth,
    this.sideCardWidth = kDefaultSideCardWidth,
    this.splitFraction = kDefaultSplitFraction,
    this.sideSplit = kDefaultSideSplit,
    this.phoneBlur = false,
  });

  /// The spaces dock slides away until the pointer reaches the left edge.
  /// Off pins it.
  final bool dockAutoHide;

  /// The same in an ultrawide window, where the dock starts pinned: there
  /// is room for it.
  final bool dockAutoHideWide;

  /// The edges between cards above each other can be dragged: the room card
  /// and the cards below it, and the two side cards.
  final bool dragFillEdge;

  /// How tall the cards below the room card may grow, once the edge has been
  /// dragged. Null: as tall as their content wants.
  final double? fillHeight;

  /// Information-rich only: the "Live now" card.
  final bool showLiveNow;

  /// Information-rich only: the "For you" card.
  final bool showForYou;

  /// Information-rich only: a second card under the side card.
  final bool showSecondSideCard;

  /// Whether the side card is open in a window narrower than ultrawide.
  final bool sideCardOpen;

  /// Whether it is open in an ultrawide window, where it starts open: there
  /// is room for it beside a conversation that stops growing anyway.
  final bool sideCardOpenWide;
  final SideTab sideTab;
  final SideTab secondTab;

  /// Narrower than this, cards only ever float over the conversation.
  final double portraitBelow;

  /// Wider than this, the conversation stops growing, and the side card and
  /// the dock have their own open and pinned choices.
  final double ultrawideAbove;

  /// How wide the conversation gets on an ultrawide window.
  final double maxChatWidth;

  /// How wide the room card is: its outer edge can be dragged.
  final double roomCardWidth;

  /// How wide the side card is: its inner edge can be dragged.
  final double sideCardWidth;

  /// With two chats side by side, how much of the width the first one takes.
  /// Their shared edge can be dragged.
  final double splitFraction;

  /// With two side cards, how much of the height the upper one takes.
  final double sideSplit;

  /// Whether a theme's blurred cards are blurred in the phone layout too. Off,
  /// they are opaque there: many phones cannot blur them in every frame of a
  /// scroll in the browser.
  final bool phoneBlur;

  ShellPrefs copyWith({
    bool? dockAutoHide,
    bool? dockAutoHideWide,
    bool? dragFillEdge,
    double? Function()? fillHeight,
    bool? showLiveNow,
    bool? showForYou,
    bool? showSecondSideCard,
    bool? sideCardOpen,
    bool? sideCardOpenWide,
    SideTab? sideTab,
    SideTab? secondTab,
    double? portraitBelow,
    double? ultrawideAbove,
    double? maxChatWidth,
    double? roomCardWidth,
    double? sideCardWidth,
    double? splitFraction,
    double? sideSplit,
    bool? phoneBlur,
  }) => ShellPrefs(
    dockAutoHide: dockAutoHide ?? this.dockAutoHide,
    dockAutoHideWide: dockAutoHideWide ?? this.dockAutoHideWide,
    dragFillEdge: dragFillEdge ?? this.dragFillEdge,
    fillHeight: fillHeight == null ? this.fillHeight : fillHeight(),
    showLiveNow: showLiveNow ?? this.showLiveNow,
    showForYou: showForYou ?? this.showForYou,
    showSecondSideCard: showSecondSideCard ?? this.showSecondSideCard,
    sideCardOpen: sideCardOpen ?? this.sideCardOpen,
    sideCardOpenWide: sideCardOpenWide ?? this.sideCardOpenWide,
    sideTab: sideTab ?? this.sideTab,
    secondTab: secondTab ?? this.secondTab,
    portraitBelow: portraitBelow ?? this.portraitBelow,
    ultrawideAbove: ultrawideAbove ?? this.ultrawideAbove,
    maxChatWidth: maxChatWidth ?? this.maxChatWidth,
    roomCardWidth: roomCardWidth ?? this.roomCardWidth,
    sideCardWidth: sideCardWidth ?? this.sideCardWidth,
    splitFraction: splitFraction ?? this.splitFraction,
    sideSplit: sideSplit ?? this.sideSplit,
    phoneBlur: phoneBlur ?? this.phoneBlur,
  );

  Map<String, Object?> toJson() => {
    'dockAutoHide': dockAutoHide,
    'dockAutoHideWide': dockAutoHideWide,
    'dragFillEdge': dragFillEdge,
    'fillHeight': fillHeight,
    'showLiveNow': showLiveNow,
    'showForYou': showForYou,
    'showSecondSideCard': showSecondSideCard,
    'sideCardOpen': sideCardOpen,
    'sideCardOpenWide': sideCardOpenWide,
    'sideTab': sideTab.name,
    'secondTab': secondTab.name,
    'portraitBelow': portraitBelow,
    'ultrawideAbove': ultrawideAbove,
    'maxChatWidth': maxChatWidth,
    'roomCardWidth': roomCardWidth,
    'sideCardWidth': sideCardWidth,
    'splitFraction': splitFraction,
    'sideSplit': sideSplit,
    'phoneBlur': phoneBlur,
  };

  /// Reads what [toJson] wrote. Anything missing or of the wrong type falls
  /// back to its default, so a value from another build cannot stop the window
  /// from opening.
  factory ShellPrefs.fromJson(Map<String, Object?> json) {
    const d = ShellPrefs();
    bool b(String key, bool fallback) {
      final value = json[key];
      return value is bool ? value : fallback;
    }

    double? n(String key) {
      final value = json[key];
      return value is num && value.isFinite ? value.toDouble() : null;
    }

    SideTab tab(String key, SideTab fallback) =>
        SideTab.shown.where((t) => t.name == json[key]).firstOrNull ?? fallback;

    final sideTab = tab('sideTab', d.sideTab);
    var secondTab = tab('secondTab', d.secondTab);
    // A tab is never in both cards.
    if (secondTab == sideTab) {
      secondTab = SideTab.shown.firstWhere((t) => t != sideTab);
    }

    return ShellPrefs(
      dockAutoHide: b('dockAutoHide', d.dockAutoHide),
      dockAutoHideWide: b('dockAutoHideWide', d.dockAutoHideWide),
      dragFillEdge: b('dragFillEdge', d.dragFillEdge),
      fillHeight: n('fillHeight')?.clamp(0, 4000).toDouble(),
      showLiveNow: b('showLiveNow', d.showLiveNow),
      showForYou: b('showForYou', d.showForYou),
      showSecondSideCard: b('showSecondSideCard', d.showSecondSideCard),
      sideCardOpen: b('sideCardOpen', d.sideCardOpen),
      sideCardOpenWide: b('sideCardOpenWide', d.sideCardOpenWide),
      sideTab: sideTab,
      secondTab: secondTab,
      portraitBelow: (n('portraitBelow') ?? d.portraitBelow)
          .clamp(kPortraitRange.$1, kPortraitRange.$2)
          .toDouble(),
      ultrawideAbove: (n('ultrawideAbove') ?? d.ultrawideAbove)
          .clamp(kUltrawideRange.$1, kUltrawideRange.$2)
          .toDouble(),
      maxChatWidth: (n('maxChatWidth') ?? d.maxChatWidth)
          .clamp(kMaxChatRange.$1, kMaxChatRange.$2)
          .toDouble(),
      roomCardWidth: (n('roomCardWidth') ?? d.roomCardWidth)
          .clamp(kRoomCardRange.$1, kRoomCardRange.$2)
          .toDouble(),
      sideCardWidth: (n('sideCardWidth') ?? d.sideCardWidth)
          .clamp(kSideCardRange.$1, kSideCardRange.$2)
          .toDouble(),
      splitFraction: (n('splitFraction') ?? d.splitFraction)
          .clamp(kSplitRange.$1, kSplitRange.$2)
          .toDouble(),
      sideSplit: (n('sideSplit') ?? d.sideSplit).clamp(0, 1).toDouble(),
      phoneBlur: b('phoneBlur', d.phoneBlur),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ShellPrefs && mapEquals(toJson(), other.toJson());

  @override
  int get hashCode => Object.hashAll(toJson().values);
}

const kDefaultPortraitBelow = 900.0;
const kDefaultUltrawideAbove = 2400.0;
const kDefaultMaxChatWidth = 1200.0;
const kPortraitRange = (600.0, 1400.0);
const kUltrawideRange = (1600.0, 4000.0);
const kMaxChatRange = (800.0, 2000.0);
const kDefaultRoomCardWidth = 272.0;
const kDefaultSideCardWidth = 300.0;
const kRoomCardRange = (220.0, 480.0);
const kSideCardRange = (240.0, 600.0);
const kDefaultSplitFraction = 0.5;
const kSplitRange = (0.2, 0.8);

/// With two side cards, the upper one takes three fifths of the height.
const kDefaultSideSplit = 0.6;

/// The shortest a side card is dragged: its tabs and a few rows, or a bit of a
/// thread with its message field and one person to mention above it.
const kMinSideCardHeight = 250.0;

/// The narrowest the conversation gets from dragging a card wider.
const kMinChatWidthWhenDragging = 360.0;

const _prefsKey = 'shell_prefs_v1';

class ShellPrefsController extends Notifier<ShellPrefs> {
  @override
  ShellPrefs build() {
    ref.watch(prefsProvider);
    return _stored();
  }

  /// Takes in what another window or computer changed. What is open here and
  /// how wide it is stays: that is about this window.
  void takeIn() => state = _stored().copyWith(
    fillHeight: () => state.fillHeight,
    sideCardOpen: state.sideCardOpen,
    sideCardOpenWide: state.sideCardOpenWide,
    sideTab: state.sideTab,
    secondTab: state.secondTab,
    roomCardWidth: state.roomCardWidth,
    sideCardWidth: state.sideCardWidth,
    splitFraction: state.splitFraction,
  );

  ShellPrefs _stored() {
    final raw = ref.read(prefsProvider).getString(_prefsKey);
    if (raw == null) return const ShellPrefs();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) return ShellPrefs.fromJson(decoded);
    } catch (_) {
      // Unreadable: defaults, as for every other setting.
    }
    return const ShellPrefs();
  }

  /// Applies [change] and stores the result. With [commit] false only the
  /// state moves, which is what a drag does until it is let go.
  Future<void> update(
    ShellPrefs Function(ShellPrefs) change, {
    bool commit = true,
  }) async {
    final next = change(state);
    if (next != state) state = next;
    if (commit) {
      await ref
          .read(prefsProvider)
          .setString(_prefsKey, jsonEncode(state.toJson()));
      settingStored.value++;
    }
  }

  /// Opens or closes the side card for the window as it is now: an
  /// ultrawide window keeps its own choice.
  Future<void> toggleSideCard() => setSideCard(
    open: ref.read(ultrawideWindowProvider)
        ? !state.sideCardOpenWide
        : !state.sideCardOpen,
  );

  /// Pins or unpins the spaces dock for the window as it is now: an
  /// ultrawide window keeps its own choice.
  Future<void> toggleDockPinned() => update(
    (p) => ref.read(ultrawideWindowProvider)
        ? p.copyWith(dockAutoHideWide: !p.dockAutoHideWide)
        : p.copyWith(dockAutoHide: !p.dockAutoHide),
  );

  Future<void> setSideCard({required bool open}) => update(
    (p) => ref.read(ultrawideWindowProvider)
        ? p.copyWith(sideCardOpenWide: open)
        : p.copyWith(sideCardOpen: open),
  );

  /// Shows [tab] in the side card. If the second card had it, the two swap.
  Future<void> showTab(SideTab tab, {bool second = false}) => update((p) {
    final current = second ? p.secondTab : p.sideTab;
    if (current == tab) return p;
    final other = second ? p.sideTab : p.secondTab;
    final swap = other == tab;
    return second
        ? p.copyWith(secondTab: tab, sideTab: swap ? current : null)
        : p.copyWith(sideTab: tab, secondTab: swap ? current : null);
  });
}

final shellPrefsProvider = NotifierProvider<ShellPrefsController, ShellPrefs>(
  ShellPrefsController.new,
);

/// The shape of the window, which decides whether cards are pinned beside the
/// conversation or only float over it.
enum WindowShape {
  /// Narrow: cards only overlay.
  portrait,
  normal,

  /// Very wide: the conversation stops growing, the side card stays.
  ultrawide;

  static WindowShape of(double width, ShellPrefs prefs) {
    if (width < prefs.portraitBelow) return portrait;
    if (width > prefs.ultrawideAbove) return ultrawide;
    return normal;
  }
}

/// Whether the floating shell is ultrawide right now. The shell sets it
/// when its shape changes; everything else only reads it.
class UltrawideWindow extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool wide) {
    if (state != wide) state = wide;
  }
}

final ultrawideWindowProvider = NotifierProvider<UltrawideWindow, bool>(
  UltrawideWindow.new,
);

/// Whether the side card is open in the window as it is now.
final sideCardShownProvider = Provider<bool>((ref) {
  final prefs = ref.watch(shellPrefsProvider);
  return ref.watch(ultrawideWindowProvider)
      ? prefs.sideCardOpenWide
      : prefs.sideCardOpen;
});

/// Whether the spaces dock hides in the window as it is now.
final dockAutoHideShownProvider = Provider<bool>((ref) {
  final prefs = ref.watch(shellPrefsProvider);
  return ref.watch(ultrawideWindowProvider)
      ? prefs.dockAutoHideWide
      : prefs.dockAutoHide;
});
