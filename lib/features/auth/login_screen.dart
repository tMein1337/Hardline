// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/app_info.dart';
import '../../core/providers/injected_providers.dart';
import '../../theme/palettes.dart';
import '../../theme/theme_context.dart';
import '../accounts/account_actions.dart';
import '../accounts/account_registry.dart';
import '../accounts/active_client.dart';
import '../accounts/browser_session.dart';
import '../chat/backgrounds/chat_background.dart';
import '../notifications/push_routes.dart';
import '../notifications/web_push.dart';
import '../settings/widgets/hardline_mark.dart';
import '../shell/floating/floating_card.dart';
import 'browser_login.dart';
import 'login_controller.dart';
import 'login_form_state.dart';
import 'password_reset_screen.dart';
import 'register_screen.dart';
import '../shell/floating/first_start_tour.dart';
import '../../l10n/l10n.dart';

/// The sign-in card's buttons, rounder than the app's square ones, as the
/// design draws them.
final _buttonShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(9),
);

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
      MaterialPageRoute(
        settings: const RouteSettings(name: kKeepOpenRoute),
        builder: (_) => LoginScreen(pending: pending),
      ),
    );
    if (added != true) {
      forgetAddedSession(pending.storageKey);
      await actions.cancelAddAccount(pending);
    }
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
    // Signing in again on a listed account that stays keeps that choice
    // (one from before there was a choice stayed). Any other store starts
    // unticked, whatever someone before chose for it.
    if (kIsWeb && widget.pending == null) {
      final key = ref.read(activeClientProvider).storageKey;
      _stay =
          ref.read(accountRegistryProvider).byKey(key) != null &&
          staysLoggedIn(key);
    }
    // Signing in here for the first time: the tour follows. Not when this
    // screen adds a second account to a window that is already open.
    if (widget.pending == null) {
      markFirstStartTour(ref.read(prefsProvider)).ignore();
    }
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

  /// Signed in, and the account is being added to the app.
  bool _takingOver = false;

  /// Which kind of attempt is running, for where to put the spinner.
  bool _viaBrowser = false;

  /// "Stay logged in", in a browser only. Off unless ticked: a browser is as
  /// often someone else's computer as one's own (`browser_session.dart`).
  bool _stay = false;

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
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(36),
                shape: _buttonShape,
              ),
              onPressed: busy ? null : onPressed,
              child: child,
            )
          : FilledButton(
              key: key,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(36),
                shape: _buttonShape,
                backgroundColor: colors.textPrimary.withValues(alpha: 0.07),
                foregroundColor: colors.textPrimary,
              ),
              onPressed: busy ? null : onPressed,
              child: child,
            );
    }

    if (options.oauth || options.identityProviders.isEmpty) {
      return [
        button(
          const Key('login_browser'),
          options.oauth ? l10n.continueBrowser : l10n.continueSingleSign,
          _submitInBrowser,
        ),
      ];
    }
    return [
      for (final (i, provider) in options.identityProviders.indexed) ...[
        if (i > 0) const SizedBox(height: 8),
        button(
          Key('login_sso_${provider.id}'),
          l10n.continueName(provider.name),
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
    // Before the attempt: once it succeeds the account is live, and a tab
    // closed right then must already know whether it goes along.
    // Should the browser not store it, an account would count as staying
    // whatever the box says: no attempt then. A failed attempt puts back
    // what was stored: the choice belongs to a sign-in that worked.
    final stayKey = kIsWeb
        ? pending?.storageKey ?? ref.read(activeClientProvider).storageKey
        : '';
    final storedChoice = kIsWeb ? storedStayChoice(stayKey) : null;
    if (kIsWeb && !setStaysLoggedIn(stayKey, _stay)) {
      login.showError(l10n.webNoStorage);
      return;
    }

    // In no list until it is on screen: a tab closed before then takes it
    // along once it has a session (`browser_session.dart`). Noted before the
    // attempt, which hands out the session well before it returns.
    if (pending != null) noteAddedSession(pending.storageKey, pending.client);
    final ok = await signIn(login, homeserver, pending?.client);
    if (kIsWeb && !ok) restoreStayChoice(stayKey, storedChoice);

    // Before the next wait, or the form would look idle.
    if (ok && pending != null && mounted) setState(() => _takingOver = true);

    if (homeserver.isNotEmpty) {
      try {
        await prefs.setString(_lastHomeserverKey, homeserver);
      } catch (error) {
        // Only saves typing it again. The account must not wait for it.
        debugPrint('Could not remember the homeserver: $error');
      }
    }

    // A first login moves the router on its own, driven by the login-state
    // stream. An *added* account does not: the live client has not changed
    // until we say so.
    if (!ok || pending == null) return;
    // False hands the pending login back to `addAccount`, which throws it
    // away; the reason is on the account actions' error.
    var added = false;
    try {
      added = await accounts.completeAddAccount(pending);
    } finally {
      if (mounted) Navigator.of(context).pop(added);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final state = ref.watch(loginControllerProvider);
    final busy = state.busy || _takingOver;
    final encryptionAvailable = ref.watch(encryptionAvailableProvider);
    final adding = widget.pending != null;
    final options = state.options;
    // Until the server has answered, and when it cannot be reached, the form
    // looks as it always did. It loses the password fields only for a server
    // that said it takes none.
    final showPassword =
        options == null || options.password || !options.browser;
    final primaryButton = FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(36),
      shape: _buttonShape,
    );

    final card = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Center(child: HardlineMark(size: 56)),
        const SizedBox(height: 12),
        Text(
          adding ? l10n.addAccount : l10n.signInHardline,
          key: const Key('login_title'),
          textAlign: TextAlign.center,
          style: context.text.title.copyWith(
            fontSize: context.text.sized(22),
            fontWeight: FontWeight.w700,
          ),
        ),
        if (adding) ...[
          const SizedBox(height: 6),
          Text(
            l10n.signingHereDoesNot,
            textAlign: TextAlign.center,
            style: context.text.subtitle,
          ),
        ],
        const SizedBox(height: 22),

        if (state.error != null) ...[
          _ErrorBanner(message: state.error!),
          const SizedBox(height: 16),
        ],

        _Field(
          label: l10n.homeserver,
          controller: _homeserver,
          hintText: 'matrix.org',
          autofocus: true,
          enabled: !busy,
          check: state.check,
          note: _homeserverNote(state),
        ),
        if (showPassword) ...[
          const SizedBox(height: 18),
          _Field(
            label: l10n.username,
            controller: _username,
            hintText: 'alice',
            enabled: !busy,
          ),
          const SizedBox(height: 18),
          _Field(
            label: l10n.password,
            controller: _password,
            obscureText: true,
            enabled: !busy,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            labelTrailing: _LinkButton(
              key: const Key('login_forgot_password'),
              label: l10n.forgotIt,
              onPressed: busy
                  ? null
                  : () => PasswordResetScreen.open(
                      context,
                      homeserver: _homeserver.text.trim(),
                    ),
            ),
          ),
          if (kIsWeb) ...[
            const SizedBox(height: 14),
            _StayLoggedIn(
              value: _stay,
              onChanged: busy ? null : (value) => setState(() => _stay = value),
            ),
            const SizedBox(height: 18),
          ] else
            const SizedBox(height: 22),
          FilledButton(
            key: const Key('login_submit'),
            style: primaryButton,
            onPressed: busy ? null : _submit,
            child: busy && !_viaBrowser
                ? _spinner(colors.textOnAccent)
                : Text(l10n.signIn),
          ),
        ] else
          const SizedBox(height: 22),

        if (state.waitingForBrowser) ...[
          const SizedBox(height: 16),
          _BrowserWait(
            onCancel: ref
                .read(loginControllerProvider.notifier)
                .cancelBrowserSignIn,
          ),
        ] else if (options != null && options.browser) ...[
          if (showPassword) const SizedBox(height: 10),
          ..._browserButtons(options, busy, primary: !showPassword),
        ],

        // Not offered while adding an account to an app already signed
        // in: that flow is "sign this second account in", and registering
        // a brand new one from inside it is a different errand that would
        // land somewhere the caller is not expecting.
        if (!adding) ...[
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                l10n.noAccount,
                style: context.text.subtitle.copyWith(color: colors.textFaint),
              ),
              const SizedBox(width: 6),
              _LinkButton(
                key: const Key('login_create_account'),
                label: l10n.createOne,
                bold: true,
                onPressed: busy
                    ? null
                    // A next-gen-auth server registers on its own pages; the
                    // in-app form would only find its /register switched off.
                    : options != null && options.oauthRegistration
                    ? () => _submitInBrowser(register: true)
                    : () => RegisterScreen.open(context),
              ),
            ],
          ),
        ],

        if (adding) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: busy ? null : () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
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
                  l10n.encryptionUnavailableBuildEncrypted,
                  style: context.text.subtitle.copyWith(color: colors.warning),
                ),
              ),
            ],
          ),
        ],
      ],
    );

    final light = colors.hasDarkText;
    return PopScope(
      // Going back would delete the account that is just coming.
      canPop: !_takingOver,
      child: Scaffold(
        backgroundColor: light
            ? colors.timelineBackground.withValues(alpha: 1)
            : ChatBackdropColors.auroraBase,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // The same aurora a chat can have behind it, so the first thing
            // the app shows is the look it has once signed in.
            ChatBackdropView(
              background: const ChatBackground(),
              base: colors.timelineBackground,
              light: colors.hasDarkText,
            ),
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 32, 16, 56),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      UnsavedInput(
                        unsaved: () =>
                            _username.text.isNotEmpty ||
                            _password.text.isNotEmpty,
                        child: const SizedBox.shrink(),
                      ),
                      if (!adding &&
                          ref.watch(pushNeedsHomeScreenProvider)) ...[
                        const _HomeScreenHint(),
                        const SizedBox(height: 12),
                      ],
                      FloatingCard(
                        key: const Key('login_card'),
                        radius: 22,
                        padding: const EdgeInsets.all(32),
                        child: card,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 20,
              child: Text(
                'Hardline $kAppVersion · Matrix',
                textAlign: TextAlign.center,
                style: context.text.subtitle.copyWith(
                  fontSize: context.text.sized(12),
                  color: light
                      ? colors.textMuted
                      : Colors.white.withValues(alpha: 0.55),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The line under the homeserver field: whether it was found, and what it
  /// takes. Null while nothing is typed.
  String? _homeserverNote(LoginFormState state) {
    final options = state.options;
    return switch (state.check) {
      HomeserverCheck.none => null,
      HomeserverCheck.checking => l10n.homeserverChecking,
      HomeserverCheck.unreachable => l10n.homeserverUnreachable,
      HomeserverCheck.found when options == null => null,
      HomeserverCheck.found when options!.password && options.browser =>
        l10n.homeserverFoundBoth,
      HomeserverCheck.found when options!.browser =>
        l10n.homeserverFoundBrowser,
      HomeserverCheck.found => l10n.homeserverFoundPassword,
    };
  }
}

/// In a browser on an iPhone or iPad: only the web app on the Home Screen can
/// notify, and it keeps its own data, so signing in here would have to be
/// done again there.
class _HomeScreenHint extends StatelessWidget {
  const _HomeScreenHint();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget step(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          Icon(icon, size: 20, color: colors.textHeader),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: context.text.messageBody)),
        ],
      ),
    );
    return FloatingCard(
      key: const Key('login_home_screen_hint'),
      radius: 22,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.homeScreenFirst,
            style: context.text.messageBody.copyWith(
              fontWeight: FontWeight.w600,
              color: colors.textHeader,
            ),
          ),
          const SizedBox(height: 2),
          Text(l10n.homeScreenWhy, style: context.text.subtitle),
          step(Icons.ios_share, l10n.homeScreenShare),
          step(Icons.add_box_outlined, l10n.homeScreenAdd),
        ],
      ),
    );
  }
}

/// A labelled input on the sign-in card: the label above, with room on its
/// right for a link, and for the homeserver a status dot inside the field and
/// a note below it.
class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.controller,
    this.hintText,
    this.obscureText = false,
    this.autofocus = false,
    this.enabled = true,
    this.textInputAction = TextInputAction.next,
    this.onSubmitted,
    this.labelTrailing,
    this.check,
    this.note,
  });

  final String label;
  final TextEditingController controller;
  final String? hintText;
  final bool obscureText;
  final bool autofocus;
  final bool enabled;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onSubmitted;
  final Widget? labelTrailing;

  /// Set for the homeserver field only.
  final HomeserverCheck? check;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final unreachable = check == HomeserverCheck.unreachable;
    final dot = switch (check) {
      null || HomeserverCheck.none => null,
      HomeserverCheck.checking => colors.textFaint,
      HomeserverCheck.found => colors.success,
      HomeserverCheck.unreachable => colors.danger,
    };
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: color, width: width),
        );

    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text(
                  label,
                  style: context.text.subtitle.copyWith(
                    fontSize: context.text.sized(12.5),
                    fontWeight: FontWeight.w600,
                    color: colors.textMuted,
                  ),
                ),
              ),
              if (labelTrailing != null)
                // After the field, not before it as reading order would have
                // it: Enter in the username field moves on to the password.
                FocusTraversalOrder(
                  order: const NumericFocusOrder(2),
                  child: labelTrailing!,
                ),
            ],
          ),
          const SizedBox(height: 6),
          FocusTraversalOrder(
            order: const NumericFocusOrder(1),
            child: TextField(
              controller: controller,
              obscureText: obscureText,
              autofocus: autofocus,
              enabled: enabled,
              style: context.text.inputText,
              textInputAction: textInputAction,
              onSubmitted: onSubmitted,
              decoration: InputDecoration(
                hintText: hintText,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                border: border(colors.inputBorder),
                enabledBorder: border(
                  unreachable
                      ? colors.danger.withValues(alpha: 0.7)
                      : colors.inputBorder,
                ),
                focusedBorder: border(
                  unreachable ? colors.danger : colors.inputBorderFocused,
                  1.5,
                ),
                disabledBorder: border(
                  colors.inputBorder.withValues(alpha: 0.5),
                ),
                suffixIcon: dot == null
                    ? null
                    : Center(
                        widthFactor: 1,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: Container(
                            key: const Key('login_homeserver_dot'),
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: dot,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ),
          if (note != null) ...[
            const SizedBox(height: 6),
            Text(
              note!,
              key: const Key('login_homeserver_note'),
              style: context.text.subtitle.copyWith(
                fontSize: context.text.sized(12),
                color: unreachable ? colors.danger : colors.textFaint,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A quiet text link, brightening on hover and keyboard focus: "Forgot it?",
/// "Create one". A [TextButton] underneath, so Tab reaches it and Enter or
/// Space press it.
class _LinkButton extends StatelessWidget {
  const _LinkButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.bold = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return TextButton(
      onPressed: onPressed,
      style: ButtonStyle(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 2, vertical: 1),
        ),
        minimumSize: const WidgetStatePropertyAll(Size.zero),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        ),
        side: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? BorderSide(color: colors.inputBorderFocused)
              : BorderSide.none,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? colors.textFaint
              : states.contains(WidgetState.hovered) ||
                    states.contains(WidgetState.focused)
              ? colors.textPrimary
              : colors.textMuted,
        ),
        textStyle: WidgetStatePropertyAll(
          context.text.subtitle.copyWith(
            fontSize: context.text.sized(12.5),
            fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
      child: Text(label),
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
                l10n.finishSigningPageOpened,
                style: context.text.subtitle,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          key: const Key('login_browser_cancel'),
          onPressed: onCancel,
          child: Text(l10n.stopWaiting),
        ),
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

/// The box under the password: whether this browser keeps the account once
/// the tab is closed.
class _StayLoggedIn extends StatelessWidget {
  const _StayLoggedIn({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final onChanged = this.onChanged;
    return Semantics(
      checked: value,
      enabled: onChanged != null,
      label: l10n.stayLoggedIn,
      onTap: onChanged == null ? null : () => onChanged(!value),
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onChanged == null ? null : () => onChanged(!value),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: Checkbox(
                key: const Key('login_stay_logged_in'),
                value: value,
                onChanged: onChanged == null
                    ? null
                    : (checked) => onChanged(checked ?? false),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                // Neutral, like the app's switches: ticking it is a choice,
                // not the way forward.
                activeColor: colors.switchOn,
                checkColor: colors.switchThumb,
                side: BorderSide(
                  color: colors.textHeader.withValues(alpha: 0.4),
                  width: 1.5,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.stayLoggedIn,
                    style: context.text.messageBody.copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
                  Text(
                    l10n.onlyOnYourOwnDevice,
                    style: context.text.subtitle.copyWith(
                      fontSize: context.text.sized(12),
                      color: colors.textFaint,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
