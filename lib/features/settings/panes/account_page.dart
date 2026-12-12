// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../core/providers/matrix_tick_provider.dart';
import '../../../core/providers/own_profile_provider.dart';
import '../../../theme/theme_context.dart';
import '../../accounts/account_actions.dart';
import '../../accounts/account_entry.dart';
import '../../accounts/account_registry.dart';
import '../../accounts/active_client.dart';
import '../../auth/login_screen.dart';
import '../../chat/attachments/attachment_picker_source.dart';
import '../../common/mx_avatar.dart';
import '../../people/own_status.dart';
import '../../people/person_actions.dart';
import '../profile_controller.dart';
import '../settings_screen.dart';
import '../widgets/settings_layout.dart';
import 'account_extras.dart';

/// Settings › Account in the floating layouts: profile and status as one
/// draft that others only see after Save, the accounts on this computer,
/// and the rarer things behind “More”.
class FloatingAccountPane extends ConsumerStatefulWidget {
  const FloatingAccountPane({super.key});

  @override
  ConsumerState<FloatingAccountPane> createState() =>
      _FloatingAccountPaneState();
}

class _FloatingAccountPaneState extends ConsumerState<FloatingAccountPane> {
  final _name = TextEditingController();
  final _message = TextEditingController();
  StatusKind? _kind;
  bool _loaded = false;
  bool _saving = false;
  bool _saved = false;
  bool _more = false;
  bool _ignored = false;
  bool _copied = false;
  Timer? _flash;

  @override
  void initState() {
    super.initState();
    _name.addListener(_changed);
    _message.addListener(_changed);
  }

  @override
  void dispose() {
    _flash?.cancel();
    _name.dispose();
    _message.dispose();
    super.dispose();
  }

  void _changed() => setState(() => _saved = false);

  String get _savedName =>
      ref.read(ownProfileProvider).value?.displayName ?? '';

  void _reset() {
    final status = ref.read(ownStatusProvider);
    _name.text = _savedName;
    _message.text = status.message;
    _kind = status.kind;
  }

  bool get _dirty {
    final status = ref.read(ownStatusProvider);
    return _name.text.trim() != _savedName ||
        _message.text.trim() != status.message ||
        _kind != status.kind;
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final name = _name.text.trim();
    if (name.isNotEmpty && name != _savedName) {
      await ref.read(profileControllerProvider.notifier).setDisplayName(name);
    }
    await ref
        .read(ownStatusProvider.notifier)
        .set(OwnStatus(kind: _kind!, message: _message.text.trim()));
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saved = ref.read(profileControllerProvider) is! AsyncError;
    });
    _flash?.cancel();
    _flash = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _saved = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final userId = ref.watch(ownUserIdProvider);
    final profile = ref.watch(ownProfileProvider).value;
    final status = ref.watch(ownStatusProvider);
    final busy = ref.watch(profileControllerProvider).isLoading;
    final colors = context.colors;
    if (!_loaded && profile != null) {
      _loaded = true;
      _reset();
    }
    _kind ??= status.kind;
    final dirty = _loaded && _dirty;
    final shownName = _name.text.trim().isEmpty
        ? localpartOf(userId)
        : _name.text.trim();

    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsLabel('Profile'),
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Tooltip(
                    message: 'Change picture',
                    child: InkWell(
                      key: const Key('account_avatar'),
                      customBorder: const CircleBorder(),
                      onTap: busy ? null : _pickAvatar,
                      child: MxAvatar(
                        name: shownName,
                        seed: userId,
                        mxcUri: profile?.avatarUrl?.toString(),
                        size: 72,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        TextField(
                          key: const Key('account_name'),
                          controller: _name,
                          decoration: const InputDecoration(
                            labelText: 'Display name',
                            isDense: true,
                          ),
                        ),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                userId,
                                style: context.text.timestamp,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            TextButton(
                              key: const Key('account_copy_id'),
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: userId),
                                );
                                if (!mounted) return;
                                setState(() => _copied = true);
                                Timer(const Duration(milliseconds: 1200), () {
                                  if (mounted) setState(() => _copied = false);
                                });
                              },
                              child: Text(_copied ? 'Copied' : 'Copy'),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton(
                              onPressed: busy ? null : _pickAvatar,
                              child: const Text('Upload picture…'),
                            ),
                            if (profile?.avatarUrl != null)
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : ref
                                          .read(
                                            profileControllerProvider.notifier,
                                          )
                                          .removeAvatar,
                                child: const Text('Remove picture'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  SizedBox(
                    width: 130,
                    child: Text('Status', style: context.text.messageBody),
                  ),
                  Expanded(
                    child: SettingsChoice<StatusKind>(
                      key: const Key('account_status'),
                      values: StatusKind.values,
                      selected: _kind!,
                      labelOf: (k) => k.label,
                      onChanged: (k) => setState(() {
                        _kind = k;
                        _saved = false;
                      }),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  SizedBox(
                    width: 130,
                    child: Text(
                      'Status message',
                      style: context.text.messageBody,
                    ),
                  ),
                  Expanded(
                    child: TextField(
                      key: const Key('account_status_message'),
                      controller: _message,
                      maxLength: 120,
                      decoration: const InputDecoration(
                        hintText: 'What are you up to?',
                        isDense: true,
                        counterText: '',
                      ),
                    ),
                  ),
                ],
              ),
              if (dirty)
                Row(
                  key: const Key('account_unsaved'),
                  children: [
                    Icon(Icons.circle, size: 8, color: colors.warning),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Unsaved changes. Others still see the old profile.',
                        style: context.text.timestamp.copyWith(
                          color: colors.warning,
                        ),
                      ),
                    ),
                    TextButton(
                      key: const Key('account_discard'),
                      onPressed: () => setState(_reset),
                      child: const Text('Discard'),
                    ),
                    const SizedBox(width: 4),
                    FilledButton(
                      key: const Key('account_save'),
                      onPressed: _saving ? null : _save,
                      child: const Text('Save'),
                    ),
                  ],
                )
              else if (_saved)
                Text(
                  '✓ Saved. Others see the new profile now.',
                  style: context.text.timestamp.copyWith(color: colors.success),
                ),
              if (ref.watch(profileControllerProvider) case AsyncError(
                :final error,
              ))
                Text(
                  'Could not save that: $error',
                  style: context.text.timestamp.copyWith(color: colors.danger),
                ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        const SettingsLabel('Accounts on this computer'),
        const _Accounts(),
        const SizedBox(height: 24),
        const SettingsLabel('More'),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _MoreToggle(
                key: const Key('account_more'),
                open: _more,
                label: 'Password, email, ignored people, deactivate',
                onTap: () => setState(() => _more = !_more),
              ),
              if (_more) ...[
                SettingsRow(
                  title: 'Password',
                  subtitle: 'You stay signed in here.',
                  trailing: OutlinedButton(
                    key: const Key('account_password'),
                    onPressed: () => _changePassword(context),
                    child: const Text('Change…'),
                  ),
                ),
                const SettingsDivider(),
                const AccountContacts(),
                const SettingsDivider(),
                _IgnoredPeople(
                  open: _ignored,
                  onToggle: () => setState(() => _ignored = !_ignored),
                ),
                const SettingsDivider(),
                const DeactivateAccountRow(),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
      ],
    );

    final preview = _HowOthersSeeYou(
      name: shownName,
      userId: userId,
      avatar: profile?.avatarUrl?.toString(),
      kind: _kind!,
      message: _message.text.trim(),
      pending: dirty,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 1040;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(40, 60, 40, 80),
          child: Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: wide ? 1000 : SettingsPane.maxContentWidth,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Account',
                    style: context.text.title.copyWith(
                      fontSize: context.text.sized(20),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Your profile, status and the accounts on this computer.',
                    style: context.text.subtitle,
                  ),
                  const SizedBox(height: 24),
                  if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: form),
                        const SizedBox(width: 32),
                        SizedBox(width: 300, child: preview),
                      ],
                    )
                  else ...[
                    form,
                    const SizedBox(height: 24),
                    preview,
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _pickAvatar() async {
    final path = await pickImagePath();
    if (path == null) return;
    await ref.read(profileControllerProvider.notifier).setAvatarFromPath(path);
  }

  Future<void> _changePassword(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => const _PasswordDialog(),
    );
    if (result == null) return;
    final (old, next) = result;
    try {
      await ref.read(clientProvider).changePassword(next, oldPassword: old);
      messenger?.showSnackBar(
        const SnackBar(content: Text('Password changed.')),
      );
    } catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text('Could not change the password: $error')),
      );
    }
  }
}

class _MoreToggle extends StatelessWidget {
  const _MoreToggle({
    super.key,
    required this.open,
    required this.label,
    required this.onTap,
  });

  final bool open;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    style: TextButton.styleFrom(alignment: Alignment.centerLeft),
    onPressed: onTap,
    icon: AnimatedRotation(
      turns: open ? 0.25 : 0,
      duration: const Duration(milliseconds: 150),
      child: Icon(
        Icons.chevron_right,
        size: 18,
        color: context.colors.textMuted,
      ),
    ),
    label: Text(
      open ? 'Show less' : label,
      style: context.text.subtitle.copyWith(color: context.colors.textMuted),
    ),
  );
}

class _Accounts extends ConsumerWidget {
  const _Accounts();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(activeClientProvider);
    final accounts = ref.watch(accountRegistryProvider);
    final entries = [
      for (final entry in accounts.entries)
        if (entry.storageKey == active.storageKey) entry,
      for (final entry in accounts.entries)
        if (entry.storageKey != active.storageKey) entry,
    ];
    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in entries) ...[
            _AccountRow(
              entry: entry,
              current: entry.storageKey == active.storageKey,
            ),
            const SettingsDivider(),
          ],
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => LoginScreen.addAccount(context, ref),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add an account'),
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountRow extends ConsumerWidget {
  const _AccountRow({required this.entry, required this.current});

  final AccountEntry entry;
  final bool current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final logOut = TextButton(
      key: Key('account_log_out_${entry.userId}'),
      onPressed: () async {
        if (current) {
          if (!await confirmSignOut(context)) return;
          if (!context.mounted) return;
          Navigator.of(context).pop();
          await ref.read(accountActionsProvider.notifier).signOutActive();
        } else {
          if (!await confirmSignOut(context, account: entry.label)) return;
          await ref
              .read(accountActionsProvider.notifier)
              .signOutOther(entry.storageKey);
        }
      },
      child: Text('Log out…', style: TextStyle(color: colors.danger)),
    );
    return SettingsRow(
      leading: MxAvatar(
        name: entry.label,
        seed: entry.userId,
        mxcUri: entry.avatarUrl,
        size: 36,
      ),
      title: entry.label,
      subtitle: entry.userId,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          if (current)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: ShapeDecoration(
                color: colors.success.withValues(alpha: 0.16),
                shape: context.shapes.rounded(6),
              ),
              child: Text(
                'This window',
                style: context.text.timestamp.copyWith(color: colors.success),
              ),
            )
          else
            OutlinedButton(
              onPressed: () async {
                // Pop first: switching tears down every provider this
                // screen reads.
                Navigator.of(context).pop();
                await ref
                    .read(accountActionsProvider.notifier)
                    .switchTo(entry.storageKey);
              },
              child: const Text('Switch'),
            ),
          logOut,
        ],
      ),
    );
  }
}

class _IgnoredPeople extends ConsumerWidget {
  const _IgnoredPeople({required this.open, required this.onToggle});

  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(matrixTickProvider);
    final ignored = ref.watch(clientProvider).ignoredUsers;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsRow(
          title: 'Ignored people',
          subtitle: ignored.isEmpty
              ? 'Nobody. Ignore someone from their right-click menu.'
              : 'Their messages and invites are hidden. '
                    '${ignored.length} ignored.',
          trailing: ignored.isEmpty
              ? null
              : OutlinedButton(
                  key: const Key('account_ignored'),
                  onPressed: onToggle,
                  child: Text(open ? 'Hide' : 'Show'),
                ),
        ),
        if (open)
          for (final userId in ignored)
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: SettingsRow(
                title: userId,
                trailing: TextButton(
                  key: Key('account_unignore_$userId'),
                  onPressed: () => unignorePerson(context, ref, userId),
                  child: const Text('Stop ignoring'),
                ),
              ),
            ),
      ],
    );
  }
}

class _HowOthersSeeYou extends StatelessWidget {
  const _HowOthersSeeYou({
    required this.name,
    required this.userId,
    required this.avatar,
    required this.kind,
    required this.message,
    required this.pending,
  });

  final String name;
  final String userId;
  final String? avatar;
  final StatusKind kind;
  final String message;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // What others see: do not disturb looks like away, appear offline like
    // offline.
    final (label, dot) = switch (kind) {
      StatusKind.online => ('Online', colors.success),
      StatusKind.away || StatusKind.doNotDisturb => ('Away', colors.warning),
      StatusKind.invisible => ('Offline', colors.textFaint),
    };
    return Column(
      key: const Key('account_preview'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const SettingsLabel('How others see you'),
            if (pending) ...[
              const SizedBox(width: 8),
              Text(
                'after saving',
                style: context.text.timestamp.copyWith(color: colors.warning),
              ),
            ],
          ],
        ),
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              MxAvatar(name: name, seed: userId, mxcUri: avatar, size: 56),
              Text(name, style: context.text.title),
              Text(userId, style: context.text.timestamp),
              Row(
                spacing: 6,
                children: [
                  Icon(Icons.circle, size: 8, color: dot),
                  Text(label, style: context.text.subtitle),
                ],
              ),
              if (message.isNotEmpty && kind != StatusKind.invisible)
                Text(message, style: context.text.messageBody),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '• Name and picture are public on your homeserver\n'
          '• Status goes to people in your rooms; Appear offline shares '
          'nothing\n'
          '• Do not disturb looks like Away to others',
          style: context.text.timestamp,
        ),
      ],
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog();

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _again = TextEditingController();

  @override
  void dispose() {
    _old.dispose();
    _new.dispose();
    _again.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mismatch = _again.text.isNotEmpty && _again.text != _new.text;
    final ok =
        _old.text.isNotEmpty &&
        _new.text.length >= 8 &&
        _again.text == _new.text;
    InputDecoration label(String text, {String? error}) =>
        InputDecoration(labelText: text, errorText: error, isDense: true);
    return AlertDialog(
      title: const Text('Change password'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            TextField(
              controller: _old,
              obscureText: true,
              decoration: label('Current password'),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _new,
              obscureText: true,
              decoration: label('New password (8 characters or more)'),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _again,
              obscureText: true,
              decoration: label(
                'New password again',
                error: mismatch ? 'Does not match' : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: ok
              ? () => Navigator.of(context).pop((_old.text, _new.text))
              : null,
          child: const Text('Change'),
        ),
      ],
    );
  }
}
