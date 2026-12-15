// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/util/web_address.dart';

void main() {
  test('web pages pass', () {
    for (final url in [
      'https://auth.example.org/authorize?x=1',
      'http://127.0.0.1:8080/login',
      'http://localhost/login',
      'http://[::1]/login',
    ]) {
      expect(isWebAddress(Uri.parse(url)), true, reason: url);
    }
  });

  test('other schemes and remote http do not', () {
    for (final url in [
      'file:///C:/Windows/System32/calc.exe',
      r'file://server/share/evil.exe',
      'ms-settings:privacy',
      'search-ms:query=x&crumb=location:\\\\evil\\share',
      'javascript:alert(1)',
      'http://example.org/login',
      'https:/no-host',
      'mailto:a@example.org',
    ]) {
      expect(isWebAddress(Uri.parse(url)), false, reason: url);
    }
  });
}
