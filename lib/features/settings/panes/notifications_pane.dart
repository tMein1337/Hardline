// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/time_format.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../chat/chat_prefs.dart';
import '../../notifications/quiet_hours.dart';
import '../../notifications/web_push.dart';
import '../../notifications/widgets/push_switches.dart';
import '../../phone/phone_layout.dart';
import '../widgets/settings_layout.dart';
import 'keyword_settings.dart';
import 'quiet_hours_settings.dart';

/// What reaches you outside the open room: desktop notifications, keywords
/// that count as a mention, and quiet hours. Per-room levels stay in the
/// room's own menu.
///
/// In a browser push notifications take the place of the desktop ones, where
/// the server offers them. Quiet hours do not hold pushes back, so there, as on
/// a phone, the device's own are named instead. Ones that are on stay, to be
/// turned off.
class NotificationsPane extends ConsumerWidget {
  const NotificationsPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(chatPrefsProvider);
    final controller = ref.read(chatPrefsProvider.notifier);
    final push = ref.watch(webPushProvider);
    final hasPush = push.status != WebPushStatus.unavailable;
    final phone = isPhoneLayout(context);
    final quietHours =
        !(hasPush || phone) ||
        ref.watch(quietHoursProvider.select((quiet) => quiet.enabled));
    final note = context.text.timestamp.copyWith(
      color: context.colors.textMuted,
      height: 1.6,
    );

    return SettingsPane(
      title: l10n.notifications,
      description: l10n.notificationsDescription,
      aside: kIsWeb || hasPush ? null : const _NotificationPreview(),
      children: [
        if (hasPush) ...[
          SettingsLabel(l10n.pushOnThis(push.device.name)),
          const PushSwitches(),
          const SizedBox(height: 22),
        ] else if (!kIsWeb) ...[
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
        ],
        SettingsLabel(l10n.keywords),
        const SettingsCard(
          key: Key('settings_notifications_keywords'),
          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: KeywordSettings(),
        ),
        if (hasPush) ...[
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              l10n.pushKeywordsEncrypted(push.device.name),
              style: note,
            ),
          ),
        ],
        if (quietHours) ...[
          const SizedBox(height: 22),
          SettingsLabel(l10n.quietHours),
          const SettingsCard(
            key: Key('settings_notifications_quiet_hours'),
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: QuietHoursSettings(),
          ),
        ],
        const SizedBox(height: 14),
        Text(
          phone ? l10n.notificationsPerRoomPhone : l10n.notificationsPerRoom,
          style: note,
        ),
        if (hasPush) ...[
          const SizedBox(height: 6),
          Text(l10n.pushQuietTimes(push.device.name), style: note),
        ],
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
