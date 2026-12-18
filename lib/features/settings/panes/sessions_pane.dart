// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../common/app_tooltip.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../core/util/initials.dart';
import '../../../core/util/time_format.dart';
import '../../../theme/theme_context.dart';
import '../../accounts/active_client.dart';
import '../encryption/encryption_setup_dialog.dart';
import '../encryption/encryption_status.dart';
import '../encryption/room_keys_card.dart';
import '../sessions_provider.dart';
import '../verification/sas_display.dart';
import '../verification/verification_dialog.dart';
import '../verification/verification_session.dart';
import '../widgets/settings_layout.dart';
import '../widgets/text_prompt.dart';
import '../widgets/uia_password_prompt.dart';
import '../../../l10n/l10n.dart';

/// Every session signed in to this account, and what can be done about them.
class SessionsPane extends ConsumerStatefulWidget {
  const SessionsPane({super.key});

  @override
  ConsumerState<SessionsPane> createState() => _SessionsPaneState();
}

class _SessionsPaneState extends ConsumerState<SessionsPane> {
  @override
  void initState() {
    super.initState();
    // `/devices` is cached for the life of the client, so a session that
    // appeared or was renamed elsewhere is invisible here until something asks
    // again. Opening the pane is the moment somebody wants the truth, and the
    // list stays on screen while it re-fetches (`skipLoadingOnReload` below),
    // so this costs one request and no flicker.
    //
    // After the frame rather than in `initState` proper: invalidating a
    // provider while the tree is still building is an error.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.invalidate(deviceListProvider);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (context.shapes.floating) return _floating(context);
    final sessions = ref.watch(sessionsProvider);
    final encryptionAvailable = ref.watch(encryptionAvailableProvider);

    return SettingsPane(
      title: l10n.sessions,
      description: l10n.everyDeviceSignedAccount,
      children: [
        if (!encryptionAvailable)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: _Banner(
              icon: Icons.lock_open,
              color: context.colors.warning,
              message: l10n.encryptionUnavailableBuildSo,
            ),
          )
        else ...[
          const _EncryptionCard(),
          const SizedBox(height: 32),
          const _SasDisplayCard(),
          const SizedBox(height: 32),
          // Exporting keys needs a file and an isolate, neither of which the
          // web build has yet.
          if (!kIsWeb) ...[const RoomKeysCard(), const SizedBox(height: 32)],
          SettingsLabel(l10n.sessions),
        ],
        sessions.when(
          // Keep the list on screen while `/devices` is re-fetched; only a
          // first load has nothing to show.
          skipLoadingOnReload: true,
          loading: () => const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => _Banner(
            icon: Icons.error_outline,
            color: context.colors.danger,
            message: l10n.couldNotReadSession(error),
          ),
          data: (items) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final session in items) ...[
                _SessionCard(session: session),
                const SizedBox(height: 12),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => ref.invalidate(deviceListProvider),
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(l10n.refresh),
          ),
        ),
      ],
    );
  }

  /// The design's Sessions page: this session, the others, and a summary of
  /// the unverified ones; encryption and the code style on the right.
  Widget _floating(BuildContext context) {
    final colors = context.colors;
    final sessions = ref.watch(sessionsProvider);
    final encryptionAvailable = ref.watch(encryptionAvailableProvider);
    final note = context.text.timestamp.copyWith(
      color: colors.textMuted,
      height: 1.6,
    );

    Widget list(List<SessionInfo> items) {
      final current = [
        for (final s in items)
          if (s.isCurrent) s,
      ];
      final others = [
        for (final s in items)
          if (!s.isCurrent) s,
      ];
      final unverified = [
        for (final s in others)
          if (!s.verified) s,
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (current.isNotEmpty) ...[
            SettingsLabel(l10n.session2),
            for (final session in current) _SessionRow(session: session),
            const SizedBox(height: 18),
          ],
          SettingsLabel(l10n.otherSessionsOthersCount(others.length)),
          if (others.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(l10n.noOtherSessions, style: note),
            ),
          for (final session in others) _SessionRow(session: session),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: unverified.isEmpty
                    ? const SizedBox.shrink()
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.unverifiedcountNotVerified(unverified.length),
                            style: context.text.messageBody.copyWith(
                              color: colors.warning,
                            ),
                          ),
                          Text(
                            l10n.otherClientsWarnAbout,
                            style: context.text.timestamp.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
              ),
              TextButton(
                key: const Key('sessions_refresh'),
                onPressed: () => ref.invalidate(deviceListProvider),
                child: Text(l10n.refresh),
              ),
              if (unverified.isNotEmpty) ...[
                const SizedBox(width: 8),
                TextButton(
                  key: const Key('sessions_sign_out_unverified'),
                  style: TextButton.styleFrom(
                    backgroundColor: colors.danger.withValues(alpha: 0.12),
                    foregroundColor: colors.danger,
                  ),
                  onPressed: () => _signOutAll(context, unverified),
                  child: Text(l10n.signOutUnverified),
                ),
              ],
            ],
          ),
        ],
      );
    }

    return SettingsPane(
      title: l10n.sessions,
      floatingDescription: false,
      aside: encryptionAvailable
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsLabel(l10n.encryption),
                _EncryptionCard(),
                SizedBox(height: 14),
                _SasDisplayCard(),
                if (!kIsWeb) ...[SizedBox(height: 14), RoomKeysCard()],
              ],
            )
          : null,
      children: [
        if (!encryptionAvailable)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: _Banner(
              icon: Icons.lock_open,
              color: colors.warning,
              message: l10n.encryptionUnavailableBuildSo,
            ),
          ),
        sessions.when(
          skipLoadingOnReload: true,
          loading: () => const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Banner(
                icon: Icons.error_outline,
                color: colors.danger,
                message: l10n.couldNotReadSession(error),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => ref.invalidate(deviceListProvider),
                  child: Text(l10n.refresh),
                ),
              ),
            ],
          ),
          data: list,
        ),
        const SizedBox(height: 20),
        Text(l10n.signingOutAnotherSession, style: note),
      ],
    );
  }

  /// One password prompt for all of them.
  Future<void> _signOutAll(
    BuildContext context,
    List<SessionInfo> sessions,
  ) async {
    final client = ref.read(clientProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final done = await runWithPasswordAuth(
        context,
        client: client,
        purpose: sessions.length == 1
            ? l10n.signingLabelOutNeeds(sessions.single.label)
            : l10n.signingSessionsCountUnverifiedSessions(sessions.length),
        request: (auth) => client.deleteDevices([
          for (final s in sessions) s.deviceId,
        ], auth: auth),
      );
      // A pane closed meanwhile has no list left to refresh, and its ref would
      // throw.
      if (done && mounted) ref.invalidate(deviceListProvider);
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.couldNotSignThose(error))),
      );
    }
  }
}

/// A session as one row: initials, name and tags, where and when it was last
/// seen, and its buttons.
class _SessionRow extends ConsumerWidget {
  const _SessionRow({required this.session});

  final SessionInfo session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final verified = session.verified;
    final card = _SessionCard(session: session);
    final tint = verified ? colors.success : colors.warning;
    final seen = card._lastSeen;
    return Padding(
      key: Key('session_${session.deviceId}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: ShapeDecoration(
              color: tint.withValues(alpha: 0.16),
              shape: context.shapes.rounded(10),
            ),
            child: Text(
              floatingInitialsOf(session.label),
              style: context.text.buttonLabel.copyWith(
                fontSize: context.text.sized(12),
                fontWeight: FontWeight.w700,
                color: tint,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      session.label,
                      style: context.text.messageBody.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.textHeader,
                      ),
                    ),
                    if (session.isCurrent)
                      _Tag(label: l10n.session2, color: colors.textLink),
                    _Tag(
                      label: verified ? l10n.verified : l10n.notVerified,
                      color: tint,
                    ),
                  ],
                ),
                Text(
                  [session.deviceId, ?seen].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.timestamp.copyWith(
                    color: colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (session.canVerify && !verified) ...[
            FilledButton(
              onPressed: () => card._verify(context),
              child: Text(l10n.verify),
            ),
            const SizedBox(width: 8),
          ],
          TextButton(
            onPressed: () => card._rename(context),
            child: Text(l10n.rename2),
          ),
          if (!session.isCurrent) ...[
            const SizedBox(width: 8),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: colors.danger),
              onPressed: () => card._signOut(context),
              child: Text(l10n.signOut),
            ),
          ],
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      label,
      style: context.text.timestamp.copyWith(
        fontSize: context.text.sized(11),
        fontWeight: FontWeight.w600,
        color: color,
      ),
    ),
  );
}

/// The state that actually decides what other clients show against our
/// messages.
///
/// This card exists because the answer is deeply unobvious: a session can be
/// verified everywhere in *our* UI and still be flagged in Element, because
/// Element reads cross-signing signatures published to the homeserver and local
/// verification publishes none. Rather than explain that in a changelog, the
/// app says so where the question is asked.
class _EncryptionCard extends ConsumerWidget {
  const _EncryptionCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final status = ref.watch(encryptionStatusProvider);

    return status.when(
      // The status is recomputed on every sync tick, and a tick arrives every
      // few hundred milliseconds. Without this the card would spend most of its
      // life as a spinner, hiding the one control that explains why Element is
      // flagging your messages.
      skipLoadingOnReload: true,
      loading: () => const SettingsAsideCard(
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(8),
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      ),
      error: (error, _) => _Banner(
        icon: Icons.error_outline,
        color: colors.danger,
        message: l10n.couldNotReadEncryption(error),
      ),
      data: (data) {
        if (data.isComplete) {
          return SettingsAsideCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsRow(
                  leading: Icon(Icons.verified_user, color: colors.success),
                  title: l10n.sessionVerified,
                  subtitle: data.keyBackupEnabled
                      ? l10n.signedAccountBackingUp
                      : l10n.signedAccountMessageKey,
                ),
                const SizedBox(height: 12),
                const _RecoveryKeyActions(canChange: true),
              ],
            ),
          );
        }

        final needsSetup = data.needsSetup;
        // Signed but without the private keys cached. Other clients are already
        // happy — saying they flag us here would simply be untrue — but we hold
        // nothing to sign anyone else with.
        final signedButKeyless = data.ownDeviceSigned && !data.secretsCached;

        return SettingsAsideCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsRow(
                leading: Icon(
                  Icons.gpp_maybe,
                  color: signedButKeyless ? colors.textMuted : colors.warning,
                ),
                title: switch ((needsSetup, signedButKeyless)) {
                  (true, _) => l10n.encryptionNotSetUp,
                  (_, true) => l10n.sessionCannotVerifyOthers,
                  _ => l10n.sessionNotVerifiedAccount,
                },
                subtitle: switch ((needsSetup, signedButKeyless)) {
                  (true, _) => l10n.nothingHasSignedSessions,
                  (_, true) => l10n.otherClientsTrustSession,
                  _ => l10n.otherClientsShowMessages,
                },
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (needsSetup)
                    FilledButton(
                      onPressed: () => EncryptionSetupDialog.show(context),
                      child: Text(l10n.setUpEncryption),
                    )
                  else
                    FilledButton(
                      onPressed: () => unlockWithRecoveryKey(context, ref),
                      child: Text(l10n.useRecoveryKey),
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      needsSetup
                          ? l10n.createsSigningIdentityRecovery
                          : l10n.verifyAnotherSignedSession,
                      style: context.text.timestamp,
                    ),
                  ),
                ],
              ),
              if (!needsSetup) ...[
                const SizedBox(height: 8),
                // A verified session can re-key without the old key; one that
                // is not can only change it by unlocking the old storage,
                // which "Use recovery key" already leads to. What it may need
                // is the way out when that key is gone.
                _RecoveryKeyActions(canChange: data.ownDeviceSigned),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// "Change recovery key" and "Reset encryption", under the encryption state.
class _RecoveryKeyActions extends StatelessWidget {
  const _RecoveryKeyActions({required this.canChange});

  final bool canChange;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        if (canChange)
          AppTooltip(
            message: l10n.newRecoveryKeySame,
            child: TextButton(
              key: const Key('encryption_change_key'),
              onPressed: () => EncryptionSetupDialog.show(
                context,
                action: RecoveryAction.change,
              ),
              child: Text(l10n.changeRecoveryKey),
            ),
          ),
        AppTooltip(
          message: l10n.lostRecoveryKeyNew,
          child: TextButton(
            key: const Key('encryption_reset'),
            style: TextButton.styleFrom(foregroundColor: colors.danger),
            onPressed: () => EncryptionSetupDialog.show(
              context,
              action: RecoveryAction.reset,
            ),
            child: Text(l10n.resetEncryption2),
          ),
        ),
      ],
    );
  }
}

/// Which of the two equivalent codes the verification dialog leads with.
class _SasDisplayCard extends ConsumerWidget {
  const _SasDisplayCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(sasDisplayProvider);

    return SettingsAsideCard(
      child: SettingsRow(
        title: l10n.verificationCode,
        subtitle: selected.description,
        trailing: SettingsChoice<SasDisplay>(
          values: SasDisplay.values,
          selected: selected,
          labelOf: (value) => value.label,
          onChanged: ref.read(sasDisplayProvider.notifier).set,
        ),
      ),
    );
  }
}

class _SessionCard extends ConsumerWidget {
  const _SessionCard({required this.session});

  final SessionInfo session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final verified = session.verified;

    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppTooltip(
                message: verified
                    ? l10n.sessionHasBeenVerified
                    : l10n.nobodyHasConfirmedSession,
                child: Icon(
                  verified ? Icons.verified_user : Icons.gpp_maybe,
                  color: verified ? colors.success : colors.warning,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            session.label,
                            style: context.text.username,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (session.isCurrent) ...[
                          const SizedBox(width: 8),
                          _Chip(label: l10n.session2),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      verified
                          ? l10n.verifiedDeviceId(session.deviceId)
                          : l10n.notVerifiedDeviceId(session.deviceId),
                      style: context.text.subtitle.copyWith(
                        color: verified ? colors.textMuted : colors.warning,
                      ),
                    ),
                    if (_lastSeen case final text?)
                      Text(text, style: context.text.timestamp),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (session.canVerify)
                FilledButton(
                  onPressed: () => _verify(context),
                  child: Text(verified ? l10n.verifyAgain : l10n.verify),
                ),
              if (session.canVerify) const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () => _rename(context),
                child: Text(l10n.rename2),
              ),
              const Spacer(),
              if (!session.isCurrent)
                TextButton(
                  onPressed: () => _signOut(context),
                  child: Text(
                    l10n.signOut,
                    style: TextStyle(color: colors.danger),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  String? get _lastSeen {
    final at = session.lastSeenAt;
    final ip = session.lastSeenIp;
    if (at == null && ip == null) return null;
    if (at == null) return l10n.lastSeenIp(ip!);
    final when = formatMessageTimestamp(at);
    return ip == null ? l10n.lastSeenWhen(when) : l10n.lastSeenWhenIp(when, ip);
  }

  // The actions below read providers through the container rather than [ref]:
  // a sync tick can rebuild the list and drop this card while a dialog or a
  // request is still open, and a ConsumerWidget's ref throws once its element
  // is unmounted — which would turn a request that went through into an error.

  Future<void> _verify(BuildContext context) async {
    final providers = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final client = providers.read(clientProvider);
    final keys = client.userDeviceKeys[client.userID]?.deviceKeys;
    final device = keys?[session.deviceId];
    if (device == null) return;

    try {
      final request = await device.startVerification();
      if (!context.mounted) return;
      await VerificationDialog.show(context, VerificationSession(request));
    } catch (error) {
      debugPrint('Verifying ${session.deviceId} failed: $error');
      messenger?.showSnackBar(SnackBar(content: Text(l10n.verificationFailed)));
    }
    // The badge is driven by the key store, which the sync tick already
    // refreshes — but the device list itself may now name a session differently.
    providers.invalidate(deviceListProvider);
    // A verification against a session that holds the cross-signing keys can
    // leave *this* one signed, which is what the encryption card reports.
    providers.invalidate(encryptionStatusProvider);
  }

  Future<void> _rename(BuildContext context) async {
    final providers = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final name = await promptForText(
      context,
      title: l10n.renameSession,
      description: l10n.nameOtherPeopleSee,
      hint: l10n.eGWorkLaptop,
      initial: session.displayName ?? '',
    );
    if (name == null) return;

    try {
      await providers
          .read(clientProvider)
          .updateDevice(session.deviceId, displayName: name);
      providers.invalidate(deviceListProvider);
    } catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.couldNotSaveError(error))),
      );
    }
  }

  Future<void> _signOut(BuildContext context) async {
    final providers = ProviderScope.containerOf(context, listen: false);
    final client = providers.read(clientProvider);
    final messenger = ScaffoldMessenger.of(context);

    try {
      final done = await runWithPasswordAuth(
        context,
        client: client,
        purpose: l10n.signingLabelOutNeeds(session.label),
        request: (auth) => client.deleteDevice(session.deviceId, auth: auth),
      );
      if (done) providers.invalidate(deviceListProvider);
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.couldNotSignSession(error))),
      );
    }
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: colors.accent,
        borderRadius: BorderRadius.circular(context.metrics.rowRadius),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Text(
        label,
        style: context.text.timestamp.copyWith(color: colors.textOnAccent),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.icon,
    required this.color,
    required this.message,
  });

  final IconData icon;
  final Color color;
  final String message;

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: context.text.subtitle.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}
