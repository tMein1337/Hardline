// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../voice/call_controller_provider.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/providers/own_profile_provider.dart';
import '../../theme/theme_context.dart';
import '../accounts/account_actions.dart';
import '../accounts/account_entry.dart';
import '../accounts/active_client.dart';
import '../common/mx_avatar.dart';
import '../settings/encryption/sign_out_keys_dialog.dart';
import '../settings/settings_screen.dart';
import '../settings/settings_section.dart';
import '../settings/sync/settings_sync_ui.dart';
import '../shell/floating/floating_card.dart';
import '../shell/floating/user_card.dart';
import '../../l10n/l10n.dart';
import 'still_backdrop.dart';
import '../common/emoji_text.dart';

/// The You tab: your profile, then the settings pages a browser has, and
/// signing out at the end.
class PhoneYouTab extends ConsumerWidget {
  const PhoneYouTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final userId = ref.watch(ownUserIdProvider);
    final profile = ref.watch(ownProfileProvider).value;
    final name = profile?.displayName ?? localpartOf(userId);
    final plain = ref.watch(plainBackdropProvider);
    final bottom = MediaQuery.paddingOf(context).bottom;

    return ListView(
      key: const Key('phone_you'),
      padding: EdgeInsets.fromLTRB(12, 16, 12, bottom + 16),
      children: [
        FloatingCard(
          plainBehind: plain,
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              MxAvatar(
                name: name,
                seed: userId,
                mxcUri: profile?.avatarUrl?.toString(),
                size: 56,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    EmojiText(
                      name,
                      style: context.text.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      userId,
                      style: context.text.timestamp,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    const OwnStatusButton(),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        FloatingCard(
          plainBehind: plain,
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              for (final section in SettingsSection.shown)
                _Row(
                  key: Key('phone_settings_${section.name}'),
                  icon: section.icon,
                  label: section.label,
                  onTap: () => SettingsScreen.open(context, section: section),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        FloatingCard(
          plainBehind: plain,
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: _Row(
            key: const Key('phone_sign_out'),
            icon: Icons.logout,
            label: l10n.logOut,
            color: colors.danger,
            onTap: () async {
              // Before any wait: a wider window replaces this page.
              final navigator = Navigator.of(context);
              final actions = ref.read(accountActionsProvider.notifier);
              final client = ref.read(clientProvider);
              final call = ref.read(callControllerProvider);
              final storageKey = ref.read(activeClientProvider).storageKey;
              final confirmKeys = confirmKeysFrom(
                context,
                gather: (client) => actions.gatherKeys(client, storageKey),
              );
              final choice = await askSignOut(context, ref, userId: userId);
              if (choice == null || !await confirmKeys(client)) return;
              if (!navigator.mounted) return;
              await signOutKeeping(
                navigator.context,
                inCall: call.isInCall,
                account: userId,
                keep: choice.keepSettings,
                signOut: ({required keepSettings}) => actions.signOutActive(
                  keepSettings: keepSettings,
                  keysConfirmed: true,
                  storageKey: storageKey,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fg = color ?? colors.textPrimary;
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 50,
        child: Row(
          children: [
            const SizedBox(width: 16),
            Icon(icon, size: 20, color: color ?? colors.textMuted),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: context.text.channelName.copyWith(color: fg),
              ),
            ),
            if (color == null)
              Icon(Icons.chevron_right, size: 20, color: colors.textFaint),
            const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }
}
