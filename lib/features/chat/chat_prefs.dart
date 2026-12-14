// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/injected_providers.dart';

/// Not per account: this is about how the composer behaves, not about whose
/// messages are in it.
const _prefsKey = 'chat_prefs_v1';

/// How the chat panel behaves, as distinct from what it contains.
@immutable
class ChatPrefsState {
  const ChatPrefsState({
    this.keepDrafts = true,
    this.notify = true,
    this.notificationPreview = true,
    this.showDeleted = true,
    this.showJoinLeave = true,
    this.showProfileChanges = true,
    this.showHiddenEvents = false,
    this.use24HourClock = true,
    this.ctrlEnterSends = false,
    this.sendTyping = true,
    this.publicReceipts = true,
    this.sharePresence = true,
    this.showFormattingBar = false,
    this.spellCheck = true,
    this.spellCheckLanguage = '',
    this.showReadReceipts = true,
    this.pinnedBanner = true,
  });

  /// Reads what it can and falls back to the default for the rest.
  ///
  /// Note the direction of the fallback differs from `SecurityPrefsState`,
  /// where an unreadable value resolves to the *careful* answer. Nothing here
  /// is a safety question — the careful answer and the useful answer are the
  /// same one, which is to keep what somebody typed.
  factory ChatPrefsState.fromJson(Map<String, Object?> json) {
    bool read(String key, {bool fallback = true}) {
      final value = json[key];
      return value is bool ? value : fallback;
    }

    return ChatPrefsState(
      keepDrafts: read('keepDrafts'),
      notify: read('notify'),
      notificationPreview: read('notificationPreview'),
      showDeleted: read('showDeleted'),
      showJoinLeave: read('showJoinLeave'),
      showProfileChanges: read('showProfileChanges'),
      showHiddenEvents: read('showHiddenEvents', fallback: false),
      use24HourClock: read('use24HourClock'),
      ctrlEnterSends: read('ctrlEnterSends', fallback: false),
      sendTyping: read('sendTyping'),
      publicReceipts: read('publicReceipts'),
      sharePresence: read('sharePresence'),
      showFormattingBar: read('showFormattingBar', fallback: false),
      spellCheck: read('spellCheck'),
      spellCheckLanguage: json['spellCheckLanguage'] is String
          ? json['spellCheckLanguage']! as String
          : '',
      showReadReceipts: read('showReadReceipts'),
      pinnedBanner: read('pinnedBanner'),
    );
  }

  /// Whether unsent message text survives leaving a room and coming back.
  final bool keepDrafts;

  /// Whether new messages raise a desktop notification.
  final bool notify;

  /// Whether that notification shows the text of the message, or only that
  /// there is one.
  final bool notificationPreview;

  /// Whether a deleted message leaves a "Message deleted" line where it was,
  /// or disappears from the timeline without a trace.
  final bool showDeleted;

  /// Whether the timeline has a row for somebody joining or leaving.
  /// Invites, kicks and bans are always shown: they are somebody's decision.
  final bool showJoinLeave;

  /// Whether the timeline has a row for a member's new name or picture.
  final bool showProfileChanges;

  /// Whether events Hardline does not draw (call memberships, power levels,
  /// unknown types) get a plain row naming their type, as Element's
  /// "Show hidden events" does. For looking into a room, not for chatting.
  final bool showHiddenEvents;

  /// `14:03` rather than `2:03 PM`.
  final bool use24HourClock;

  /// Ctrl+Enter sends and Enter starts a new line, instead of the reverse.
  final bool ctrlEnterSends;

  /// Whether others see "… is typing".
  final bool sendTyping;

  /// Whether read receipts are public (`m.read`) or only for this account's
  /// own devices (`m.read.private`). Unread counts work either way.
  final bool publicReceipts;

  /// Whether the server may tell others this account is online.
  final bool sharePresence;

  /// Whether the composer shows its row of formatting buttons. Toggled from
  /// the composer itself.
  final bool showFormattingBar;

  /// Whether the composer underlines misspelt words, where the system has a
  /// spell checker Hardline can ask (Windows, macOS).
  final bool spellCheck;

  /// The language to check in, as a tag such as `de-DE`. Empty for the
  /// system's own language.
  final String spellCheckLanguage;

  /// Whether the timeline shows who has read up to which message, as small
  /// avatars at the end of the row.
  ///
  /// Only about what is *shown*. Whether Hardline sends receipts of its own is
  /// a separate question, and this does not change it.
  final bool showReadReceipts;

  /// Whether a room's pinned messages are named in a strip under its header.
  /// Off, they are still pinned, and still listed from a button in the header.
  final bool pinnedBanner;

  ChatPrefsState copyWith({
    bool? keepDrafts,
    bool? notify,
    bool? notificationPreview,
    bool? showDeleted,
    bool? showJoinLeave,
    bool? showProfileChanges,
    bool? showHiddenEvents,
    bool? use24HourClock,
    bool? ctrlEnterSends,
    bool? sendTyping,
    bool? publicReceipts,
    bool? sharePresence,
    bool? showFormattingBar,
    bool? spellCheck,
    String? spellCheckLanguage,
    bool? showReadReceipts,
    bool? pinnedBanner,
  }) => ChatPrefsState(
    keepDrafts: keepDrafts ?? this.keepDrafts,
    notify: notify ?? this.notify,
    notificationPreview: notificationPreview ?? this.notificationPreview,
    showDeleted: showDeleted ?? this.showDeleted,
    showJoinLeave: showJoinLeave ?? this.showJoinLeave,
    showProfileChanges: showProfileChanges ?? this.showProfileChanges,
    showHiddenEvents: showHiddenEvents ?? this.showHiddenEvents,
    use24HourClock: use24HourClock ?? this.use24HourClock,
    ctrlEnterSends: ctrlEnterSends ?? this.ctrlEnterSends,
    sendTyping: sendTyping ?? this.sendTyping,
    publicReceipts: publicReceipts ?? this.publicReceipts,
    sharePresence: sharePresence ?? this.sharePresence,
    showFormattingBar: showFormattingBar ?? this.showFormattingBar,
    spellCheck: spellCheck ?? this.spellCheck,
    spellCheckLanguage: spellCheckLanguage ?? this.spellCheckLanguage,
    showReadReceipts: showReadReceipts ?? this.showReadReceipts,
    pinnedBanner: pinnedBanner ?? this.pinnedBanner,
  );

  Map<String, Object?> toJson() => {
    'keepDrafts': keepDrafts,
    'notify': notify,
    'notificationPreview': notificationPreview,
    'showDeleted': showDeleted,
    'showJoinLeave': showJoinLeave,
    'showProfileChanges': showProfileChanges,
    'showHiddenEvents': showHiddenEvents,
    'use24HourClock': use24HourClock,
    'ctrlEnterSends': ctrlEnterSends,
    'sendTyping': sendTyping,
    'publicReceipts': publicReceipts,
    'sharePresence': sharePresence,
    'showFormattingBar': showFormattingBar,
    'spellCheck': spellCheck,
    'spellCheckLanguage': spellCheckLanguage,
    'showReadReceipts': showReadReceipts,
    'pinnedBanner': pinnedBanner,
  };

  /// What the timeline needs from these, as one comparable value.
  TimelineDisplay get display => (
    showJoinLeave: showJoinLeave,
    showProfileChanges: showProfileChanges,
    showHiddenEvents: showHiddenEvents,
    use24HourClock: use24HourClock,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatPrefsState && mapEquals(toJson(), other.toJson());

  @override
  int get hashCode => Object.hashAll(toJson().values);
}

/// Which rows the timeline draws, and how it writes the time.
typedef TimelineDisplay = ({
  bool showJoinLeave,
  bool showProfileChanges,
  bool showHiddenEvents,
  bool use24HourClock,
});

/// The defaults, for code that builds a timeline without the prefs.
const kDefaultTimelineDisplay = (
  showJoinLeave: true,
  showProfileChanges: true,
  showHiddenEvents: false,
  use24HourClock: true,
);

class ChatPrefsController extends Notifier<ChatPrefsState> {
  @override
  ChatPrefsState build() {
    final raw = ref.watch(prefsProvider).getString(_prefsKey);
    if (raw == null) return const ChatPrefsState();
    try {
      return ChatPrefsState.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } catch (error, stack) {
      debugPrint('Ignoring unreadable chat prefs: $error\n$stack');
      return const ChatPrefsState();
    }
  }

  Future<void> setKeepDrafts(bool keep) =>
      _persist(state.copyWith(keepDrafts: keep));

  Future<void> setNotify(bool notify) =>
      _persist(state.copyWith(notify: notify));

  Future<void> setNotificationPreview(bool preview) =>
      _persist(state.copyWith(notificationPreview: preview));

  Future<void> setShowDeleted(bool show) =>
      _persist(state.copyWith(showDeleted: show));

  Future<void> update(ChatPrefsState Function(ChatPrefsState) change) =>
      _persist(change(state));

  Future<void> setShowReadReceipts(bool show) =>
      _persist(state.copyWith(showReadReceipts: show));
  Future<void> setPinnedBanner(bool shown) =>
      _persist(state.copyWith(pinnedBanner: shown));

  Future<void> _persist(ChatPrefsState next) async {
    state = next;
    await ref
        .read(prefsProvider)
        .setString(_prefsKey, jsonEncode(next.toJson()));
  }
}

final chatPrefsProvider = NotifierProvider<ChatPrefsController, ChatPrefsState>(
  ChatPrefsController.new,
);
