// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/injected_providers.dart';
import '../../l10n/l10n.dart';

/// How the tiles of a call are arranged.
enum CallLayout {
  /// Focus while somebody shares a screen, a grid otherwise.
  auto,
  grid,
  focus;

  const CallLayout();

  String get label => switch (this) {
    CallLayout.auto => l10n.auto,
    CallLayout.grid => l10n.grid,
    CallLayout.focus => l10n.focus,
  };
}

/// The most video this computer asks the SFU for, per stream.
enum ReceiveLimit {
  none,
  p1080,
  p720,
  p360;

  String get label => switch (this) {
    ReceiveLimit.none => l10n.noLimit,
    ReceiveLimit.p1080 => '1080p',
    ReceiveLimit.p720 => '720p',
    ReceiveLimit.p360 => '360p',
  };
}

/// The most frames a second this computer asks the SFU for, per stream.
enum ReceiveFps {
  none,
  fps30,
  fps15;

  /// Null asks for every frame there is.
  int? get value => switch (this) {
    ReceiveFps.none => null,
    ReceiveFps.fps30 => 30,
    ReceiveFps.fps15 => 15,
  };

  String get label => value == null ? l10n.noLimit : '$value fps';
}

/// How many frames a second my screen shares are sent with.
enum ScreenShareFps {
  fps15(15),
  fps30(30),
  fps60(60);

  const ScreenShareFps(this.value);

  final int value;

  String get label => '$value fps';
}

/// What is left of a stream hidden only for you.
enum HiddenStreamDisplay {
  placeholder,
  remove;

  const HiddenStreamDisplay();

  String get label => switch (this) {
    HiddenStreamDisplay.placeholder => l10n.placeholder,
    HiddenStreamDisplay.remove => l10n.removeTile,
  };
}

/// How the call view behaves, per computer.
@immutable
class CallViewPrefs {
  const CallViewPrefs({
    this.layout = CallLayout.auto,
    this.hideBars = true,
    this.alwaysShowTop = false,
    this.alwaysShowControls = false,
    this.pinButtons = true,
    this.pip = false,
    this.doubleClickMs = 250,
    this.receiveLimit = ReceiveLimit.none,
    this.receiveFps = ReceiveFps.none,
    this.showCameras = true,
    this.showScreens = true,
    this.hiddenDisplay = HiddenStreamDisplay.placeholder,
    this.sendScreenLayers = true,
    this.screenShareFps = ScreenShareFps.fps30,
  });

  final CallLayout layout;

  /// Bars go away while the mouse rests, when their room helps the tiles.
  final bool hideBars;

  /// The top bar never hides.
  final bool alwaysShowTop;

  /// The control bar never hides.
  final bool alwaysShowControls;

  /// The bars carry a pin button.
  final bool pinButtons;

  /// The floating video is on when the call is not on screen.
  final bool pip;

  /// How quickly a second click must follow to count as a double click.
  final int doubleClickMs;

  final ReceiveLimit receiveLimit;

  final ReceiveFps receiveFps;

  /// Other people's cameras are received.
  final bool showCameras;

  /// Other people's screen shares are received.
  final bool showScreens;

  final HiddenStreamDisplay hiddenDisplay;

  /// My screen shares also go out at 720p and 360p, so others can pick a
  /// lower quality. Costs upload, but only while someone receives them.
  final bool sendScreenLayers;

  /// Used from the next share on.
  final ScreenShareFps screenShareFps;

  static const minDoubleClickMs = 150;
  static const maxDoubleClickMs = 500;

  CallViewPrefs copyWith({
    CallLayout? layout,
    bool? hideBars,
    bool? alwaysShowTop,
    bool? alwaysShowControls,
    bool? pinButtons,
    bool? pip,
    int? doubleClickMs,
    ReceiveLimit? receiveLimit,
    ReceiveFps? receiveFps,
    bool? showCameras,
    bool? showScreens,
    HiddenStreamDisplay? hiddenDisplay,
    bool? sendScreenLayers,
    ScreenShareFps? screenShareFps,
  }) => CallViewPrefs(
    layout: layout ?? this.layout,
    hideBars: hideBars ?? this.hideBars,
    alwaysShowTop: alwaysShowTop ?? this.alwaysShowTop,
    alwaysShowControls: alwaysShowControls ?? this.alwaysShowControls,
    pinButtons: pinButtons ?? this.pinButtons,
    pip: pip ?? this.pip,
    doubleClickMs: doubleClickMs ?? this.doubleClickMs,
    receiveLimit: receiveLimit ?? this.receiveLimit,
    receiveFps: receiveFps ?? this.receiveFps,
    showCameras: showCameras ?? this.showCameras,
    showScreens: showScreens ?? this.showScreens,
    hiddenDisplay: hiddenDisplay ?? this.hiddenDisplay,
    sendScreenLayers: sendScreenLayers ?? this.sendScreenLayers,
    screenShareFps: screenShareFps ?? this.screenShareFps,
  );

  Map<String, Object?> toJson() => {
    'layout': layout.name,
    'hideBars': hideBars,
    'alwaysShowTop': alwaysShowTop,
    'alwaysShowControls': alwaysShowControls,
    'pinButtons': pinButtons,
    'pip': pip,
    'doubleClickMs': doubleClickMs,
    'receiveLimit': receiveLimit.name,
    'receiveFps': receiveFps.name,
    'showCameras': showCameras,
    'showScreens': showScreens,
    'hiddenDisplay': hiddenDisplay.name,
    'sendScreenLayers': sendScreenLayers,
    'screenShareFps': screenShareFps.name,
  };

  factory CallViewPrefs.fromJson(Map<String, Object?> json) {
    const d = CallViewPrefs();
    T pick<T extends Enum>(List<T> values, String key, T fallback) =>
        values.where((v) => v.name == json[key]).firstOrNull ?? fallback;
    bool flag(String key, bool fallback) =>
        json[key] is bool ? json[key]! as bool : fallback;
    final ms = json['doubleClickMs'];
    return CallViewPrefs(
      layout: pick(CallLayout.values, 'layout', d.layout),
      hideBars: flag('hideBars', d.hideBars),
      alwaysShowTop: flag('alwaysShowTop', d.alwaysShowTop),
      alwaysShowControls: flag('alwaysShowControls', d.alwaysShowControls),
      pinButtons: flag('pinButtons', d.pinButtons),
      pip: flag('pip', d.pip),
      doubleClickMs: ms is int
          ? ms.clamp(minDoubleClickMs, maxDoubleClickMs)
          : d.doubleClickMs,
      receiveLimit: pick(ReceiveLimit.values, 'receiveLimit', d.receiveLimit),
      receiveFps: pick(ReceiveFps.values, 'receiveFps', d.receiveFps),
      showCameras: flag('showCameras', d.showCameras),
      showScreens: flag('showScreens', d.showScreens),
      hiddenDisplay: pick(
        HiddenStreamDisplay.values,
        'hiddenDisplay',
        d.hiddenDisplay,
      ),
      sendScreenLayers: flag('sendScreenLayers', d.sendScreenLayers),
      screenShareFps: pick(
        ScreenShareFps.values,
        'screenShareFps',
        d.screenShareFps,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CallViewPrefs && mapEquals(other.toJson(), toJson());

  @override
  int get hashCode => Object.hashAll(toJson().values);
}

class CallViewPrefsController extends Notifier<CallViewPrefs> {
  static const _key = 'call_view_v1';

  @override
  CallViewPrefs build() {
    final raw = ref.watch(prefsProvider).getString(_key);
    if (raw == null) return const CallViewPrefs();
    try {
      return CallViewPrefs.fromJson(
        (jsonDecode(raw) as Map).cast<String, Object?>(),
      );
    } on FormatException {
      return const CallViewPrefs();
    } on TypeError {
      return const CallViewPrefs();
    }
  }

  void update(CallViewPrefs Function(CallViewPrefs) change) {
    state = change(state);
    ref.read(prefsProvider).setString(_key, jsonEncode(state.toJson()));
  }
}

final callViewPrefsProvider =
    NotifierProvider<CallViewPrefsController, CallViewPrefs>(
      CallViewPrefsController.new,
    );

/// The tile in focus, by its key; null lets the layout choose.
class FocusedTile extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? key) => state = key;
}

final focusedTileProvider = NotifierProvider<FocusedTile, String?>(
  FocusedTile.new,
);

/// The stream shown over the whole window, by its tile key.
class FullscreenTile extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? key) => state = key;
}

final fullscreenTileProvider = NotifierProvider<FullscreenTile, String?>(
  FullscreenTile.new,
);

/// Whether the floating video is showing, for this session. Starts from the
/// setting; the button in the control bar flips it.
class PipShown extends Notifier<bool> {
  @override
  bool build() => ref.watch(callViewPrefsProvider.select((p) => p.pip));

  void toggle() => state = !state;
}

final pipShownProvider = NotifierProvider<PipShown, bool>(PipShown.new);
