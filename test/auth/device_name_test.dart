// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/auth/login_controller.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('a new session is named after the platform it runs on', () {
    const names = {
      TargetPlatform.windows: 'Hardline (Windows)',
      TargetPlatform.macOS: 'Hardline (macOS)',
      TargetPlatform.linux: 'Hardline (Linux)',
    };
    for (final MapEntry(key: platform, value: name) in names.entries) {
      debugDefaultTargetPlatformOverride = platform;
      expect(deviceDisplayName(), name);
    }
  });
}
