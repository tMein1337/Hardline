// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../overlay/overlay_channel.dart';
import '../overlay/overlay_provider.dart';
import 'call_controller_provider.dart';
import 'livekit_call_controller.dart';
import 'push_to_talk.dart';
import 'voice_prefs_controller.dart';

/// The runner's raw-input watch, for Windows.
///
/// Rides the overlay's channel because there is only one: a second
/// `OverlayChannel` would replace the first one's handler and deafen it (see
/// `hotkeyBinderProvider`).
class ChannelPushToTalkSource implements PushToTalkSource {
  ChannelPushToTalkSource(this.channel);

  final OverlayChannel channel;

  @override
  Stream<bool> get presses => channel.pushToTalk;

  @override
  Future<bool> arm(int key) => channel.setPushToTalkKey(key);

  @override
  Future<void> dispose() async {}
}

/// Whether push to talk is in use with a key that would be typed: a text field
/// then takes no caret that nobody asked for.
final pushToTalkTypesProvider = Provider<bool Function()>(
  (ref) => () {
    final prefs = ref.read(voicePrefsProvider);
    return prefs.pushToTalk &&
        pushToTalkTypes(prefs.pushToTalkKey) &&
        const {
          CallStatus.joining,
          CallStatus.connected,
        }.contains(ref.read(callControllerProvider).status);
  },
);

/// Watches the push-to-talk key while it is wanted.
///
/// System-wide on Windows, where the runner can read raw input. Elsewhere only
/// while Hardline is in front — see [InAppPushToTalkSource].
final pushToTalkBinderProvider = Provider<PushToTalkBinder>((ref) {
  final controller = ref.watch(callControllerProvider);
  final source = OverlayChannel.hasGlobalPushToTalk
      ? ChannelPushToTalkSource(ref.watch(overlayChannelProvider))
      : InAppPushToTalkSource();
  final binder = PushToTalkBinder(source: source, latch: controller.pushToTalk);

  void apply() {
    final prefs = ref.read(voicePrefsProvider);
    binder.apply(
      enabled: prefs.pushToTalk,
      key: prefs.pushToTalkKey,
      inCall: controller.isInCall,
    );
  }

  // `listen`, not `watch`: rebuilding would drop a held key and re-arm the
  // platform on every volume slider tick.
  ref.listen(voicePrefsProvider, (_, _) => apply());
  controller.addListener(apply);
  apply();

  ref.onDispose(() {
    controller.removeListener(apply);
    unawaited(binder.dispose().then((_) => source.dispose()));
  });
  return binder;
});
