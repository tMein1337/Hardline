// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/accounts/active_client.dart';
import 'package:hardline/features/auth/login_screen.dart';
import 'package:hardline/features/auth/password_reset_controller.dart';
import 'package:hardline/features/auth/password_reset_screen.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A homeserver that does what Synapse does for a reset, and remembers what it
/// was sent.
class _FakeHomeserver {
  final requests = <http.Request>[];

  /// Whether the user has clicked the link yet.
  bool linkOpened = false;

  /// Set to make `.well-known` point somewhere else.
  String? delegateTo;

  late final client = MockClient((request) async {
    requests.add(request);
    final path = request.url.path;
    if (path == '/.well-known/matrix/client') {
      final target = delegateTo;
      if (target == null) return http.Response('', 404);
      return http.Response(
        jsonEncode({
          'm.homeserver': {'base_url': target},
        }),
        200,
      );
    }
    if (path.endsWith('/account/password/email/requestToken')) {
      return http.Response(jsonEncode({'sid': 'sid-1'}), 200);
    }
    if (path.endsWith('/account/password')) {
      if (!linkOpened) {
        return http.Response(
          jsonEncode({
            'errcode': 'M_UNAUTHORIZED',
            'error': 'Unable to get validated threepid',
            'flows': [
              {
                'stages': ['m.login.email.identity'],
              },
            ],
            'session': 'uia',
          }),
          401,
        );
      }
      return http.Response('{}', 200);
    }
    return http.Response(jsonEncode({'errcode': 'M_UNRECOGNIZED'}), 404);
  });

  Iterable<Map<String, dynamic>> bodiesTo(String suffix) => requests
      .where((r) => r.url.path.endsWith(suffix))
      .map((r) => jsonDecode(r.body) as Map<String, dynamic>);
}

ProviderContainer _container(_FakeHomeserver server) {
  final container = ProviderContainer(
    overrides: [
      passwordResetApiFactoryProvider.overrideWithValue(
        (homeserver) =>
            MatrixApi(homeserver: homeserver, httpClient: server.client),
      ),
    ],
  );
  // Keeps the auto-dispose controller alive between reads.
  container.listen(passwordResetControllerProvider, (_, _) {});
  return container;
}

/// Passes requests on to [inner] and notes whether it was closed.
class _ClosableClient extends http.BaseClient {
  _ClosableClient(this.inner);

  final http.Client inner;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      inner.send(request);

  @override
  void close() => closed = true;
}

void main() {
  group('PasswordResetController', () {
    test('closes the HTTP client of every attempt it is done with', () async {
      final server = _FakeHomeserver();
      final clients = <_ClosableClient>[];
      final container = ProviderContainer(
        overrides: [
          passwordResetApiFactoryProvider.overrideWithValue((homeserver) {
            final client = _ClosableClient(server.client);
            clients.add(client);
            return MatrixApi(homeserver: homeserver, httpClient: client);
          }),
        ],
      );
      container.listen(passwordResetControllerProvider, (_, _) {});
      final controller = container.read(
        passwordResetControllerProvider.notifier,
      );

      Future<void> send() => controller.sendEmail(
        homeserver: 'matrix.example',
        email: 'alice@example.org',
      );

      await send();
      expect(clients.single.closed, isFalse);
      controller.startOver();
      expect(clients.single.closed, isTrue);

      await send();
      container.dispose();
      expect(clients, hasLength(2));
      expect(clients.last.closed, isTrue);
    });

    test(
      'mails a link, then sets the password with the email as proof',
      () async {
        final server = _FakeHomeserver();
        final container = _container(server);
        addTearDown(container.dispose);
        final controller = container.read(
          passwordResetControllerProvider.notifier,
        );

        expect(
          await controller.sendEmail(
            homeserver: 'matrix.example',
            email: ' alice@example.org ',
          ),
          isTrue,
        );
        var state = container.read(passwordResetControllerProvider);
        expect(state.step, PasswordResetStep.newPassword);
        expect(state.email, 'alice@example.org');

        final sent = server.bodiesTo('/requestToken').single;
        expect(sent['email'], 'alice@example.org');
        expect(sent['send_attempt'], 1);
        expect((sent['client_secret'] as String).length, 32);

        // Before the link is opened the homeserver refuses, and the user is
        // told why rather than shown "Unable to get validated threepid".
        expect(
          await controller.setPassword(
            password: 'new password',
            signOutEverywhere: true,
          ),
          isFalse,
        );
        state = container.read(passwordResetControllerProvider);
        expect(state.step, PasswordResetStep.newPassword);
        expect(state.error, contains('has not been opened'));

        server.linkOpened = true;
        expect(
          await controller.setPassword(
            password: 'new password',
            signOutEverywhere: false,
          ),
          isTrue,
        );
        expect(
          container.read(passwordResetControllerProvider).step,
          PasswordResetStep.done,
        );

        final change = server.bodiesTo('/account/password').last;
        expect(change['new_password'], 'new password');
        expect(change['logout_devices'], false);
        final auth = change['auth'] as Map<String, dynamic>;
        expect(auth['type'], 'm.login.email.identity');
        expect(auth['threepid_creds'], {
          'sid': 'sid-1',
          'client_secret': sent['client_secret'],
        });

        // Never anybody's access token: the request is anonymous.
        expect(
          server.requests.where((r) => r.headers.containsKey('authorization')),
          isEmpty,
        );
      },
    );

    test('a resend keeps the secret and counts the attempt up', () async {
      final server = _FakeHomeserver();
      final container = _container(server);
      addTearDown(container.dispose);
      final controller = container.read(
        passwordResetControllerProvider.notifier,
      );

      await controller.sendEmail(
        homeserver: 'matrix.example',
        email: 'alice@example.org',
      );
      await controller.resend();

      final sent = server.bodiesTo('/requestToken').toList();
      expect(sent, hasLength(2));
      expect(sent[1]['send_attempt'], 2);
      expect(sent[1]['client_secret'], sent[0]['client_secret']);
      expect(container.read(passwordResetControllerProvider).resent, isTrue);
    });

    test('follows .well-known like the login does', () async {
      final server = _FakeHomeserver()
        ..delegateTo = 'https://matrix.example.org';
      final container = _container(server);
      addTearDown(container.dispose);

      await container
          .read(passwordResetControllerProvider.notifier)
          .sendEmail(homeserver: 'example.org', email: 'alice@example.org');

      final request = server.requests.firstWhere(
        (r) => r.url.path.endsWith('/requestToken'),
      );
      expect(request.url.host, 'matrix.example.org');
    });

    test('an address without an @ is refused before any request', () async {
      final server = _FakeHomeserver();
      final container = _container(server);
      addTearDown(container.dispose);

      expect(
        await container
            .read(passwordResetControllerProvider.notifier)
            .sendEmail(homeserver: 'matrix.example', email: 'alice'),
        isFalse,
      );
      expect(server.requests, isEmpty);
      expect(container.read(passwordResetControllerProvider).error, isNotNull);
    });
  });

  group('describeResetError', () {
    test('explains a server without email resets', () {
      expect(
        describeResetError(
          MatrixException.fromJson({
            'errcode': 'M_THREEPID_DENIED',
            'error': 'x',
          }),
        ),
        contains('does not reset passwords by email'),
      );
    });
  });

  testWidgets('login screen leads to the reset with the homeserver filled in', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'last_homeserver': 'matrix.example',
    });
    final prefs = await SharedPreferences.getInstance();
    final server = _FakeHomeserver()..linkOpened = true;
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          encryptionAvailableProvider.overrideWithValue(true),
          passwordResetApiFactoryProvider.overrideWithValue(
            (homeserver) =>
                MatrixApi(homeserver: homeserver, httpClient: server.client),
          ),
        ],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: const LoginScreen(),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('login_forgot_password')));
    await tester.pumpAndSettle();
    expect(find.byType(PasswordResetScreen), findsOneWidget);
    expect(find.text('matrix.example'), findsOneWidget);

    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('reset_email')),
        matching: find.byType(TextField),
      ),
      'alice@example.org',
    );
    await tester.tap(find.byKey(const Key('reset_send')));
    await tester.pumpAndSettle();
    expect(find.textContaining('alice@example.org'), findsOneWidget);

    // Too short: caught here, no request.
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('reset_password')),
        matching: find.byType(TextField),
      ),
      'short',
    );
    await tester.tap(find.byKey(const Key('reset_continue')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reset_error')), findsOneWidget);
    expect(server.bodiesTo('/account/password'), isEmpty);

    for (final key in ['reset_password', 'reset_confirm']) {
      await tester.enterText(
        find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byType(TextField),
        ),
        'a long new password',
      );
    }
    await tester.tap(find.byKey(const Key('reset_continue')));
    await tester.pumpAndSettle();
    expect(find.text('Password changed'), findsOneWidget);
    expect(
      server.bodiesTo('/account/password').single['logout_devices'],
      isTrue,
    );

    await tester.tap(find.byKey(const Key('reset_done')));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(PasswordResetScreen), findsNothing);
  });
}
