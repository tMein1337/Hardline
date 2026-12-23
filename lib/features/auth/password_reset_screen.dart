// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme/theme_context.dart';
import 'password_reset_controller.dart';
import 'registration_flow.dart' show validatePassword;
import 'widgets/login_card.dart';
import 'widgets/login_text_field.dart';
import '../../l10n/l10n.dart';
import '../notifications/push_routes.dart';

/// "Forgot password?": a new password through the email on the account.
///
/// Three steps on one card, because each needs only the one before it: the
/// address, then (after the link has been opened) the new password, then a
/// way back to the login form.
class PasswordResetScreen extends ConsumerStatefulWidget {
  const PasswordResetScreen({super.key, this.homeserver = ''});

  /// Whatever the login form had, so it need not be typed twice.
  final String homeserver;

  static Future<void> open(BuildContext context, {String homeserver = ''}) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: kKeepOpenRoute),
          builder: (_) => PasswordResetScreen(homeserver: homeserver),
        ),
      );

  @override
  ConsumerState<PasswordResetScreen> createState() =>
      _PasswordResetScreenState();
}

class _PasswordResetScreenState extends ConsumerState<PasswordResetScreen> {
  late final TextEditingController _homeserver;
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  /// The spec's default: a reset because somebody else may know the old
  /// password is exactly when the other sessions should go.
  bool _signOutEverywhere = true;

  String? _localError;

  @override
  void initState() {
    super.initState();
    _homeserver = TextEditingController(text: widget.homeserver);
  }

  @override
  void dispose() {
    _homeserver.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _sendEmail() async {
    setState(() => _localError = null);
    await ref
        .read(passwordResetControllerProvider.notifier)
        .sendEmail(homeserver: _homeserver.text, email: _email.text);
  }

  Future<void> _setPassword() async {
    final problem = validatePassword(_password.text, _confirm.text);
    setState(() => _localError = problem);
    if (problem != null) return;
    await ref
        .read(passwordResetControllerProvider.notifier)
        .setPassword(
          password: _password.text,
          signOutEverywhere: _signOutEverywhere,
        );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(passwordResetControllerProvider);
    final colors = context.colors;

    final error = _localError ?? state.error;

    return Scaffold(
      backgroundColor: colors.timelineBackground,
      body: LoginCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              state.step == PasswordResetStep.done
                  ? l10n.passwordChanged
                  : l10n.resetPassword,
              textAlign: TextAlign.center,
              style: context.text.title.copyWith(
                fontSize: context.text.sized(24),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _intro(state),
              textAlign: TextAlign.center,
              style: context.text.subtitle,
            ),
            const SizedBox(height: 24),

            if (error != null) ...[
              Text(
                error,
                key: const Key('reset_error'),
                style: context.text.subtitle.copyWith(color: colors.danger),
              ),
              const SizedBox(height: 16),
            ],

            ...switch (state.step) {
              PasswordResetStep.email => _emailStep(state),
              PasswordResetStep.newPassword => _passwordStep(state),
              PasswordResetStep.done => _doneStep(),
            },
          ],
        ),
      ),
    );
  }

  String _intro(PasswordResetState state) => switch (state.step) {
    PasswordResetStep.email => l10n.homeserverSendsLinkEmail,
    PasswordResetStep.newPassword => l10n.weAskedHomeserverSend(
      state.email ?? '',
    ),
    PasswordResetStep.done => l10n.signNewPassword,
  };

  List<Widget> _emailStep(PasswordResetState state) => [
    LoginTextField(
      label: l10n.homeserver,
      controller: _homeserver,
      hintText: 'matrix.org',
      enabled: !state.busy,
    ),
    const SizedBox(height: 20),
    LoginTextField(
      key: const Key('reset_email'),
      label: l10n.email,
      controller: _email,
      hintText: 'alice@example.org',
      autofocus: true,
      enabled: !state.busy,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _sendEmail(),
    ),
    const SizedBox(height: 24),
    _PrimaryButton(
      key: const Key('reset_send'),
      label: l10n.sendEmail,
      busy: state.busy,
      onPressed: _sendEmail,
    ),
    const SizedBox(height: 8),
    _backButton(state.busy),
  ];

  List<Widget> _passwordStep(PasswordResetState state) {
    final colors = context.colors;
    return [
      LoginTextField(
        key: const Key('reset_password'),
        label: l10n.newPassword,
        controller: _password,
        obscureText: true,
        autofocus: true,
        enabled: !state.busy,
      ),
      const SizedBox(height: 20),
      LoginTextField(
        key: const Key('reset_confirm'),
        label: l10n.newPasswordAgain,
        controller: _confirm,
        obscureText: true,
        enabled: !state.busy,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _setPassword(),
      ),
      const SizedBox(height: 12),
      // A plain row, not a CheckboxListTile: the card paints its own
      // background, and a ListTile's ink would vanish under it.
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            key: const Key('reset_sign_out'),
            value: _signOutEverywhere,
            onChanged: state.busy
                ? null
                : (value) =>
                      setState(() => _signOutEverywhere = value ?? false),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.signOutAllDevices, style: context.text.messageBody),
                  const SizedBox(height: 4),
                  Text(
                    l10n.recommendedIfSomeoneElse,
                    style: context.text.subtitle.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      _PrimaryButton(
        key: const Key('reset_continue'),
        label: l10n.continueLabel,
        busy: state.busy,
        onPressed: _setPassword,
      ),
      const SizedBox(height: 8),
      Wrap(
        alignment: WrapAlignment.center,
        children: [
          TextButton(
            key: const Key('reset_resend'),
            onPressed: state.busy
                ? null
                : () => ref
                      .read(passwordResetControllerProvider.notifier)
                      .resend(),
            child: Text(state.resent ? l10n.sentAgain : l10n.sendAgain),
          ),
          TextButton(
            onPressed: state.busy
                ? null
                : () {
                    setState(() => _localError = null);
                    ref
                        .read(passwordResetControllerProvider.notifier)
                        .startOver();
                  },
            child: Text(l10n.useDifferentEmail),
          ),
        ],
      ),
    ];
  }

  List<Widget> _doneStep() => [
    FilledButton(
      key: const Key('reset_done'),
      onPressed: () => Navigator.of(context).pop(),
      child: Text(l10n.backSign),
    ),
  ];

  Widget _backButton(bool busy) => TextButton(
    onPressed: busy ? null : () => Navigator.of(context).pop(),
    child: Text(
      l10n.backSign,
      style: TextStyle(color: context.colors.textMuted),
    ),
  );
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    super.key,
    required this.label,
    required this.busy,
    required this.onPressed,
  });

  final String label;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: busy ? null : onPressed,
    child: busy
        ? SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: context.colors.textOnAccent,
            ),
          )
        : Text(label),
  );
}
