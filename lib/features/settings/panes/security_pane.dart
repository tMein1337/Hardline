// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../accounts/account_settings_store.dart';
import '../../chat/widgets/link_confirmation.dart';
import '../device_encryption.dart';
import '../security_prefs.dart';
import '../widgets/passphrase_prompt.dart';
import '../widgets/settings_layout.dart';
import '../../../l10n/l10n.dart';

/// The safeguards that stand between a stray click and something leaving the
/// app, and the lock on what it has already written down.
///
/// Separate from the sessions pane, which is about *this account* — its devices,
/// its keys, who is verified. Everything here is about this installation and
/// applies whoever is signed in.
class SecurityPane extends ConsumerWidget {
  const SecurityPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(securityPrefsProvider);
    if (context.shapes.floating) return _floating(context, ref, prefs);

    return SettingsPane(
      title: l10n.security,
      description: l10n.howCarefulAppThings,
      children: [
        SettingsLabel(l10n.links),
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsSwitchTile(
                contentPadding: EdgeInsets.zero,
                value: prefs.confirmLinks,
                title: l10n.askBeforeOpeningLink,
                subtitle: l10n.showsWhereLinkGoes,
                details: l10n.linkRoomMessageAlreadyOpens,
                onChanged: (value) => ref
                    .read(securityPrefsProvider.notifier)
                    .setConfirmLinks(value),
              ),
              if (prefs.confirmLinks) const _TrustedSites(),
            ],
          ),
        ),
        // A browser's store is IndexedDB, which this cannot encrypt.
        if (!kIsWeb) ...[
          const SizedBox(height: 32),
          SettingsLabel(l10n.dataDevice),
          const _DeviceEncryptionCard(),
          const _Leftovers(),
        ],
      ],
    );
  }

  /// The design's Security page: two switches with their details behind
  /// "more" rows, and the link prompt as it will look on the right.
  Widget _floating(
    BuildContext context,
    WidgetRef ref,
    SecurityPrefsState prefs,
  ) {
    return SettingsPane(
      title: l10n.security,
      floatingDescription: false,
      aside: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsLabel(l10n.whatWillSee),
          LinkPromptCard(
            url: Uri.parse('https://example.net/invite?ref=hardline-dev'),
          ),
        ],
      ),
      children: [
        SettingsLabel(l10n.links),
        SettingsToggleRow(
          key: const Key('security_confirm_links'),
          value: prefs.confirmLinks,
          title: l10n.askBeforeOpeningLink,
          subtitle: l10n.showsWhereLinkGoes,
          details: l10n.linkRoomMessageAlreadyOpens,
          onChanged: (value) =>
              ref.read(securityPrefsProvider.notifier).setConfirmLinks(value),
        ),
        if (prefs.confirmLinks) const _TrustedSites(),
        if (!kIsWeb) ...[
          const SizedBox(height: 22),
          SettingsLabel(l10n.dataDevice),
          const _DeviceEncryptionCard(),
          const _Leftovers(),
        ],
      ],
    );
  }
}

/// Settings that signed-out accounts left on this computer: kept on purpose
/// (encrypted), or plain from before signing out deleted them. Only shown
/// when there are any.
class _Leftovers extends ConsumerWidget {
  const _Leftovers();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(leftoversProvider);
    if (items.isEmpty) return const SizedBox.shrink();
    final prefs = ref.read(prefsProvider);

    Future<void> delete(Iterable<Leftover> which) async {
      for (final item in which) {
        await deleteAccountSettings(prefs, item.userId);
      }
      ref.invalidate(leftoversProvider);
    }

    return Column(
      key: const Key('security_leftovers'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 22),
        SettingsLabel(l10n.signedOutAccounts),
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final item in items)
                SettingsRow(
                  title: item.userId,
                  subtitle: item.encrypted
                      ? l10n.settingsKeptEncrypted
                      : l10n.settingsLeftPlain,
                  trailing: TextButton(
                    key: Key('leftover_delete_${item.userId}'),
                    onPressed: () => delete([item]),
                    child: Text(l10n.delete),
                  ),
                ),
              if (items.length > 1)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: const Key('leftovers_delete_all'),
                    onPressed: () => delete(items),
                    child: Text(
                      l10n.deleteAll,
                      style: TextStyle(color: context.colors.danger),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Sites whose links open without asking, added with “Always open” in the
/// link dialog. Folded away, since the list can grow long.
class _TrustedSites extends ConsumerStatefulWidget {
  const _TrustedSites();

  @override
  ConsumerState<_TrustedSites> createState() => _TrustedSitesState();
}

class _TrustedSitesState extends ConsumerState<_TrustedSites> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final sites = ref.watch(securityPrefsProvider).trustedSites.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (context.shapes.floating)
          SettingsMoreHeader(
            tapKey: const Key('security_trusted_sites'),
            open: _open,
            label: l10n.sitesOpenWithoutAsking(sites.length),
            onTap: () => setState(() => _open = !_open),
          )
        else
          TextButton.icon(
            key: const Key('security_trusted_sites'),
            style: TextButton.styleFrom(alignment: Alignment.centerLeft),
            onPressed: () => setState(() => _open = !_open),
            icon: Icon(
              _open ? Icons.expand_less : Icons.expand_more,
              size: 18,
              color: colors.textMuted,
            ),
            label: Text(
              l10n.sitesOpenWithoutAsking(sites.length),
              style: context.text.subtitle.copyWith(color: colors.textMuted),
            ),
          ),
        if (_open && sites.isEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 12, bottom: 8),
            child: Text(l10n.noneYetUseAlways, style: context.text.timestamp),
          ),
        if (_open)
          for (final MapEntry(key: site, value: added) in sites)
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: SettingsRow(
                title: site,
                subtitle: _added(added),
                trailing: TextButton(
                  key: Key('security_forget_$site'),
                  onPressed: () =>
                      ref.read(securityPrefsProvider.notifier).forgetSite(site),
                  child: Text(l10n.remove),
                ),
              ),
            ),
      ],
    );
  }

  static String _added(int millis) {
    final d = DateTime.fromMillisecondsSinceEpoch(millis);
    final months = [
      l10n.jan, l10n.feb, l10n.mar, l10n.apr, l10n.may, l10n.jun, //
      l10n.jul, l10n.aug, l10n.sep, l10n.oct, l10n.nov, l10n.dec,
    ];
    return l10n.addedDayMonthYear(d.day, months[d.month - 1], d.year);
  }
}

/// Encrypting the sqlite stores this installation keeps.
class _DeviceEncryptionCard extends ConsumerWidget {
  const _DeviceEncryptionCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(deviceEncryptionEnabledProvider);
    final systemKey = ref.watch(storesUseSystemKeyProvider);
    final status = ref.watch(deviceEncryptionProvider);
    final controller = ref.read(deviceEncryptionProvider.notifier);

    final floating = context.shapes.floating;
    final onToggle = status.busy
        ? null
        : (bool value) => value
              ? _enable(context, controller)
              : _disable(context, ref, controller);
    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (floating)
            SettingsToggleRow(
              key: const Key('security_device_encryption'),
              value: enabled,
              title: l10n.encryptDataStoredDevice,
              subtitle: enabled
                  ? l10n.appliesEveryAccountComputer
                  : systemKey
                  ? l10n.appliesEveryAccountSystemKey
                  : l10n.appliesEveryAccountComputerRight,
              onChanged: onToggle,
            )
          else
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: enabled,
              title: Text(
                l10n.encryptDataStoredDevice,
                style: context.text.messageBody,
              ),
              // Stays on the page: it reports the current state rather than
              // explaining the control, which is the row's whole point.
              subtitle: Text(
                enabled
                    ? l10n.hardlineAsksPassphraseEach
                    : systemKey
                    ? l10n.appliesEveryAccountSystemKey
                    : l10n.messagesEncryptionKeysAccess,
                style: context.text.timestamp,
              ),
              onChanged: status.busy
                  ? null
                  : (value) => value
                        ? _enable(context, controller)
                        : _disable(context, ref, controller),
            ),

          if (enabled) ...[
            const SettingsDivider(),
            SettingsRow(
              title: l10n.passphrase,
              subtitle: l10n.changingReEncryptsEvery,
              trailing: TextButton(
                onPressed: status.busy
                    ? null
                    : () => _change(context, controller),
                child: Text(l10n.change2),
              ),
            ),
          ],

          if (status.busy) ...[
            const SettingsDivider(),
            Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    status.message ?? l10n.working,
                    style: context.text.subtitle,
                  ),
                ),
              ],
            ),
          ],

          if (status.error case final error?) ...[
            const SettingsDivider(),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 16,
                  color: context.colors.danger,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    error,
                    style: context.text.subtitle.copyWith(
                      color: context.colors.danger,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: controller.dismissError,
                  child: Text(l10n.dismiss),
                ),
              ],
            ),
          ],

          // The honest limits, in the place somebody is deciding whether to
          // trust it: a padlock that is not explained is read as protecting
          // more than it does. One click away rather than on the page.
          if (!floating) const SizedBox(height: 8),
          SettingsMore(
            key: const Key('security_what_this_protects'),
            label: l10n.whatProtects,
            children: [_limits(context)],
          ),
        ],
      ),
    );
  }

  static Widget _limits(BuildContext context) => Text(
    l10n.coversAnotherAccountComputer,
    style: context.text.timestamp.copyWith(
      color: context.colors.textMuted,
      height: 1.6,
    ),
  );

  Future<void> _enable(
    BuildContext context,
    DeviceEncryptionController controller,
  ) async {
    final passphrase = await promptForNewPassphrase(
      context,
      title: l10n.choosePassphrase,
      action: l10n.encrypt,
      explanation: l10n.hardlineWillAskEvery,
    );
    if (passphrase != null) await controller.enable(passphrase);
  }

  Future<void> _change(
    BuildContext context,
    DeviceEncryptionController controller,
  ) async {
    final passphrase = await promptForNewPassphrase(
      context,
      title: l10n.changePassphrase,
      action: l10n.change2,
      explanation: l10n.everyAccountStoredDevice,
    );
    if (passphrase != null) await controller.changePassphrase(passphrase);
  }

  Future<void> _disable(
    BuildContext context,
    WidgetRef ref,
    DeviceEncryptionController controller,
  ) async {
    // Where the system keeps a key, turning the passphrase off goes back to
    // that key rather than to readable files.
    final toSystemKey =
        ref.read(systemKeyProvider) != null || (!kIsWeb && Platform.isWindows);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = dialogContext.colors;
        return AlertDialog(
          backgroundColor: colors.floatingSurface,
          title: Text(
            l10n.stopEncryptingDevice,
            style: dialogContext.text.title,
          ),
          content: SizedBox(
            width: 420,
            child: Text(
              toSystemKey
                  ? l10n.passphraseOffSystemKey
                  : l10n.messagesEncryptionKeysAccessToken,
              style: dialogContext.text.subtitle,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(
                l10n.cancel,
                style: TextStyle(color: colors.textMuted),
              ),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: colors.danger),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(l10n.stopEncrypting),
            ),
          ],
        );
      },
    );
    if (confirmed == true) await controller.disable();
  }
}
