// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/time_format.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../chat/chat_prefs.dart';
import '../../notifications/quiet_hours.dart';
import '../widgets/settings_layout.dart';
import 'keyword_settings.dart';
import 'quiet_hours_settings.dart';

/// What reaches you outside the open room: desktop notifications, keywords
/// that count as a mention, and quiet hours. Per-room levels stay in the
/// room's own menu.
class NotificationsPane extends ConsumerWidget {
  const NotificationsPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(chatPrefsProvider);
    final controller = ref.read(chatPrefsProvider.notifier);
    final note = context.text.timestamp.copyWith(
      color: context.colors.textMuted,
      height: 1.6,
    );

    return SettingsPane(
      title: l10n.notifications,
      description: l10n.notificationsDescription,
      aside: const _NotificationPreview(),
      children: [
        SettingsLabel(l10n.notificationsDesktop),
        SettingsCard(
          key: const Key('settings_notifications_desktop'),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Column(
            children: [
              SettingsSwitchTile(
                key: const Key('settings_notify'),
                value: prefs.notify,
                title: l10n.showDesktopNotifications,
                subtitle: l10n.mentionsDirectMessagesRooms,
                details: l10n.messagesNotificationSettingsServer,
                onChanged: controller.setNotify,
              ),
              SettingsSwitchTile(
                key: const Key('settings_notification_preview'),
                value: prefs.notificationPreview,
                title: l10n.showMessageTextNotifications,
                subtitle: l10n.offOnlyWhoWrote,
                onChanged: prefs.notify
                    ? controller.setNotificationPreview
                    : null,
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        SettingsLabel(l10n.keywords),
        const SettingsCard(
          key: Key('settings_notifications_keywords'),
          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: KeywordSettings(),
        ),
        const SizedBox(height: 22),
        SettingsLabel(l10n.quietHours),
        const SettingsCard(
          key: Key('settings_notifications_quiet_hours'),
          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: QuietHoursSettings(),
        ),
        const SizedBox(height: 14),
        Text(l10n.notificationsPerRoom, style: note),
      ],
    );
  }
}

/// A notification as the current settings would show one, and what quiet
/// hours will do.
class _NotificationPreview extends ConsumerWidget {
  const _NotificationPreview();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(chatPrefsProvider);
    final hours = ref.watch(quietHoursProvider);
    final colors = context.colors;
    final text = context.text;
    final muted = text.timestamp.copyWith(color: colors.textMuted, height: 1.5);

    String clock(Duration time) => formatClockTime(
      DateTime(2000, 1, 1, time.inHours, time.inMinutes % 60),
    );

    Widget card({
      required String title,
      required String body,
      String? tag,
      Color? dot,
      Key? key,
    }) => SettingsAsideCard(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (dot != null) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.messageBody.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.textHeader,
                  ),
                ),
              ),
              if (tag != null) Text(tag, style: muted),
            ],
          ),
          const SizedBox(height: 2),
          Text(body, style: muted),
        ],
      ),
    );

    return Column(
      key: const Key('notifications_preview_aside'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsLabel(l10n.preview),
        if (prefs.notify)
          card(
            key: const Key('notifications_preview_card'),
            title: 'Lena · #general',
            tag: 'Hardline',
            body: prefs.notificationPreview
                ? l10n.notificationsSampleText
                : l10n.newMessage,
          )
        else
          card(
            key: const Key('notifications_preview_none'),
            title: l10n.notificationsNone,
            body: l10n.notificationsNoneBadge,
          ),
        if (hours.enabled) ...[
          const SizedBox(height: 10),
          card(
            key: const Key('notifications_preview_quiet'),
            title: l10n.quietHours,
            dot: colors.warning,
            body: l10n.quietHoursPreview(clock(hours.start), clock(hours.end)),
          ),
        ],
        const SizedBox(height: 10),
        Text(l10n.offNotificationSaysOnly, style: muted),
      ],
    );
  }
}
