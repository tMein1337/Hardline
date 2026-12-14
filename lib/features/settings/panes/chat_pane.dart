// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../chat/chat_prefs.dart';
import '../../chat/message_drafts.dart';
import '../../../theme/app_layout.dart';
import '../widgets/settings_layout.dart';
import 'keyword_settings.dart';
import 'link_preview_settings.dart';
import 'chat_floating.dart';
import 'search_settings.dart';

/// How the chat panel behaves, as distinct from what it looks like.
///
/// Appearance owns the colours and the type; this owns the composer.
class ChatPane extends ConsumerWidget {
  const ChatPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(chatPrefsProvider);

    final floating = ref.watch(layoutProvider).isFloating;
    return SettingsPane(
      title: 'Chat',
      description: floating
          ? 'How files, media and links show up in the timeline.'
          : 'How messages are written, sent and announced.',
      aside: floating ? const ChatPreviewAside() : null,
      children: [
        if (floating) ...[
          const SettingsLabel('Media and files'),
          const MediaSettings(),
          const SizedBox(height: 22),
          const SettingsLabel('Link previews'),
          const LinkPreviewSettings(),
          const SizedBox(height: 22),
          const SettingsLabel('More'),
          const SettingsMore(
            key: Key('chat_more'),
            label: 'Templates and which sites Hardline may contact itself',
            children: [ChatMore()],
          ),
          const SizedBox(height: 22),
          const SettingsLabel('Search'),
          const SearchSettings(),
          const SizedBox(height: 22),
        ],
        const SettingsLabel('Drafts'),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: SettingsSwitchTile(
            value: prefs.keepDrafts,
            title: 'Keep what I have typed but not sent',
            subtitle: floating
                ? 'Kept in memory until Hardline closes.'
                : 'A half-written message stays in the box when you open '
                      'settings, join a call, or switch to another channel and come '
                      'back. Drafts are held in memory only and do not survive '
                      'closing the app.',
            onChanged: (value) async {
              await ref.read(chatPrefsProvider.notifier).setKeepDrafts(value);
              // Forgetting what was already kept, rather than leaving drafts
              // to be restored by a composer that has been told not to save
              // any. Otherwise switching this off appears to do nothing until
              // each room has been visited once more.
              if (!value) ref.read(messageDraftsProvider.notifier).clearAll();
            },
          ),
        ),
        const SettingsLabel('Deleted messages'),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: SettingsSwitchTile(
            key: const Key('settings_show_deleted'),
            value: prefs.showDeleted,
            title: 'Show where a message was deleted',
            subtitle: floating
                ? 'Off: deleted messages disappear without a trace.'
                : 'A line saying "Message deleted", or who removed it and '
                      'why, stays where the message was. Off, deleted '
                      'messages disappear from the timeline without a trace.',
            onChanged: (value) =>
                ref.read(chatPrefsProvider.notifier).setShowDeleted(value),
          ),
        ),
        const SettingsLabel('Pinned messages'),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: SettingsSwitchTile(
            key: const Key('settings_pinned_banner'),
            value: prefs.pinnedBanner,
            title: 'Show pinned messages under the room header',
            subtitle: floating
                ? 'Off: a pin button in the header lists them.'
                : 'One pinned message at a time; clicking it jumps there and '
                      'moves on to the next. Off, a pin button in the header '
                      'lists them instead.',
            onChanged: (value) =>
                ref.read(chatPrefsProvider.notifier).setPinnedBanner(value),
          ),
        ),
        const SettingsLabel('Notifications'),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Column(
            children: [
              SettingsSwitchTile(
                key: const Key('settings_notify'),
                value: prefs.notify,
                title: 'Show desktop notifications',
                subtitle: floating
                    ? 'Mentions, direct messages and rooms you have not muted.'
                    : 'For the messages your notification settings on the '
                          'server say should notify you: mentions, direct messages '
                          'and rooms you have not muted. Not for the room you are '
                          'reading while Hardline is in front.',
                onChanged: (value) =>
                    ref.read(chatPrefsProvider.notifier).setNotify(value),
              ),
              SettingsSwitchTile(
                key: const Key('settings_notification_preview'),
                value: prefs.notificationPreview,
                title: 'Show message text in notifications',
                subtitle: floating
                    ? 'Off: only who wrote and where.'
                    : 'Off, a notification says only who wrote and where. '
                          'Notifications are kept in the system\'s history, '
                          'outside Hardline\'s encryption.',
                onChanged: prefs.notify
                    ? (value) => ref
                          .read(chatPrefsProvider.notifier)
                          .setNotificationPreview(value)
                    : null,
              ),
              const KeywordSettings(),
            ],
          ),
        ),
        const SettingsLabel('Read receipts'),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: SettingsSwitchTile(
            key: const Key('settings_show_read_receipts'),
            value: prefs.showReadReceipts,
            title: "Show who has read what",
            subtitle: floating
                ? 'Small avatars at the end of the last message each person '
                      'has read.'
                : 'Small avatars at the end of the newest message each person '
                      'has read, with names and times when you point at them. '
                      'This only changes what you see; it does not stop others '
                      'from seeing what you have read.',
            onChanged: (value) =>
                ref.read(chatPrefsProvider.notifier).setShowReadReceipts(value),
          ),
        ),
      ],
    );
  }
}
