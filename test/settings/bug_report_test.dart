// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/util/app_log.dart';
import 'package:hardline/features/phone/phone_layout.dart';
import 'package:hardline/features/settings/bug_report/bug_report_dialog.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';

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

  test('a long log is copied from its newest whole line on', () {
    expect(logForClipboard('sys', 'a\nb'), '```\nsys\n\na\nb\n```\n');

    final log = [for (var i = 0; i < 3000; i++) 'line $i ${'x' * 80}'];
    final copied = logForClipboard('sys', log.join('\n'));
    expect(copied.length, lessThan(51000));
    expect(copied, startsWith('```\nsys\n\n(older lines left out)\nline '));
    expect(copied, endsWith('${log.last}\n```\n'));
  });

  test('backticks in the log do not end its code block', () {
    final copied = logForClipboard('sys', 'a\n````\nb');
    expect(copied, startsWith('`````\nsys'));
    expect(copied, endsWith('b\n`````\n'));
  });

  group('the dialog', () {
    Future<void> open(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showBugReport(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('copying the log says so in its row', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await open(tester, const Size(1200, 900));
      expect(
        find.text('May contain server addresses. Read it first.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('bug_report_copy_log')));
      await tester.pumpAndSettle();
      expect(copied, contains('Hardline '));
      expect(find.text('Copied. Paste it on GitHub.'), findsOneWidget);
      expect(
        find.text('May contain server addresses. Read it first.'),
        findsNothing,
      );
    });

    testWidgets('fits a narrow chat window', (tester) async {
      await open(tester, const Size(360, 640));
      expect(tester.takeException(), isNull);
      final hint = tester.getRect(
        find.text('May contain server addresses. Read it first.'),
      );
      final copy = tester.getRect(find.byKey(const Key('bug_report_copy_log')));
      expect(copy.top, greaterThan(hint.bottom));
    });

    testWidgets('only the last thing copied is spoken of', (tester) async {
      // No url_launcher plugin runs in a test, so no browser opens.
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (_) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await open(tester, const Size(1200, 900));
      final log = find.text('Copied. Paste it on GitHub.');
      final link = find.text('Could not open a browser. The link is copied.');

      await tester.tap(find.byKey(const Key('bug_report_copy_log')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bug_report_open_issue')));
      // The engine's answer that nobody handles the call is a real one.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(log, findsNothing);
      expect(link, findsOneWidget);

      await tester.tap(find.byKey(const Key('bug_report_copy_log')));
      await tester.pumpAndSettle();
      expect(log, findsOneWidget);
      expect(link, findsNothing);
    });

    testWidgets('fits a narrow phone', (tester) async {
      debugPhoneLayoutEverywhere = true;
      addTearDown(() => debugPhoneLayoutEverywhere = false);
      await open(tester, const Size(320, 640));
      expect(tester.takeException(), isNull);
      final button = find.byKey(const Key('bug_report_open_issue'));
      await tester.ensureVisible(button);
      expect(tester.getRect(button).right, lessThanOrEqualTo(304));
    });
  });
}
