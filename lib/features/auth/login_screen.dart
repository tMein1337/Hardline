// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/providers/injected_providers.dart';
import '../../theme/theme_context.dart';
import '../accounts/account_actions.dart';
import '../accounts/active_client.dart';
import 'browser_login.dart';
import 'login_controller.dart';
import 'password_reset_screen.dart';
import 'register_screen.dart';
import 'widgets/login_card.dart';
import 'widgets/login_text_field.dart';

/// Remembered so signing back in after a logout does not mean retyping the
/// server every time.
const _lastHomeserverKey = 'last_homeserver';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.pending});

  /// Set when this screen is adding a *second* account rather than signing in.
  ///
  /// The difference is which client the credentials go to: an added account
  /// authenticates into a database of its own, built before the login, so that
  /// the account being left keeps its session intact.
  final PendingLogin? pending;

  /// Pushes the add-account flow, tearing the throwaway session down again if
  /// the user backs out.
  static Future<void> addAccount(BuildContext context, WidgetRef ref) async {
    final actions = ref.read(accountActionsProvider.notifier);
    final pending = await actions.beginAddAccount();
    if (!context.mounted) {
      await actions.cancelAddAccount(pending);
      return;
    }

    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => LoginScreen(pending: pending)),
    );
    if (added != true) await actions.cancelAddAccount(pending);
  }

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  late final TextEditingController _homeserver;
  final _username = TextEditingController();
  final _password = TextEditingController();

  @override
  void initState() {
    super.initState();
    _homeserver = TextEditingController(
      text: ref.read(prefsProvider).getString(_lastHomeserverKey) ?? '',
    );
    _homeserver.addListener(_homeserverChanged);
    // A remembered server is asked about straight away. Through the timer
    // anyway, because changing a provider from initState is not allowed.
    _discovered = _homeserver.text.trim();
    _scheduleDiscovery(Duration.zero);
  }

  @override
  void dispose() {
    _discoverTimer?.cancel();
    _homeserver.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  /// Waits for typing to pause before asking the homeserver what it offers.
  Timer? _discoverTimer;
  String? _discovered;

  void _homeserverChanged() {
    // The listener fires on cursor moves as well.
    final homeserver = _homeserver.text.trim();
    if (homeserver == _discovered) return;
    _discovered = homeserver;
    _scheduleDiscovery(const Duration(milliseconds: 600));
  }

  void _scheduleDiscovery(Duration delay) {
    _discoverTimer?.cancel();
    _discoverTimer = Timer(delay, () {
      ref.read(loginControllerProvider.notifier).discover(_discovered!);
    });
  }

  /// Which kind of attempt is running, for where to put the spinner.
  bool _viaBrowser = false;

  Future<void> _submit() {
    setState(() => _viaBrowser = false);
    return _attempt(
      (login, homeserver, target) => login.signIn(
        homeserver: homeserver,
        username: _username.text,
        password: _password.text,
        target: target,
      ),
    );
  }

  Future<void> _submitInBrowser({
    String? identityProvider,
    bool register = false,
  }) {
    setState(() => _viaBrowser = true);
    return _attempt(
      (login, homeserver, target) => login.signInWithBrowser(
        homeserver: homeserver,
        identityProvider: identityProvider,
        register: register,
        target: target,
      ),
    );
  }

  Widget _spinner(Color color) => SizedBox(
    width: 20,
    height: 20,
    child: CircularProgressIndicator(strokeWidth: 2.5, color: color),
  );

  /// One button for next-gen auth, which picks the provider on its own page;
  /// for SSO one per provider the server named, or a single one if it named
  /// none. [primary] when there is no password form above them.
  List<Widget> _browserButtons(
    LoginOptions options,
    bool busy, {
    required bool primary,
  }) {
    final colors = context.colors;
    Widget button(Key key, String label, VoidCallback onPressed) {
      final child = busy && _viaBrowser
          ? _spinner(primary ? colors.textOnAccent : colors.textPrimary)
          : Text(label);
      return primary
          ? FilledButton(
              key: key,
              onPressed: busy ? null : onPressed,
              child: child,
            )
          : OutlinedButton(
              key: key,
              onPressed: busy ? null : onPressed,
              child: child,
            );
    }

    if (options.oauth || options.identityProviders.isEmpty) {
      return [
        button(
          const Key('login_browser'),
          options.oauth
              ? 'Continue in browser'
              : 'Continue with single sign-on',
          _submitInBrowser,
        ),
      ];
    }
    return [
      for (final (i, provider) in options.identityProviders.indexed) ...[
        if (i > 0) const SizedBox(height: 8),
        button(
          Key('login_sso_${provider.id}'),
          'Continue with ${provider.name}',
          () => _submitInBrowser(identityProvider: provider.id),
        ),
      ],
    ];
  }

  Future<void> _attempt(
    Future<bool> Function(
      LoginController login,
      String homeserver,
      Client? target,
    )
    signIn,
  ) async {
    final pending = widget.pending;
    final homeserver = _homeserver.text.trim();

    // Every provider this method needs is read *before* the first await, and
    // held rather than re-read afterwards, because this screen is normally gone
    // by the time the await returns.
    //
    // The SDK's `login()` calls `Client.init()` internally, and `init()` emits
    // `LoginState.loggedIn` and *then* waits for the first sync — a whole
    // network round trip later. The router acts on `loggedIn` at the next
    // frame, so `LoginScreen` has already been replaced by the shell while
    // `signIn` is still awaiting. A `ref` read at that point throws the
    // "widget is about to or has been unmounted" StateError, and nothing
    // awaits `_submit`, so it surfaces as an unhandled exception on the first
    // launch of a fresh install. All three of these are app-lifetime
    // providers, so a captured reference stays valid.
    final login = ref.read(loginControllerProvider.notifier);
    final prefs = ref.read(prefsProvider);
    final accounts = ref.read(accountActionsProvider.notifier);

    final ok = await signIn(login, homeserver, pending?.client);

    if (homeserver.isNotEmpty) {
      await prefs.setString(_lastHomeserverKey, homeserver);
    }

    // A first login moves the router on its own, driven by the login-state
    // stream. An *added* account does not: the live client has not changed
    // until we say so.
    if (!ok || pending == null) return;
    await accounts.completeAddAccount(pending);
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final state = ref.watch(loginControllerProvider);
    final encryptionAvailable = ref.watch(encryptionAvailableProvider);
    final adding = widget.pending != null;
    final options = state.options;
    // Until the server has answered, and when it cannot be reached, the form
    // looks as it always did. It loses the password fields only for a server
    // that said it takes none.
    final showPassword =
        options == null || options.password || !options.browser;

    return Scaffold(
      backgroundColor: colors.timelineBackground,
      body: LoginCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              adding ? 'Add an account' : 'Welcome back!',
              textAlign: TextAlign.center,
              style: context.text.title.copyWith(
                fontSize: context.text.sized(24),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              adding
                  ? 'Signing in here does not sign you out of the account you '
                        'are using now.'
                  : "We're so excited to see you again",
              textAlign: TextAlign.center,
              style: context.text.subtitle,
            ),
            const SizedBox(height: 24),

            if (state.error != null) ...[
              _ErrorBanner(message: state.error!),
              const SizedBox(height: 16),
            ],

            LoginTextField(
              label: 'Homeserver',
              controller: _homeserver,
              hintText: 'matrix.org',
              autofocus: true,
              enabled: !state.busy,
            ),
            if (showPassword) ...[
              const SizedBox(height: 20),
              LoginTextField(
                label: 'Username',
                controller: _username,
                hintText: 'alice',
                enabled: !state.busy,
              ),
              const SizedBox(height: 20),
              LoginTextField(
                label: 'Password',
                controller: _password,
                obscureText: true,
                enabled: !state.busy,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: const Key('login_forgot_password'),
                  onPressed: state.busy
                      ? null
                      : () => PasswordResetScreen.open(
                          context,
                          homeserver: _homeserver.text.trim(),
                        ),
                  child: const Text('Forgot password?'),
                ),
              ),
              const SizedBox(height: 8),

              FilledButton(
                key: const Key('login_submit'),
                onPressed: state.busy ? null : _submit,
                child: state.busy && !_viaBrowser
                    ? _spinner(colors.textOnAccent)
                    : const Text('Log In'),
              ),
            ] else
              const SizedBox(height: 24),

            if (state.waitingForBrowser) ...[
              const SizedBox(height: 16),
              _BrowserWait(
                onCancel: ref
                    .read(loginControllerProvider.notifier)
                    .cancelBrowserSignIn,
              ),
            ] else if (options != null && options.browser) ...[
              if (showPassword) ...[
                const SizedBox(height: 16),
                const _OrDivider(),
                const SizedBox(height: 16),
              ],
              ..._browserButtons(options, state.busy, primary: !showPassword),
            ],

            // Not offered while adding an account to an app already signed
            // in: that flow is "sign this second account in", and registering
            // a brand new one from inside it is a different errand that would
            // land somewhere the caller is not expecting.
            if (!adding) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: state.busy
                    ? null
                    // A next-gen-auth server registers on its own pages; the
                    // in-app form would only find its /register switched off.
                    : options != null && options.oauthRegistration
                    ? () => _submitInBrowser(register: true)
                    : () => RegisterScreen.open(context),
                child: const Text('Create an account'),
              ),
            ],

            if (adding) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: state.busy
                    ? null
                    : () => Navigator.of(context).pop(false),
                child: Text(
                  'Cancel',
                  style: TextStyle(color: colors.textMuted),
                ),
              ),
            ],

            if (!encryptionAvailable) ...[
              const SizedBox(height: 20),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.lock_open, size: 16, color: colors.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Encryption is unavailable in this build. Encrypted '
                      'rooms will not be readable.',
                      style: context.text.subtitle.copyWith(
                        color: colors.warning,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shown while the login page is open in the browser.
class _BrowserWait extends StatelessWidget {
  const _BrowserWait({required this.onCancel});

  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: colors.accent,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Finish signing in on the page that opened in your browser. '
                'This window continues on its own once you are done.',
                style: context.text.subtitle,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          key: const Key('login_browser_cancel'),
          onPressed: onCancel,
          child: const Text('Stop waiting'),
        ),
      ],
    );
  }
}

class _OrDivider extends StatelessWidget {
  const _OrDivider();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final line = Expanded(child: Divider(color: colors.divider, height: 1));

    return Row(
      children: [
        line,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text('or', style: context.text.subtitle),
        ),
        line,
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Container(
      decoration: BoxDecoration(
        color: colors.danger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(context.metrics.rowRadius),
        border: Border.all(color: colors.danger.withValues(alpha: 0.5)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, size: 18, color: colors.danger),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: context.text.subtitle.copyWith(color: colors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}
