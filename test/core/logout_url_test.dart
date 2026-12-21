// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/platform/left_session.dart';

void main() {
  test('logs out at the root of a homeserver', () {
    expect(
      logoutUrl(Uri.parse('https://example.org')).toString(),
      'https://example.org/_matrix/client/v3/logout',
    );
    expect(
      logoutUrl(Uri.parse('https://example.org/')).toString(),
      'https://example.org/_matrix/client/v3/logout',
    );
  });

  test('keeps the path of a homeserver that lives below one', () {
    expect(
      logoutUrl(Uri.parse('https://example.org/matrix')).toString(),
      'https://example.org/matrix/_matrix/client/v3/logout',
    );
    expect(
      logoutUrl(Uri.parse('http://localhost:8008/matrix/')).toString(),
      'http://localhost:8008/matrix/_matrix/client/v3/logout',
    );
  });
}
