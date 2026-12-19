// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/accounts/active_client.dart';
import 'package:hardline/features/auth/browser_login.dart';
import 'package:hardline/features/auth/login_controller.dart';
import 'package:hardline/features/auth/login_form_state.dart';
import 'package:hardline/features/auth/login_screen.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

/// A `signIn` whose completion this test controls.
///
/// The real one cannot be used here — it needs a homeserver — but the timing it
/// has is the whole point of the test, so the fake reproduces it exactly:
/// `state` goes busy immediately, and the future settles only when the test
/// says so, which stands in for `Client.init()` finishing its first sync long
/// after it emitted `LoginState.loggedIn`.
class _SlowLoginController extends LoginController {
  _SlowLoginController(this.result);

  final Future<bool> result;

  @override
  LoginFormState build() => const LoginFormState();

  @override
  Future<bool> signIn({
    required String homeserver,
    required String username,
    required String password,
    Client? target,
  }) {
    state = const LoginFormState(busy: true);
    return result;
  }
}

void main() {
  final theme = buildThemeData(AppPalettes.dark, AppMetrics.standard);

  // The router replaces this screen with the shell the moment the SDK emits
  // `loggedIn`, which `Client.init()` does *before* `login()` returns — it
  // still has a first sync to wait for. So `_submit` reliably resumes on a
  // widget that is already unmounted, and every `ref` it touches after the
  // await throws "the widget is about to or has been unmounted". Nothing
  // awaits `_submit`, so that arrives as an unhandled exception on the first
  // launch of a fresh install, which is where this was found.
  testWidgets('completing a sign-in after the screen is gone does not throw', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();

    final signedIn = Completer<bool>();
    final showLogin = ValueNotifier<bool>(true);
    addTearDown(showLogin.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          encryptionAvailableProvider.overrideWithValue(true),
          loginControllerProvider.overrideWith(
            () => _SlowLoginController(signedIn.future),
          ),
        ],
        child: MaterialApp(
          theme: theme,
          home: ValueListenableBuilder<bool>(
            valueListenable: showLogin,
            builder: (_, visible, _) => visible
                ? const LoginScreen()
                : const Scaffold(body: Text('shell')),
          ),
        ),
      ),
    );

    // Non-empty, because remembering the homeserver is what reaches for
    // preferences after the await.
    await tester.enterText(find.byType(TextField).first, 'matrix.example');
    await tester.tap(find.byKey(const Key('login_submit')));
    await tester.pump();

    // What the router does while the login request is still in flight.
    showLogin.value = false;
    await tester.pump();
    expect(find.text('shell'), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);

    signedIn.complete(true);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(prefs.getString('last_homeserver'), 'matrix.example');
  });

  group('the form follows what the homeserver offers', () {
    Future<void> pumpWith(WidgetTester tester, LoginOptions options) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'last_homeserver': 'matrix.example',
      });
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            prefsProvider.overrideWithValue(prefs),
            encryptionAvailableProvider.overrideWithValue(true),
            loginOptionsLoaderProvider.overrideWithValue((_) async => options),
          ],
          child: MaterialApp(theme: theme, home: const LoginScreen()),
        ),
      );
      // The remembered server is asked about on the first timer tick.
      await tester.pumpAndSettle();
    }

    testWidgets('a next-gen-auth server gets a browser button only', (
      tester,
    ) async {
      await pumpWith(
        tester,
        const LoginOptions(
          password: false,
          sso: true,
          oauth: true,
          oauthRegistration: true,
        ),
      );

      expect(find.byType(TextField), findsOneWidget); // homeserver only
      expect(find.byKey(const Key('login_submit')), findsNothing);
      expect(find.text('Continue in browser'), findsOneWidget);
    });

    testWidgets('a password and SSO server gets both, one per provider', (
      tester,
    ) async {
      await pumpWith(
        tester,
        const LoginOptions(
          password: true,
          sso: true,
          oauth: false,
          identityProviders: [
            IdentityProvider(id: 'oidc-github', name: 'GitHub'),
            IdentityProvider(id: 'oidc-gitlab', name: 'GitLab'),
          ],
        ),
      );

      expect(find.byType(TextField), findsNWidgets(3));
      expect(find.byKey(const Key('login_submit')), findsOneWidget);
      expect(
        find.text('Found. Password and single sign-on both work here.'),
        findsOneWidget,
      );
      expect(find.text('Continue with GitHub'), findsOneWidget);
      expect(find.text('Continue with GitLab'), findsOneWidget);
    });

    testWidgets('a server that cannot be reached says so under the field', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'last_homeserver': 'nowhere.example',
      });
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            prefsProvider.overrideWithValue(prefs),
            encryptionAvailableProvider.overrideWithValue(true),
            loginOptionsLoaderProvider.overrideWithValue(
              (_) async => throw const SocketException('no route'),
            ),
          ],
          child: MaterialApp(theme: theme, home: const LoginScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Could not reach that homeserver. Check the address.'),
        findsOneWidget,
      );
      // Still a password form, so a real attempt can name the problem.
      expect(find.byKey(const Key('login_submit')), findsOneWidget);
    });
  });

  testWidgets('the card reads Sign in to Hardline, not Welcome back', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          encryptionAvailableProvider.overrideWithValue(true),
        ],
        child: MaterialApp(theme: theme, home: const LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Sign in to Hardline'), findsOneWidget);
    expect(find.text('Welcome back!'), findsNothing);
    expect(find.byKey(const Key('login_homeserver_note')), findsNothing);
    expect(find.text('No account?'), findsOneWidget);
    expect(find.text('Create one'), findsOneWidget);
  });
  test('a failed sign-in keeps the note under the homeserver field', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        clientProvider.overrideWithValue(
          FakeMatrixClient(
            httpClient: MockClient(
              (_) async => http.Response('{"errcode":"M_UNKNOWN"}', 500),
            ),
          ),
        ),
        loginOptionsLoaderProvider.overrideWithValue(
          (_) async =>
              const LoginOptions(password: true, sso: false, oauth: false),
        ),
      ],
    );
    addTearDown(container.dispose);
    final login = container.read(loginControllerProvider.notifier);

    await login.discover('matrix.example');
    expect(
      container.read(loginControllerProvider).check,
      HomeserverCheck.found,
    );

    // Every request to the homeserver fails, so the sign-in does too.
    final ok = await login.signIn(
      homeserver: 'matrix.example',
      username: 'alice',
      password: 'wrong',
    );
    expect(ok, isFalse);
    final state = container.read(loginControllerProvider);
    expect(state.error, isNotNull);
    expect(state.check, HomeserverCheck.found);
  });

  testWidgets('Forgot it? and Create one are buttons the keyboard reaches', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          encryptionAvailableProvider.overrideWithValue(true),
        ],
        child: MaterialApp(theme: theme, home: const LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Tab through the whole card and note which links took focus.
    final reached = <String>{};
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus?.context;
      for (final key in ['login_forgot_password', 'login_create_account']) {
        final button = find.byKey(Key(key));
        if (focused != null &&
            find
                .descendant(of: button, matching: find.byWidget(focused.widget))
                .evaluate()
                .isNotEmpty) {
          reached.add(key);
        }
      }
    }
    expect(reached, {'login_forgot_password', 'login_create_account'});
  });
}
