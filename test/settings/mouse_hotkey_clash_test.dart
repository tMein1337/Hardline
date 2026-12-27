// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/hotkeys/hotkey.dart';
import 'package:hardline/features/hotkeys/hotkey_action.dart';
import 'package:hardline/features/hotkeys/hotkeys_controller.dart';
import 'package:hardline/features/overlay/overlay_channel.dart';
import 'package:hardline/features/search/search_prefs.dart';
import 'package:hardline/features/settings/widgets/mouse_hotkey_clash.dart';
import 'package:hardline/features/voice/push_to_talk.dart';
import 'package:hardline/features/voice/voice_prefs_controller.dart';
import 'package:hardline/l10n/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _back = Hotkey(modifiers: 0, key: PushToTalkMouse.back);
const _ctrlBack = Hotkey(
  modifiers: HotkeyModifier.control,
  key: PushToTalkMouse.back,
);

void main() {
  testWidgets(
    'names whatever else the same press would set off',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(FakeMatrixClient()),
        ],
      );
      addTearDown(container.dispose);

      final shown = <String?>[];
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: Consumer(
            builder: (_, ref, _) {
              shown
                ..clear()
                ..addAll([
                  mouseHotkeyClash(ref, MouseHotkeyKind.system, _back),
                  mouseHotkeyClash(ref, MouseHotkeyKind.system, _ctrlBack),
                  mouseHotkeyClash(ref, MouseHotkeyKind.app, _back),
                  mouseHotkeyClash(ref, MouseHotkeyKind.app, _ctrlBack),
                  mouseHotkeyClash(ref, MouseHotkeyKind.pushToTalk, _back),
                ]);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(shown, everyElement(isNull));

      final system = container.read(hotkeysProvider.notifier);
      final app = container.read(appHotkeysProvider.notifier);
      final mute = l10n.sameLabel(HotkeyAction.toggleMute.label);
      final next = l10n.sameLabel(AppHotkey.nextRoom.label);
      final talk = l10n.sameLabel(l10n.pushToTalk);

      // Bound on its own, a system-wide button also fires with Ctrl held.
      system.setBinding(HotkeyAction.toggleMute, _back);
      await tester.pump();
      expect(shown, [null, null, mute, mute, mute]);

      system.setBinding(HotkeyAction.toggleMute, _ctrlBack);
      await tester.pump();
      expect(shown, [null, null, null, mute, mute]);

      system.setBinding(HotkeyAction.toggleMute, null);
      app.set(AppHotkey.nextRoom, _ctrlBack);
      await tester.pump();
      expect(shown, [next, next, null, null, next]);

      final voice = container.read(voicePrefsProvider.notifier);
      voice.setPushToTalkKey(PushToTalkMouse.back);
      voice.setPushToTalk(true);
      await tester.pump();
      expect(shown, [talk, talk, talk, talk, next]);
    },
    skip: !OverlayChannel.hasGlobalHotkeys,
  );
}
