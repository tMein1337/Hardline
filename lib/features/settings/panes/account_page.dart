// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../voice/call_controller_provider.dart';
import '../widgets/identity_server_ui.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' show Client, Profile;

import '../../phone/phone_layout.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../core/providers/matrix_tick_provider.dart';
import '../../../core/providers/own_profile_provider.dart';
import '../../../theme/theme_context.dart';
import '../../accounts/account_actions.dart';
import '../../accounts/account_entry.dart';
import '../../accounts/account_registry.dart';
import '../../accounts/active_client.dart';
import '../../accounts/browser_session.dart';
import '../../auth/login_screen.dart';
import '../../chat/attachments/attachment_picker_source.dart';
import '../../common/mx_avatar.dart';
import '../../notifications/push_routes.dart';
import '../../people/own_status.dart';
import '../../people/person_actions.dart';
import '../encryption/sign_out_keys_dialog.dart';
import '../profile_controller.dart';
import '../sync/settings_sync_ui.dart';
import '../widgets/settings_layout.dart';
import 'account_extras.dart';
import '../../../l10n/l10n.dart';
import '../../accounts/account_windows.dart';
import '../widgets/account_window_buttons.dart';
import '../../common/notice.dart';
import '../../common/emoji_text.dart';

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

  /// As last heard: a profile that could not be had says nothing of it.
  String _savedName = '';

  void _reset() {
    final status = ref.read(ownStatusProvider);
    _name.text = _savedName;
    _message.text = status.message;
    _kind = status.kind;
  }

  bool get _dirty {
    final status = ref.read(ownStatusProvider);
    return _name.text.trim() != _savedName.trim() ||
        _message.text.trim() != status.message.trim() ||
        _kind != status.kind;
  }

  Future<void> _save() async {
    // Read up front: the pane can be closed while the requests run, and its
    // ref throws once it is.
    final profile = ref.read(profileControllerProvider.notifier);
    final status = ref.read(ownStatusProvider.notifier);
    setState(() => _saving = true);
    try {
      final name = _name.text.trim();
      if (name.isNotEmpty && name != _savedName) {
        await profile.setDisplayName(name);
      }
      await status.set(OwnStatus(kind: _kind!, message: _message.text.trim()));
    } finally {
      // Without this a failure above would leave Save disabled for good.
      if (mounted) setState(() => _saving = false);
    }
    if (!mounted) return;
    setState(() => _saved = ref.read(profileControllerProvider) is! AsyncError);
    _flash?.cancel();
    _flash = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _saved = false);
    });
  }

  /// Takes over what changed elsewhere (quiet hours set the status, say)
  /// where nothing was changed here.
  void _follow(OwnStatus? before, OwnStatus now) {
    if (!_loaded || before == null) return;
    if (_kind == before.kind) setState(() => _kind = now.kind);
    if (_message.text.trim() == before.message.trim() &&
        before.message != now.message) {
      _message.text = now.message;
    }
  }

  void _followName(Profile? now) {
    if (now == null) return;
    final before = _savedName;
    final name = now.displayName ?? '';
    if (name == before) return;
    setState(() => _savedName = name);
    if (_loaded && _name.text.trim() == before.trim()) _name.text = name;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(ownStatusProvider, _follow);
    ref.listen(ownProfileProvider, (_, now) => _followName(now.value));
    final userId = ref.watch(ownUserIdProvider);
    final profile = ref.watch(ownProfileProvider).value;
    final status = ref.watch(ownStatusProvider);
    final busy = ref.watch(profileControllerProvider).isLoading;
    final colors = context.colors;
    if (!_loaded && profile != null) {
      _loaded = true;
      _savedName = profile.displayName ?? '';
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
        SettingsLabel(l10n.profile),
        UnsavedInput(unsaved: () => dirty, child: const SizedBox.shrink()),
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Tooltip(
                    message: l10n.changePicture,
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
                          decoration: InputDecoration(
                            hintText: l10n.displayName,
                            suffixText: l10n.displayName,
                            isDense: true,
                          ),
                        ),
                        Row(
                          spacing: isPhoneLayout(context) ? 8 : 0,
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
                              child: Text(_copied ? l10n.copied : l10n.copy),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton(
                              onPressed: busy ? null : _pickAvatar,
                              child: Text(l10n.uploadPicture),
                            ),
                            if (profile?.avatarUrl != null)
                              TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: colors.danger,
                                ),
                                onPressed: busy
                                    ? null
                                    : ref
                                          .read(
                                            profileControllerProvider.notifier,
                                          )
                                          .removeAvatar,
                                child: Text(l10n.removePicture),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SettingsLabeledRow(
                label: l10n.status,
                labelWidth: 130,
                child: SettingsChoice<StatusKind>(
                  key: const Key('account_status'),
                  values: StatusKind.values,
                  selected: _kind!,
                  labelOf: (k) => k.label,
                  dotOf: (k) => switch (k) {
                    StatusKind.online => colors.success,
                    StatusKind.away => colors.warning,
                    StatusKind.doNotDisturb => colors.danger,
                    StatusKind.invisible => colors.textFaint,
                  },
                  onChanged: (k) => setState(() {
                    _kind = k;
                    _saved = false;
                  }),
                ),
              ),
              SettingsLabeledRow(
                label: l10n.statusMessage,
                labelWidth: 130,
                child: TextField(
                  key: const Key('account_status_message'),
                  controller: _message,
                  maxLength: 120,
                  decoration: InputDecoration(
                    hintText: l10n.whatUp,
                    isDense: true,
                    counterText: '',
                  ),
                ),
              ),
              if (dirty)
                _UnsavedRow(
                  key: const Key('account_unsaved'),
                  discard: TextButton(
                    key: const Key('account_discard'),
                    onPressed: () => setState(_reset),
                    child: Text(l10n.discard),
                  ),
                  save: FilledButton(
                    key: const Key('account_save'),
                    // The controller runs one request at a time and drops
                    // the rest, so a name saved during a picture upload would
                    // be lost while still reported as saved.
                    onPressed: _saving || busy ? null : _save,
                    child: Text(l10n.save),
                  ),
                )
              else if (_saved)
                Text(
                  l10n.savedOthersSeeNew,
                  style: context.text.timestamp.copyWith(color: colors.success),
                ),
              if (ref.watch(profileControllerProvider) case AsyncError(
                :final error,
              ))
                Text(
                  l10n.couldNotSaveError2(error),
                  style: context.text.timestamp.copyWith(color: colors.danger),
                ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        SettingsLabel(l10n.accountsComputer),
        const _Accounts(),
        const SizedBox(height: 24),
        SettingsLabel(l10n.settingsSync),
        const SettingsSyncSection(),
        const SizedBox(height: 24),
        SettingsLabel(l10n.more),
        SettingsMoreHeader(
          tapKey: const Key('account_more'),
          open: _more,
          label: l10n.passwordEmailIdentityServer,
          onTap: () => setState(() => _more = !_more),
        ),
        if (_more) ...[
          const SizedBox(height: 8),
          SettingsRow(
            title: l10n.password,
            subtitle: l10n.staySignedHere,
            trailing: OutlinedButton(
              key: const Key('account_password'),
              onPressed: () => _changePassword(context),
              child: Text(l10n.change),
            ),
          ),
          const SettingsDivider(),
          const AccountContacts(),
          const SettingsDivider(),
          const IdentityServerRow(),
          const SettingsDivider(),
          _IgnoredPeople(
            open: _ignored,
            onToggle: () => setState(() => _ignored = !_ignored),
          ),
          const SettingsDivider(),
          const DeactivateAccountRow(),
        ],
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

    return SettingsPane(
      title: l10n.account,
      description: l10n.profileStatusAccountsComputer,
      floatingDescription: false,
      aside: preview,
      children: [form],
    );
  }

  Future<void> _pickAvatar() async {
    final path = await pickImagePath();
    if (path == null) return;
    await ref.read(profileControllerProvider.notifier).setAvatarFromPath(path);
  }

  Future<void> _changePassword(BuildContext context) async {
    final notices = Notices.maybeOf(context);
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => const _PasswordDialog(),
    );
    if (result == null) return;
    final (old, next) = result;
    try {
      await ref.read(clientProvider).changePassword(next, oldPassword: old);
      notices?.done(l10n.passwordChanged2);
    } catch (error) {
      notices?.failed(l10n.couldNotChangePassword(error));
    }
  }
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
          // A window opened for one account stays that account's: adding
          // one would replace it. Accounts are added in the main window.
          if (!ref.watch(isAccountWindowProvider))
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () async {
                  if (!await askBeforeLeaving(context, ref)) return;
                  if (!context.mounted) return;
                  await LoginScreen.addAccount(context, ref);
                },
                icon: const Icon(Icons.add, size: 18),
                label: Text(l10n.addAccount),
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
        // Before any wait: this row can be gone after it.
        final navigator = Navigator.of(context);
        final settings = ModalRoute.of(context);
        final actions = ref.read(accountActionsProvider.notifier);
        final client = ref.read(clientProvider);
        final call = ref.read(callControllerProvider);
        final ask = confirmKeysFrom(
          context,
          gather: (client) => actions.gatherKeys(client, entry.storageKey),
        );
        // Asked once, also when keeping the settings takes another try.
        var confirmed = false;
        Future<bool> confirmKeys(Client client) async =>
            confirmed = confirmed || await ask(client);

        final choice = await askSignOut(
          context,
          ref,
          userId: entry.userId,
          account: current ? null : entry.label,
        );
        if (choice == null) return;
        if (current) {
          if (!await confirmKeys(client)) return;
          // Closed already, there is nothing left to close.
          if (settings != null && settings.isActive) {
            settings.isCurrent
                ? navigator.pop()
                : navigator.removeRoute(settings);
          }
        }
        if (!navigator.mounted) return;
        await signOutKeeping(
          navigator.context,
          inCall: current && call.isInCall,
          account: entry.label,
          keep: choice.keepSettings,
          signOut: ({required keepSettings}) => current
              ? actions.signOutActive(
                  keepSettings: keepSettings,
                  keysConfirmed: true,
                  storageKey: entry.storageKey,
                )
              : actions.signOutOther(
                  entry.storageKey,
                  keepSettings: keepSettings,
                  confirmKeys: confirmKeys,
                ),
        );
      },
      child: Text(l10n.logOut3, style: TextStyle(color: colors.danger)),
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
                l10n.window,
                style: context.text.timestamp.copyWith(color: colors.success),
              ),
            )
          else if (accountOpenElsewhere(ref, entry))
            const OpenElsewhereLabel()
          else ...[
            // In a browser, an account that does not stay is not one to
            // switch to (`canSwitchTo`): another tab's, or on its way out.
            if (!ref.watch(isAccountWindowProvider) &&
                (!kIsWeb || canSwitchTo(entry.storageKey)))
              OutlinedButton(
                onPressed: () async {
                  if (!await askBeforeLeaving(context, ref)) return;
                  if (!context.mounted ||
                      !(ModalRoute.of(context)?.isCurrent ?? false)) {
                    return;
                  }
                  // Pop first: switching tears down every provider this
                  // screen reads.
                  Navigator.of(context).pop();
                  await ref
                      .read(accountActionsProvider.notifier)
                      .switchTo(entry.storageKey);
                },
                child: Text(l10n.switchLabel),
              ),
            OpenInNewWindowButton(entry: entry),
          ],
          if (current ||
              (!accountOpenElsewhere(ref, entry) &&
                  !(kIsWeb && accountIsLeaving(entry.storageKey))))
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
          title: l10n.ignoredPeople,
          subtitle: ignored.isEmpty
              ? l10n.nobodyIgnoreSomeoneTheir
              : l10n.theirMessagesInvitesHiddenIgnoredCount(ignored.length),
          trailing: ignored.isEmpty
              ? null
              : OutlinedButton(
                  key: const Key('account_ignored'),
                  onPressed: onToggle,
                  child: Text(open ? l10n.hideLabel : l10n.showLabel),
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
                  child: Text(l10n.stopIgnoring),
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
      StatusKind.online => (l10n.online, colors.success),
      StatusKind.away || StatusKind.doNotDisturb => (l10n.away, colors.warning),
      StatusKind.invisible => (l10n.offline, colors.textFaint),
    };
    return Column(
      key: const Key('account_preview'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SettingsLabel(l10n.howOthersSee),
            if (pending)
              Padding(
                // The gap SettingsLabel keeps below itself, so that both
                // texts sit on one line.
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  l10n.afterSaving,
                  style: context.text.timestamp.copyWith(color: colors.warning),
                ),
              ),
          ],
        ),
        Container(
          constraints: const BoxConstraints(maxWidth: 320),
          padding: const EdgeInsets.all(16),
          decoration: ShapeDecoration(
            color: colors.cardSurface,
            shape: context.shapes.rounded(
              null,
              BorderSide(color: colors.cardBorder),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: MxAvatar(
                  name: name,
                  seed: userId,
                  mxcUri: avatar,
                  size: 60,
                ),
              ),
              const SizedBox(height: 2),
              EmojiText(
                name,
                style: context.text.title.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colors.textHeader,
                ),
              ),
              Text(userId, style: context.text.timestamp),
              Row(
                spacing: 6,
                children: [
                  Icon(Icons.circle, size: 8, color: dot),
                  Text(label, style: context.text.subtitle),
                ],
              ),
              if (message.isNotEmpty && kind != StatusKind.invisible)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: colors.textHeader.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: EmojiText(message, style: context.text.messageBody),
                ),
              const SizedBox(height: 4),
              // What the card offers others; inert here.
              IgnorePointer(
                child: Row(
                  spacing: 8,
                  children: [
                    for (final action in [l10n.message, l10n.call, l10n.more])
                      Expanded(
                        child: Container(
                          height: 32,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: colors.textHeader.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            action,
                            style: context.text.buttonLabel.copyWith(
                              fontSize: context.text.sized(12.5),
                              fontWeight: FontWeight.w600,
                              color: colors.textHeader,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          l10n.namePicturePublicHomeserver,
          style: context.text.timestamp.copyWith(height: 1.6),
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
      title: Text(l10n.changePassword),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            TextField(
              controller: _old,
              obscureText: true,
              decoration: label(l10n.currentPassword),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _new,
              obscureText: true,
              decoration: label(l10n.newPasswordCharactersMore),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _again,
              obscureText: true,
              decoration: label(
                l10n.newPasswordAgain,
                error: mismatch ? l10n.doesNotMatch : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: ok
              ? () => Navigator.of(context).pop((_old.text, _new.text))
              : null,
          child: Text(l10n.change2),
        ),
      ],
    );
  }
}

/// Says that the page has changes to save, with the two ways on. On a phone
/// the buttons go under the sentence.
class _UnsavedRow extends StatelessWidget {
  const _UnsavedRow({super.key, required this.discard, required this.save});

  final Widget discard;
  final Widget save;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final buttons = [discard, const SizedBox(width: 4), save];
    final phone = isPhoneLayout(context);
    final note = Row(
      children: [
        Icon(Icons.circle, size: 8, color: colors.warning),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            l10n.unsavedChangesOthersStill,
            style: context.text.timestamp.copyWith(color: colors.warning),
          ),
        ),
        if (!phone) ...buttons,
      ],
    );
    if (!phone) return note;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        note,
        Row(mainAxisAlignment: MainAxisAlignment.end, children: buttons),
      ],
    );
  }
}
