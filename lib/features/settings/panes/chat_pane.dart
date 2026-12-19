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
import '../../../theme/theme_context.dart';
import '../widgets/settings_layout.dart';
import 'link_preview_settings.dart';
import 'chat_floating.dart';
import 'search_settings.dart';
import '../../../l10n/l10n.dart';

/// How the chat panel behaves, as distinct from what it looks like.
///
/// Appearance owns the colours and the type; this owns media, links and the
/// composer. Each section shows what most people change and folds the rest
/// behind a "more" row, as on the design board. Notifications have a page
/// of their own.
class ChatPane extends ConsumerWidget {
  const ChatPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(chatPrefsProvider);
    final controller = ref.read(chatPrefsProvider.notifier);
    Future<void> update(ChatPrefsState Function(ChatPrefsState) change) =>
        controller.update(change);
    final spelling = Speller.system != null;

    Widget card(Key key, List<Widget> children) => SettingsCard(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Column(children: children),
    );

    return SettingsPane(
      title: l10n.chat,
      description: l10n.howFilesMediaLinks,
      aside: const ChatPreviewAside(),
      children: [
        SettingsLabel(l10n.mediaFiles),
        const MediaSettings(),
        const SizedBox(height: 22),
        SettingsLabel(l10n.linkPreviews),
        const LinkPreviewSettings(),
        const SizedBox(height: 14),
        SettingsMore(
          key: const Key('chat_more'),
          label: l10n.templatesWhichSitesHardline,
          children: const [ChatMore()],
        ),
        const SizedBox(height: 22),
        SettingsLabel(l10n.messages),
        card(const Key('settings_chat_messages'), [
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
        ]),
        SettingsMore(
          key: const Key('chat_messages_more'),
          label: kIsWeb
              ? l10n.chatMessagesMoreWeb
              : spelling
              ? l10n.chatMessagesMore
              : l10n.chatMessagesMoreNoSpelling,
          children: [
            card(const Key('settings_chat_messages_more'), [
              SettingsSwitchTile(
                key: const Key('settings_keep_drafts'),
                value: prefs.keepDrafts,
                title: l10n.keepWhatIHave,
                subtitle: l10n.keptMemoryUntilHardline,
                details: l10n.halfWrittenMessageStays,
                onChanged: (value) async {
                  await controller.setKeepDrafts(value);
                  // Forgetting what was already kept, rather than leaving
                  // drafts to be restored by a composer that has been told
                  // not to save any. Otherwise switching this off appears to
                  // do nothing until each room has been visited once more.
                  if (!value) {
                    ref.read(messageDraftsProvider.notifier).clearAll();
                  }
                },
              ),
              SettingsSwitchTile(
                key: const Key('settings_show_deleted'),
                value: prefs.showDeleted,
                title: l10n.showWhereMessageDeleted,
                subtitle: l10n.offDeletedMessagesDisappear,
                details: l10n.lineSayingMessageDeleted,
                onChanged: controller.setShowDeleted,
              ),
              SettingsSwitchTile(
                key: const Key('settings_pinned_banner'),
                value: prefs.pinnedBanner,
                title: l10n.showPinnedMessagesUnder,
                subtitle: l10n.offPinButtonHeader,
                details: l10n.onePinnedMessageTime,
                onChanged: controller.setPinnedBanner,
              ),
              if (spelling) ...[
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
              // "Open with default app" does not exist in a browser, so
              // neither does a folder to keep what it opened.
              if (!kIsWeb) const KeepOpenedFilesSetting(),
            ]),
          ],
        ),
        const SizedBox(height: 22),
        SettingsLabel(l10n.timeline),
        card(const Key('settings_timeline'), [
          SettingsSwitchTile(
            key: const Key('settings_24_hour'),
            value: prefs.use24HourClock,
            title: l10n.useHourClock,
            subtitle: prefs.use24HourClock ? '14:03' : '2:03 PM',
            onChanged: (value) =>
                update((p) => p.copyWith(use24HourClock: value)),
          ),
        ]),
        SettingsMore(
          key: const Key('chat_timeline_more'),
          label: l10n.chatTimelineMore,
          children: [
            card(const Key('settings_timeline_more'), [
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
            ]),
          ],
        ),
        const SizedBox(height: 22),
        SettingsLabel(l10n.readReceipts),
        card(const Key('settings_read_receipts'), [
          SettingsSwitchTile(
            key: const Key('settings_public_receipts'),
            value: prefs.publicReceipts,
            title: l10n.sendReadReceipts,
            subtitle: l10n.offOnlyOwnDevices,
            onChanged: (value) =>
                update((p) => p.copyWith(publicReceipts: value)),
          ),
          SettingsSwitchTile(
            key: const Key('settings_show_read_receipts'),
            value: prefs.showReadReceipts,
            title: l10n.showWhoHasRead,
            subtitle: l10n.smallAvatarsEndLast,
            details: l10n.smallAvatarsEndNewest,
            onChanged: controller.setShowReadReceipts,
          ),
        ]),
        const SizedBox(height: 22),
        SettingsLabel(l10n.privacy),
        SettingsMore(
          key: const Key('chat_privacy_more'),
          label: l10n.chatPrivacyMore,
          children: [
            card(const Key('settings_chat_privacy'), [
              SettingsSwitchTile(
                key: const Key('settings_send_typing'),
                value: prefs.sendTyping,
                title: l10n.letOthersSeeWhen,
                onChanged: (value) =>
                    update((p) => p.copyWith(sendTyping: value)),
              ),
              SettingsSwitchTile(
                key: const Key('settings_share_presence'),
                value: prefs.sharePresence,
                title: l10n.shareWhenIAm,
                subtitle: l10n.offAlwaysAppearOffline,
                onChanged: (value) =>
                    update((p) => p.copyWith(sharePresence: value)),
              ),
            ]),
          ],
        ),
        // The index lives in the desktop's database; a browser has none.
        if (!kIsWeb) ...[
          const SizedBox(height: 22),
          SettingsLabel(l10n.search),
          const SearchSettings(),
        ],
        const SizedBox(height: 22),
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
