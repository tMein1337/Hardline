// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

/// What the composer's next send is about, beyond being a new message.
///
/// Held per room, outside the composer, for the same reason the draft is (see
/// `message_drafts.dart`): the composer's `State` is torn down far more often
/// than anybody would call "leaving the room", and a reply that silently
/// turned into an ordinary message on the way back from settings would be a
/// message sent to the wrong context.
@immutable
sealed class ComposerTarget {
  const ComposerTarget(this.event);

  /// The message this is about — always the *original* event, never the
  /// display copy an edit produces, because relations point at the original
  /// event id.
  final Event event;
}

/// The next message answers [event].
class ReplyTarget extends ComposerTarget {
  const ReplyTarget(
    super.event, {
    this.automatic = false,
    this.restored = false,
  });

  /// Whether a jump or the search preview set this up, rather than somebody
  /// choosing to reply.
  final bool automatic;

  /// Whether it came back after a send that did not happen: nobody asked for
  /// the caret then.
  final bool restored;
}

/// The next send replaces the text of [event], which is ours.
class EditTarget extends ComposerTarget {
  const EditTarget(super.event, {required this.text});

  /// What the message says now — the newest edit's text, which is what the
  /// composer starts from.
  final String text;
}

class ComposerTargets extends Notifier<Map<String, ComposerTarget>> {
  @override
  Map<String, ComposerTarget> build() => const {};

  /// Answers [event] from the composer [scope] — the room's own by default,
  /// see [composerScopeKey].
  void replyTo(Event event, {String? scope, bool automatic = false}) =>
      _set(scope ?? event.roomId!, ReplyTarget(event, automatic: automatic));

  /// Has what comes back to the composer answer [event] again, or nothing if
  /// that is null, unless somebody picked another message meanwhile. What a
  /// jump suggested was not meant for it.
  void replyAgain(Event? event, {required String scope}) {
    final now = state[scope];
    if (now != null && !(now is ReplyTarget && now.automatic)) return;
    if (event == null) {
      clear(scope);
    } else {
      _set(scope, ReplyTarget(event, restored: true));
    }
  }

  /// Starts editing [original], whose current text is [text].
  void edit(Event original, {required String text, String? scope}) =>
      _set(scope ?? original.roomId!, EditTarget(original, text: text));

  /// The message last given up by [giveUp].
  String? givenUp;

  /// As somebody does by hand; [clear] also follows a send.
  void giveUp(String roomId) {
    givenUp = state[roomId]?.event.eventId;
    clear(roomId);
  }

  void clear(String roomId) {
    if (!state.containsKey(roomId)) return;
    state = {...state}..remove(roomId);
  }

  void _set(String roomId, ComposerTarget target) =>
      state = {...state, roomId: target};
}

final composerTargetsProvider =
    NotifierProvider<ComposerTargets, Map<String, ComposerTarget>>(
      ComposerTargets.new,
    );

/// The target for one room, or null for an ordinary message.
final composerTargetProvider = Provider.family<ComposerTarget?, String>(
  (ref, roomId) => ref.watch(composerTargetsProvider)[roomId],
);

/// The key a composer keeps its draft, target, files and poll under.
///
/// The room's own composer uses the room id, as it always has. A thread has a
/// composer of its own, so that answering in a thread never picks up what was
/// half-written for the room, and the other way round.
String composerScopeKey(String roomId, {String? threadRootId}) =>
    threadRootId == null ? roomId : '$roomId\u0000thread\u0000$threadRootId';

/// Whether [scope] is the composer of [roomId] or of one of its threads.
bool isComposerOf(String scope, String roomId) =>
    scope == roomId || scope.startsWith('$roomId\u0000');

/// Marks the messages below it as shown in a thread, so that Reply and Edit
/// on them go to the thread's composer rather than the room's.
class ComposerScope extends InheritedWidget {
  const ComposerScope({
    super.key,
    required this.threadRootId,
    required super.child,
  });

  final String threadRootId;

  /// The thread the messages at [context] are shown in, if any.
  static String? threadOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ComposerScope>()?.threadRootId;

  @override
  bool updateShouldNotify(ComposerScope oldWidget) =>
      threadRootId != oldWidget.threadRootId;
}
