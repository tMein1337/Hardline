// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';

/// What a tab of the side card shows.
enum SideTab {
  members('Members'),
  media('Media'),
  activity('Activity');

  const SideTab(this.label);

  final String label;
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
    this.dragFillEdge = true,
    this.fillHeight,
    this.showLiveNow = true,
    this.showForYou = true,
    this.showSecondSideCard = true,
    this.sideCardOpen = false,
    this.sideTab = SideTab.members,
    this.secondTab = SideTab.activity,
    this.portraitBelow = kDefaultPortraitBelow,
    this.ultrawideAbove = kDefaultUltrawideAbove,
    this.maxChatWidth = kDefaultMaxChatWidth,
    this.roomCardWidth = kDefaultRoomCardWidth,
    this.sideCardWidth = kDefaultSideCardWidth,
  });

  /// The spaces dock slides away until the pointer reaches the left edge.
  /// Off pins it.
  final bool dockAutoHide;

  /// The edge between the room card and the cards below it can be dragged.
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

  final bool sideCardOpen;
  final SideTab sideTab;
  final SideTab secondTab;

  /// Narrower than this, cards only ever float over the conversation.
  final double portraitBelow;

  /// Wider than this, the conversation stops growing and the side card stays.
  final double ultrawideAbove;

  /// How wide the conversation gets on an ultrawide window.
  final double maxChatWidth;

  /// How wide the room card is: its outer edge can be dragged.
  final double roomCardWidth;

  /// How wide the side card is: its inner edge can be dragged.
  final double sideCardWidth;

  ShellPrefs copyWith({
    bool? dockAutoHide,
    bool? dragFillEdge,
    double? Function()? fillHeight,
    bool? showLiveNow,
    bool? showForYou,
    bool? showSecondSideCard,
    bool? sideCardOpen,
    SideTab? sideTab,
    SideTab? secondTab,
    double? portraitBelow,
    double? ultrawideAbove,
    double? maxChatWidth,
    double? roomCardWidth,
    double? sideCardWidth,
  }) => ShellPrefs(
    dockAutoHide: dockAutoHide ?? this.dockAutoHide,
    dragFillEdge: dragFillEdge ?? this.dragFillEdge,
    fillHeight: fillHeight == null ? this.fillHeight : fillHeight(),
    showLiveNow: showLiveNow ?? this.showLiveNow,
    showForYou: showForYou ?? this.showForYou,
    showSecondSideCard: showSecondSideCard ?? this.showSecondSideCard,
    sideCardOpen: sideCardOpen ?? this.sideCardOpen,
    sideTab: sideTab ?? this.sideTab,
    secondTab: secondTab ?? this.secondTab,
    portraitBelow: portraitBelow ?? this.portraitBelow,
    ultrawideAbove: ultrawideAbove ?? this.ultrawideAbove,
    maxChatWidth: maxChatWidth ?? this.maxChatWidth,
    roomCardWidth: roomCardWidth ?? this.roomCardWidth,
    sideCardWidth: sideCardWidth ?? this.sideCardWidth,
  );

  Map<String, Object?> toJson() => {
    'dockAutoHide': dockAutoHide,
    'dragFillEdge': dragFillEdge,
    'fillHeight': fillHeight,
    'showLiveNow': showLiveNow,
    'showForYou': showForYou,
    'showSecondSideCard': showSecondSideCard,
    'sideCardOpen': sideCardOpen,
    'sideTab': sideTab.name,
    'secondTab': secondTab.name,
    'portraitBelow': portraitBelow,
    'ultrawideAbove': ultrawideAbove,
    'maxChatWidth': maxChatWidth,
    'roomCardWidth': roomCardWidth,
    'sideCardWidth': sideCardWidth,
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
        SideTab.values.where((t) => t.name == json[key]).firstOrNull ??
        fallback;

    final sideTab = tab('sideTab', d.sideTab);
    var secondTab = tab('secondTab', d.secondTab);
    // A tab is never in both cards.
    if (secondTab == sideTab) {
      secondTab = SideTab.values.firstWhere((t) => t != sideTab);
    }

    return ShellPrefs(
      dockAutoHide: b('dockAutoHide', d.dockAutoHide),
      dragFillEdge: b('dragFillEdge', d.dragFillEdge),
      fillHeight: n('fillHeight')?.clamp(0, 4000).toDouble(),
      showLiveNow: b('showLiveNow', d.showLiveNow),
      showForYou: b('showForYou', d.showForYou),
      showSecondSideCard: b('showSecondSideCard', d.showSecondSideCard),
      sideCardOpen: b('sideCardOpen', d.sideCardOpen),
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

/// The narrowest the conversation gets from dragging a card wider.
const kMinChatWidthWhenDragging = 360.0;

const _prefsKey = 'shell_prefs_v1';

class ShellPrefsController extends Notifier<ShellPrefs> {
  @override
  ShellPrefs build() {
    final raw = ref.watch(prefsProvider).getString(_prefsKey);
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
    }
  }

  Future<void> toggleSideCard() =>
      update((p) => p.copyWith(sideCardOpen: !p.sideCardOpen));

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
