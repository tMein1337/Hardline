// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../chat/chat_prefs.dart';
import '../../chat/message_drafts.dart';
import '../../chat/packs/pack_editor.dart';
import '../../chat/packs/pack_store.dart';
import '../../chat/spellcheck/spell_check.dart';
import '../../../theme/app_layout.dart';
import '../../../theme/theme_context.dart';
import '../widgets/settings_layout.dart';
import 'keyword_settings.dart';
import 'quiet_hours_settings.dart';
import 'link_preview_settings.dart';
import 'chat_floating.dart';
import 'search_settings.dart';
import '../../../l10n/l10n.dart';

/// How the chat panel behaves, as distinct from what it looks like.
///
/// Appearance owns the colours and the type; this owns the composer.
class ChatPane extends ConsumerWidget {
  const ChatPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(chatPrefsProvider);
    Future<void> update(ChatPrefsState Function(ChatPrefsState) change) =>
        ref.read(chatPrefsProvider.notifier).update(change);

    final floating = ref.watch(layoutProvider).isFloating;
    return SettingsPane(
      title: l10n.chat,
      description: floating
          ? l10n.howFilesMediaLinks
          : l10n.howMessagesWrittenSent,
      aside: floating ? const ChatPreviewAside() : null,
      children: [
        if (floating) ...[
          SettingsLabel(l10n.mediaFiles),
          const MediaSettings(),
          const SizedBox(height: 22),
          SettingsLabel(l10n.linkPreviews),
          const LinkPreviewSettings(),
          const SizedBox(height: 22),
          SettingsLabel(l10n.more),
          SettingsMore(
            key: Key('chat_more'),
            label: l10n.templatesWhichSitesHardline,
            children: [ChatMore()],
          ),
          const SizedBox(height: 22),
          // The index lives in the desktop's database; a browser has none.
          if (!kIsWeb) ...[
            SettingsLabel(l10n.search),
            const SearchSettings(),
            const SizedBox(height: 22),
          ],
        ],
        SettingsLabel(l10n.drafts),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: SettingsSwitchTile(
            value: prefs.keepDrafts,
            title: l10n.keepWhatIHave,
            subtitle: l10n.keptMemoryUntilHardline,
            details: l10n.halfWrittenMessageStays,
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
        SettingsLabel(l10n.deletedMessages),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: SettingsSwitchTile(
            key: const Key('settings_show_deleted'),
            value: prefs.showDeleted,
            title: l10n.showWhereMessageDeleted,
            subtitle: l10n.offDeletedMessagesDisappear,
            details: l10n.lineSayingMessageDeleted,
            onChanged: (value) =>
                ref.read(chatPrefsProvider.notifier).setShowDeleted(value),
          ),
        ),
        SettingsLabel(l10n.pinnedMessages),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: SettingsSwitchTile(
            key: const Key('settings_pinned_banner'),
            value: prefs.pinnedBanner,
            title: l10n.showPinnedMessagesUnder,
            subtitle: l10n.offPinButtonHeader,
            details: l10n.onePinnedMessageTime,
            onChanged: (value) =>
                ref.read(chatPrefsProvider.notifier).setPinnedBanner(value),
          ),
        ),
        SettingsLabel(l10n.notifications),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Column(
            children: [
              SettingsSwitchTile(
                key: const Key('settings_notify'),
                value: prefs.notify,
                title: l10n.showDesktopNotifications,
                subtitle: l10n.mentionsDirectMessagesRooms,
                details: l10n.messagesNotificationSettingsServer,
                onChanged: (value) =>
                    ref.read(chatPrefsProvider.notifier).setNotify(value),
              ),
              SettingsSwitchTile(
                key: const Key('settings_notification_preview'),
                value: prefs.notificationPreview,
                title: l10n.showMessageTextNotifications,
                subtitle: l10n.offOnlyWhoWrote,
                details: l10n.offNotificationSaysOnly,
                onChanged: prefs.notify
                    ? (value) => ref
                          .read(chatPrefsProvider.notifier)
                          .setNotificationPreview(value)
                    : null,
              ),
              const KeywordSettings(),
              const QuietHoursSettings(),
            ],
          ),
        ),
        SettingsLabel(l10n.emojiStickers),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: SettingsRow(
            title: l10n.ownPack,
            subtitle: l10n.customEmojiStickersGo,
            trailing: OutlinedButton(
              key: const Key('settings_edit_user_pack'),
              onPressed: () => showPackEditor(
                context,
                pack: const PackRef.user(),
                title: l10n.emojiStickers2,
              ),
              child: Text(l10n.edit2),
            ),
          ),
        ),
        if (Speller.system != null) ...[
          SettingsLabel(l10n.spelling),
          SettingsCard(
            key: const Key('settings_spelling'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Column(
              children: [
                SettingsSwitchTile(
                  key: const Key('settings_spell_check'),
                  value: prefs.spellCheck,
                  title: l10n.underlineMisspeltWords,
                  subtitle: l10n.usesSystemSDictionaries,
                  onChanged: (value) =>
                      update((p) => p.copyWith(spellCheck: value)),
                ),
                if (prefs.spellCheck)
                  _SpellingLanguage(
                    selected: prefs.spellCheckLanguage,
                    onChanged: (tag) =>
                        update((p) => p.copyWith(spellCheckLanguage: tag)),
                  ),
              ],
            ),
          ),
        ],
        SettingsLabel(l10n.timeline),
        SettingsCard(
          key: const Key('settings_timeline'),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Column(
            children: [
              SettingsSwitchTile(
                key: const Key('settings_show_join_leave'),
                value: prefs.showJoinLeave,
                title: l10n.showPeopleJoiningLeaving,
                subtitle: l10n.invitesKicksBansAlways,
                onChanged: (value) =>
                    update((p) => p.copyWith(showJoinLeave: value)),
              ),
              SettingsSwitchTile(
                key: const Key('settings_show_profile_changes'),
                value: prefs.showProfileChanges,
                title: l10n.showNamePictureChanges,
                onChanged: (value) =>
                    update((p) => p.copyWith(showProfileChanges: value)),
              ),
              SettingsSwitchTile(
                key: const Key('settings_show_hidden_events'),
                value: prefs.showHiddenEvents,
                title: l10n.showHiddenEvents,
                subtitle: l10n.everythingRoomHoldsDeleted,
                onChanged: (value) =>
                    update((p) => p.copyWith(showHiddenEvents: value)),
              ),
              SettingsSwitchTile(
                key: const Key('settings_24_hour'),
                value: prefs.use24HourClock,
                title: l10n.useHourClock,
                subtitle: prefs.use24HourClock ? '14:03' : '2:03 PM',
                onChanged: (value) =>
                    update((p) => p.copyWith(use24HourClock: value)),
              ),
              SettingsSwitchTile(
                key: const Key('settings_ctrl_enter'),
                value: prefs.ctrlEnterSends,
                title: l10n.sendCtrlEnter,
                subtitle: prefs.ctrlEnterSends
                    ? l10n.enterStartsNewLine
                    : l10n.offEnterSendsShift,
                onChanged: (value) =>
                    update((p) => p.copyWith(ctrlEnterSends: value)),
              ),
            ],
          ),
        ),
        SettingsLabel(l10n.privacy),
        SettingsCard(
          key: const Key('settings_chat_privacy'),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Column(
            children: [
              SettingsSwitchTile(
                key: const Key('settings_send_typing'),
                value: prefs.sendTyping,
                title: l10n.letOthersSeeWhen,
                onChanged: (value) =>
                    update((p) => p.copyWith(sendTyping: value)),
              ),
              SettingsSwitchTile(
                key: const Key('settings_public_receipts'),
                value: prefs.publicReceipts,
                title: l10n.sendReadReceipts,
                subtitle: l10n.offOnlyOwnDevices,
                onChanged: (value) =>
                    update((p) => p.copyWith(publicReceipts: value)),
              ),
              SettingsSwitchTile(
                key: const Key('settings_share_presence'),
                value: prefs.sharePresence,
                title: l10n.shareWhenIAm,
                subtitle: l10n.offAlwaysAppearOffline,
                onChanged: (value) =>
                    update((p) => p.copyWith(sharePresence: value)),
              ),
            ],
          ),
        ),
        SettingsLabel(l10n.readReceipts),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: SettingsSwitchTile(
            key: const Key('settings_show_read_receipts'),
            value: prefs.showReadReceipts,
            title: l10n.showWhoHasRead,
            subtitle: l10n.smallAvatarsEndLast,
            details: l10n.smallAvatarsEndNewest,
            onChanged: (value) =>
                ref.read(chatPrefsProvider.notifier).setShowReadReceipts(value),
          ),
        ),
      ],
    );
  }
}

/// Which language the composer is checked in: the system's, or one the
/// system has a dictionary for.
class _SpellingLanguage extends StatefulWidget {
  const _SpellingLanguage({required this.selected, required this.onChanged});

  final String selected;
  final ValueChanged<String> onChanged;

  @override
  State<_SpellingLanguage> createState() => _SpellingLanguageState();
}

class _SpellingLanguageState extends State<_SpellingLanguage> {
  late final Future<List<String>> _languages =
      Speller.system?.languages().catchError((Object _) => <String>[]) ??
      Future.value(const <String>[]);

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return FutureBuilder<List<String>>(
      future: _languages,
      builder: (context, snapshot) {
        final tags = [...?snapshot.data]..sort();
        if (widget.selected.isNotEmpty && !tags.contains(widget.selected)) {
          tags.insert(0, widget.selected);
        }
        Widget label(String text) => Text(
          text,
          style: context.text.messageBody,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
          child: SettingsRow(
            title: l10n.language,
            trailing: SizedBox(
              width: 200,
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  key: const Key('settings_spell_language'),
                  isExpanded: true,
                  dropdownColor: colors.floatingSurface,
                  value: widget.selected,
                  items: [
                    DropdownMenuItem(
                      value: '',
                      child: label(
                        l10n.systemSystemLanguageTag(systemLanguageTag()),
                      ),
                    ),
                    for (final tag in tags)
                      DropdownMenuItem(value: tag, child: label(tag)),
                  ],
                  onChanged: (tag) => widget.onChanged(tag ?? ''),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
