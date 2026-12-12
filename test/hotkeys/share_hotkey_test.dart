// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/hotkeys/hotkey_action.dart';
import 'package:hardline/features/hotkeys/share_hotkey.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('start sharing has its own id and comes before stop', () {
    expect(HotkeyAction.startScreenShare.id, 6);
    expect(
      HotkeyAction.values.map((a) => a.id).toSet().length,
      HotkeyAction.values.length,
    );
    final calls = HotkeyAction.alwaysOn.toList();
    expect(
      calls.indexOf(HotkeyAction.startScreenShare),
      calls.indexOf(HotkeyAction.stopScreenShares) - 1,
    );
  });

  test('what the share hotkey shares is remembered', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    ProviderContainer make() {
      final c = ProviderContainer(
        overrides: [prefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(c.dispose);
      return c;
    }

    final first = make();
    expect(
      first.read(shareHotkeyTargetProvider),
      ShareHotkeyTarget.focusedWindow,
    );
    first.read(shareHotkeyTargetProvider.notifier).set(ShareHotkeyTarget.ask);
    expect(make().read(shareHotkeyTargetProvider), ShareHotkeyTarget.ask);
  });
}
