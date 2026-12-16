// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/util/app_log.dart';
import 'package:hardline/features/settings/bug_report/bug_report_dialog.dart';

void main() {
  group('AppLog.redact', () {
    setUp(AppLog.clear);

    test('takes out bearer and access tokens', () {
      expect(
        AppLog.redact('Authorization: Bearer syt_abc.def-123'),
        'Authorization: Bearer <redacted>',
      );
      expect(
        AppLog.redact('{"access_token": "syt_secret", "device_id": "X"}'),
        '{"access_token": "<redacted>", "device_id": "X"}',
      );
      expect(
        AppLog.redact('/sync?access_token=abc&since=s1'),
        '/sync?access_token=<redacted>&since=s1',
      );
    });

    test('takes out passwords in URLs', () {
      expect(
        AppLog.redact('proxy http://ole:hunter2@proxy:3128'),
        'proxy http://ole:<redacted>@proxy:3128',
      );
    });

    test('replaces Matrix IDs by stand-ins', () {
      expect(
        AppLog.redact('Joined !room:example.org as @ole:example.org'),
        'Joined !room-1:server-1 as @user-1:server-1',
      );
    });

    test('leaves ordinary lines alone', () {
      const line = '[voice] join: token took 120 ms (at 340 ms)';
      expect(AppLog.redact(line), line);
    });
  });

  test('the kept log is cleaned', () {
    AppLog.clear();
    AppLog.add('Could not send message to !room:example.org: Bearer abc');
    expect(
      AppLog.text,
      endsWith('Could not send message to !room-1:server-1: Bearer <redacted>'),
    );
    AppLog.clear();
  });

  test('the log keeps only the newest lines', () {
    AppLog.clear();
    for (var i = 0; i < AppLog.maxLines + 5; i++) {
      AppLog.add('line $i');
    }
    final lines = AppLog.text.split('\n');
    expect(lines, hasLength(AppLog.maxLines));
    expect(lines.first, endsWith('line 5'));
    AppLog.clear();
  });

  test('the issue link carries title and body, never too long', () {
    final body = issueBody(description: 'It broke.', logSaved: true);
    expect(body, contains('It broke.'));
    expect(body, contains('Hardline '));
    expect(body, contains('Attach the saved log'));

    final uri = issueUri(title: 'Crash', body: body);
    expect(uri.path, endsWith('/issues/new'));
    expect(uri.queryParameters['title'], 'Crash');
    expect(uri.queryParameters['body'], body);

    final long = issueUri(title: 'x', body: 'y' * 20000);
    expect(long.queryParameters['body']!.length, lessThan(6100));
  });
}
