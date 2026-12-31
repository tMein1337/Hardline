// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/hardline_client.dart';
import '../../shell/chat_windows.dart';
import '../../shell/split_view.dart';
import '../../shell/window_return.dart';
import '../../voice/push_to_talk_provider.dart';
import '../../rooms/room_list_provider.dart';
import '../../../core/matrix/plain_sends.dart';
import '../../../core/matrix/transfers.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../core/util/display_name.dart';
import '../../../theme/color_slots.dart';
import '../../../theme/theme_context.dart';
import '../../common/mx_avatar.dart';
import '../attachments/attachment_draft_controller.dart';
import '../attachments/attachment_picker_source.dart';
import '../attachments/attachment_staging.dart';
import '../attachments/pending_attachment.dart';
import '../chat_prefs.dart';
import '../composer_format.dart';
import '../jump_answer.dart';
import '../location/geo.dart';
import '../location/location_widgets.dart';
import '../composer_insert.dart';
import '../attachments/attachment_clipboard_source.dart';
import '../polls/poll_block.dart';
import '../polls/poll_draft.dart';
import '../spellcheck/spell_check.dart';
import '../../common/context_card.dart';
import '../../shell/chat_window_scope.dart';
import '../../shell/floating/floating_card.dart';
import 'composer_card.dart';
import 'emoji_picker.dart';
import 'formatting_bar.dart';
import '../../notifications/push_routes.dart';
import '../composer_target.dart';
import '../emoji_data.dart';
import '../emoji_shortcodes.dart';
import '../mention_candidates_provider.dart';
import '../markdown_format.dart';
import '../mentions.dart';
import '../message_content.dart';
import '../message_drafts.dart';
import '../timeline_controller.dart';
import '../typing_notifier.dart';
import '../timeline_provider.dart';
import 'attachment_tray.dart';
import 'paste_attachment_action.dart';
import 'reply_preview.dart';
import 'suggestion_card.dart';
import '../voice_messages/voice_backends.dart';
import '../voice_messages/voice_playback.dart';
import '../voice_messages/voice_recorder_bar.dart';
import '../voice_messages/voice_recording.dart';
import '../../../l10n/l10n.dart';
import '../../phone/phone_layout.dart';
import '../../shell/floating/first_start_tour.dart';
import '../../common/notice.dart';
import '../composer_focus.dart';
import '../../people/encryption_down.dart';
import '../../people/starting_chats.dart';
import '../../common/emoji_text.dart';

/// The message input.
///
/// Enter sends; Shift+Enter inserts a newline. Attachments staged in the tray
/// above go out with the same keystroke, and the typed text becomes their
/// caption.
class MessageComposer extends ConsumerStatefulWidget {
  const MessageComposer({
    super.key,
    required this.roomId,
    required this.roomName,
    this.threadRootId,
    this.autofocus = false,
    this.onAutofocus,
    this.cursor,
    this.tourTarget = false,
    this.jumpAnswers,
    this.focusOnOpen = false,
  });

  /// Where the message list above asks for a jumped-to message to be answered.
  final JumpAnswerLink? jumpAnswers;

  /// Whether this is where a room opened by keyboard is written in, see
  /// [composerFocusProvider].
  final bool focusOnOpen;

  /// Whether the box takes the focus as soon as it appears.
  final bool autofocus;

  /// Called once [autofocus] has been acted on.
  final VoidCallback? onAutofocus;

  /// Where the cursor starts in the draft; at its end when null.
  final TextSelection? cursor;

  /// Whether the first-start tour points at this composer's plus: the room's
  /// own chat, not a thread, a call's chat or a search preview beside it.
  final bool tourTarget;

  final String roomId;
  final String roomName;

  /// The thread this composer writes in; null for the room itself.
  final String? threadRootId;

  @override
  ConsumerState<MessageComposer> createState() => _MessageComposerState();
}

class _MessageComposerState extends ConsumerState<MessageComposer>
    implements JumpAnswerHandler, LiveComposer {
  /// Where this composer's draft, target, files and poll are kept.
  String get _scope =>
      composerScopeKey(widget.roomId, threadRootId: widget.threadRootId);

  final _controller = SpellingController();
  final _focus = FocusNode();
  bool _sending = false;
  bool _hadText = false;
  bool _hadSilentCommand = false;

  TypingNotifier? _typing;

  /// The voice message being recorded here, if any.
  late final VoiceRecording _voice = VoiceRecording(
    createRecorder: ref.read(voiceRecorderFactoryProvider),
    directory: ref.read(voiceTempDirectoryProvider),
    maxLength: ref.read(voiceMaxLengthProvider),
  )..onLimitReached = _voiceAtLimit;

  /// Whether the input row gives way to the recorder.
  bool get _recordingVoice =>
      _voice.isActive ||
      _voice.phase == VoiceRecordingPhase.failed ||
      _waitingVoice != null;

  /// The `@…` being completed, and where it starts in the text.
  ///
  /// Null whenever the popup is closed, which is most of the time.
  ({String query, int start})? _mention;

  /// The same for the `:…` of an emoji. Never open together with [_mention].
  ({String query, int start})? _emoji;

  /// Which suggestion Enter picks. Null for emoji until Tab goes into the list:
  /// before that, Enter sends what was typed.
  int? _suggestionIndex;

  late final _shortcodes = EmojiShortcodeFormatter(
    controller: _controller,
    decorate: (emoji) => withSkinTone(emoji, ref.read(skinToneProvider)),
    candidates: () => ref.read(mentionCandidatesProvider(widget.roomId)),
    reserved: _isRoomEmoticon,
  );

  /// Whether the SDK will send [name] in [text] as an emoticon of the room's
  /// packs, which it does in commands and in the caption of several files.
  /// Files can still be added while the text is typed.
  bool _isRoomEmoticon(String text, String name, {required bool sending}) {
    if (_editing) return false;
    final command = text.startsWith('/') && !text.startsWith('//');
    if (command) {
      if (!markdownCommand.hasMatch(text)) return false;
    } else if (sending &&
        ref.read(roomAttachmentsProvider(_scope)).length < 2) {
      return false;
    }
    final packs = ref
        .read(clientProvider)
        .getRoomById(widget.roomId)
        ?.getImagePacksFlat(ImagePackUsage.emoticon);
    return packs?.values.any((pack) => pack.containsKey(name)) ?? false;
  }

  /// The emoji names kept as text in [_stashedDraft].
  Set<String> _stashedNames = {};

  /// What was in the box before an edit replaced it, given back when the edit
  /// is sent or abandoned. Starting an edit must not cost a half-written
  /// message.
  String? _stashedDraft;

  @override
  void initState() {
    super.initState();
    widget.jumpAnswers?.attach(this);
    _live.all.add(this);
    windowViewId;

    final room = roomToShow(ref.read(clientProvider), widget.roomId);
    if (room != null) {
      _typing = TypingNotifier(
        room,
        enabled: () => ref.read(chatPrefsProvider).sendTyping,
      );
    }

    // The input row and the recorder swap places as recording starts and
    // ends; the recorder bar redraws its own clock.
    var wasRecording = false;
    _voice.addListener(() {
      if (_recordingVoice != wasRecording && mounted) {
        wasRecording = _recordingVoice;
        setState(() {});
      }
    });

    // The floating card's send button and note depend on whether there is
    // text, and on whether it is a command; rebuild when that flips, not on
    // every keystroke.
    _controller.addListener(() {
      // The caret can leave what is being completed without a change to the text.
      if (_mention != null || _emoji != null) _refreshSuggestions();
      final hasText = _controller.text.trim().isNotEmpty;
      final silent = isSilentCommand(_controller.text);
      if (!mounted || hasText == _hadText && silent == _hadSilentCommand) {
        return;
      }
      setState(() {
        _hadText = hasText;
        _hadSilentCommand = silent;
      });
    });

    // Withdrawn on blur as well as on send: leaving the box to read something
    // else is not typing, and the badge would otherwise stand until the
    // server's own timeout.
    _focus.addListener(() {
      _heldKey = null;
      if (_focus.hasFocus) {
        // Held down since it picked in the search card, say: its repeats are
        // not new lines.
        final held = HardwareKeyboard.instance.logicalKeysPressed;
        _pickedWith = const [
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.numpadEnter,
        ].where(held.contains).firstOrNull;
        if (_closedByBlur) _refreshSuggestions();
        _closedByBlur = false;
        return;
      }
      unawaited(_typing?.stop());
      // Its keys go elsewhere now, and a poll above needs the room. Back from
      // another window, the list opens again.
      if (mounted && (_mention != null || _emoji != null)) {
        _closeSuggestions();
        _closedByBlur = true;
      }
    });
    // The field's own autofocus gives way to whatever has the focus already,
    // such as the room's composer when a thread opens beside it.
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (onTop) _focus.requestFocus();
        widget.onAutofocus?.call();
      });
    }
    unawaited(_focusIfAsked());
    // Restores what was typed here before. `ChatPanel` gives this widget a
    // `ValueKey(roomId)`, so `initState` runs once per room rather than the
    // `State` being reused across them — which is what used to carry one
    // room's draft into the next.
    final draft = ref.read(roomDraftProvider(_scope));
    final names = ref.read(keptEmojiNamesProvider)[_scope];
    final target = ref.read(composerTargetProvider(_scope));
    if (target is EditTarget) {
      // Came back mid-edit: the box holds the message being edited, and the
      // draft waits until the edit is done.
      _stashedDraft = draft;
      _stashedNames = {...?names};
      _setText(target.text);
    } else if (draft.isNotEmpty) {
      _shortcodes.kept = {...?names};
      _controller.text = draft;
      final cursor = widget.cursor;
      _controller.selection = cursor != null && cursor.end <= draft.length
          ? cursor
          : TextSelection.collapsed(offset: draft.length);
    }
  }

  /// Takes the caret if the room was opened to write in.
  Future<void> _focusIfAsked() async {
    final request = ref.read(composerFocusProvider);
    if (request == null || request.roomId != widget.roomId) return;
    // By then the search card has handed the focus back, and a pane that was
    // left has dropped it.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted ||
        !widget.focusOnOpen ||
        !identical(ref.read(composerFocusProvider), request)) {
      return;
    }
    // A room in a window of its own is written in there.
    final window = ref
        .read(chatWindowsProvider.notifier)
        .entryFor(widget.roomId);
    if (window?.viewId != windowViewId) return;
    ref.read(composerFocusProvider.notifier).clear();
    // Somebody may have gone to another chat in the meantime.
    final left =
        window == null && ref.read(activeRoomIdProvider) != widget.roomId;
    if (request.stale || left || !onTop) return;
    if (request.unless()) return;
    if (request.returning) {
      // Nobody asked for the note that recording failed to go.
      if (_recordingVoice) return;
      ref.read(composerFocusProvider.notifier).returnedTo = _scope;
    }
    _takeCaret();
  }

  void _takeCaret() {
    // The text field comes back from behind the note that recording failed.
    _voice.dismissError();
    // Asked for while the recorder is in its place, the focus would be taken
    // from wherever it is once the recording ends.
    if (!_recordingVoice) _focus.requestFocus();
  }

  /// Kept for [dispose], which may not use `ref` any more.
  late final _live = ref.read(liveComposersProvider);

  @override
  String get scope => _scope;

  @override
  bool get hasUnsent =>
      _controller.text.trim().isNotEmpty ||
      _voice.isActive ||
      _waitingVoice != null;

  @override
  bool get focused => _focus.hasFocus;

  @override
  void answer(Event? event) {
    if (!onTop) return;
    answerIn(ref, _scope, event);
    _takeCaret();
  }

  @override
  late final int? windowViewId = ChatWindowScope.viewIdOf(context);

  @override
  bool get closing => !(_route?.isActive ?? true);

  /// Whether nothing, such as a dialog, lies over the page this is on.
  bool get onTop => _route?.isCurrent ?? true;

  /// Kept, because [onTop] is also asked while this is being taken down.
  ModalRoute<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  bool get _editing => ref.read(composerTargetProvider(_scope)) is EditTarget;

  /// Whether leaving the room would lose something: a draft is kept, unless
  /// the settings say otherwise, but neither an edit nor a recording, nor
  /// what is being got ready to send.
  bool get _unsaved {
    if (_recordingVoice || _sending || _waitingVoice != null) return true;
    var draft = _controller.text;
    if (ref.read(composerTargetProvider(_scope)) case EditTarget(:final text)) {
      if (_controller.text != text) return true;
      draft = _stashedDraft ?? '';
    }
    return draft.trim().isNotEmpty && !ref.read(chatPrefsProvider).keepDrafts;
  }

  /// Replaces the whole text and puts the caret at the end.
  void _setText(String text) {
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// Swaps the box's contents as an edit starts or ends.
  void _onTargetChanged(ComposerTarget? previous, ComposerTarget? next) {
    if (next is EditTarget && next != previous) {
      if (previous is! EditTarget) {
        _stashedDraft = _controller.text;
        _stashedNames = _shortcodes.kept;
      }
      _shortcodes.kept = {};
      _setText(next.text);
      _refreshSuggestions();
    } else if (previous is EditTarget && next is! EditTarget) {
      final draft = _stashedDraft ?? '';
      _stashedDraft = null;
      _shortcodes.kept = _stashedNames;
      _setText(draft);
      _refreshSuggestions();
      _keepDraft(draft);
    }
    // Choosing "Reply" or "Edit" on a message is a request to type; the caret
    // should already be there.
    // A preview on its way out must not take it, though.
    // Nor one that came back by itself: somebody may be writing elsewhere.
    final restored = next is ReplyTarget && next.restored;
    if (next != null && next != previous && onTop && !restored) {
      _focus.requestFocus();
    }
  }

  /// Held here rather than built inline: a fresh instance on every rebuild
  /// would reset the action's own re-entrancy guard, so a second Ctrl+V while
  /// the first clipboard read is still in flight would stage the image twice.
  late final _pasteAction = PasteAttachmentAction(
    onAttachments: _stageFromClipboard,
  );

  @override
  void dispose() {
    widget.jumpAnswers?.detach(this);
    _live.all.remove(this);
    _voice.dispose();
    unawaited(_typing?.dispose());
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Follows what another composer with the same draft, such as the search
  /// preview's, has typed or sent. Its text would otherwise be there unseen.
  void _onDraftChanged(String? previous, String next) {
    if (!mounted || !ref.read(chatPrefsProvider).keepDrafts) return;
    if (_editing) {
      if (_stashedDraft == (previous ?? '')) _stashedDraft = next;
    } else if (_controller.text == (previous ?? '') &&
        _controller.text != next) {
      _setText(next);
      // It pointed into the old text.
      if (_mention != null) setState(() => _mention = null);
    }
  }

  /// Records the draft, so it survives this widget being taken down.
  ///
  /// Which happens far more often than it looks: joining a call swaps the
  /// conversation out for the grid, and a settings action that invalidates the
  /// account-sync provider rebuilds the whole shell. Neither is navigation the
  /// user would describe as leaving the room.
  void _onChanged(String text, {bool handedOver = false}) {
    _live.touch(windowViewId, handedOver: handedOver);
    _typing?.onChanged(text);
    _refreshSuggestions();
    // The text of a message being edited is not a draft of a new one.
    if (_editing) return;
    _keepDraft(text);
  }

  void _keepDraft(String text) {
    final drafts = ref.read(messageDraftsProvider.notifier);
    // One from before the setting was switched off on another computer is
    // still there. It must not come back once it was changed or deleted.
    if (ref.read(chatPrefsProvider).keepDrafts || drafts.hasDraft(_scope)) {
      drafts.set(_scope, text);
      ref.read(keptEmojiNamesProvider)[_scope] = {..._shortcodes.kept};
    }
  }

  /// Puts [text] below what is being written, or was before an edit. With a
  /// [cursor] in it, typing goes on there. The emoji names in [keptNames] stay
  /// text.
  void _addUnsent(
    String text,
    TextSelection? cursor, {
    Set<String> keptNames = const {},
  }) {
    if (cursor != null && !_editing) _focus.requestFocus();
    if (cursor != null && _editing) {
      // Typing on in an edit would change the old message, and the focus falls
      // back to it as the other text field goes.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _editing) _focus.unfocus();
      });
    }
    if (text.isEmpty) return;
    String below(String before) => before.isEmpty ? text : '$before\n$text';
    if (_editing) {
      final draft = _stashedDraft = below(_stashedDraft ?? '');
      _stashedNames = {..._stashedNames, ...keptNames};
      // This composer may go before the edit ends.
      ref.read(messageDraftsProvider.notifier).set(_scope, draft);
      ref.read(keptEmojiNamesProvider)[_scope] = {..._stashedNames};
      return;
    }
    final before = _controller.value;
    final after = below(before.text);
    final start = after.length - text.length;
    _controller.value = TextEditingValue(
      text: after,
      selection: cursor != null && cursor.isValid
          ? cursor.copyWith(
              baseOffset: start + cursor.baseOffset,
              extentOffset: start + cursor.extentOffset,
            )
          : before.selection,
    );
    _shortcodes.kept = {..._shortcodes.kept, ...keptNames};
    _onChanged(after, handedOver: true);
  }

  /// Puts [text] in at the cursor (or the end), with a space on either side
  /// where one is missing, and focuses the field.
  void _insert(String text) {
    final value = _controller.value;
    final at = value.selection.isValid
        ? value.selection.start
        : value.text.length;
    final before = value.text.substring(0, at);
    final after = value.text.substring(
      value.selection.isValid ? value.selection.end : at,
    );
    final lead = before.isEmpty || before.endsWith(' ') ? '' : ' ';
    final tail = after.startsWith(' ') ? '' : ' ';
    final inserted = '$lead$text$tail';
    _controller.value = TextEditingValue(
      text: before + inserted + after,
      selection: TextSelection.collapsed(offset: at + inserted.length),
    );
    _onChanged(_controller.text);
    _focus.requestFocus();
  }

  /// Whether the room is one of a chat still being made, which may not be known
  /// to be encrypted yet.
  bool get _starting => ref.read(heldBackRoomsProvider).contains(widget.roomId);

  /// As [_starting], and says so.
  bool _heldBack() => isHeldBack(context, widget.roomId);

  /// The card's "Send anyway": shows what is written once more, and sends it
  /// in the clear if that is confirmed.
  Future<void> _sendAnyway() async {
    final target = ref.read(composerTargetProvider(_scope));
    if (!_mayGoInTheClear(target)) return;
    final written = _controller.text;
    final sure = await confirmSendInTheClear(
      context,
      _shortcodes.finish(written),
    );
    if (!mounted) return;
    // Another window may have changed it meanwhile. Only what was shown goes.
    if (sure &&
        _controller.text == written &&
        ref.read(composerTargetProvider(_scope)) == target &&
        _mayGoInTheClear(target)) {
      await _send(inTheClear: true);
    } else {
      _takeKeyboardBack();
    }
  }

  /// Whether what is written is only a command that sends no message.
  bool _silent(ComposerTarget? target) =>
      target is! EditTarget &&
      isSilentCommand(_controller.text) &&
      ref.read(roomAttachmentsProvider(_scope)).isEmpty &&
      ref.read(roomPollDraftProvider(_scope)) == null;

  /// Whether there is something the question of [_sendAnyway] can show in
  /// full: text, and nothing else. Not an edit: other clients drop one in the
  /// clear, and go on showing the old text.
  bool _mayGoInTheClear(ComposerTarget? target) =>
      !_sending &&
      !_starting &&
      !_awaitsFiles(target) &&
      _controller.text.trim().isNotEmpty &&
      !isSilentCommand(_controller.text) &&
      target is! EditTarget &&
      ref.read(roomAttachmentsProvider(_scope)).isEmpty &&
      ref.read(roomPollDraftProvider(_scope)) == null;

  /// Has the card above offer [_sendAnyway], or not. Once this frame is built:
  /// the card is built before the composer.
  void _offerSendAnyway(bool offer) {
    final card = SendAnywayScope.maybeOf(context);
    final send = offer ? _sendAnyway : null;
    if (card == null || card.value == send) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) card.value = send;
    });
  }

  Future<void> _send({bool inTheClear = false}) async {
    final target = ref.read(composerTargetProvider(_scope));
    if (_sending || _starting || _awaitsFiles(target)) return;
    _live.touch(windowViewId);

    final text = _controller.text;
    final attachments = ref.read(roomAttachmentsProvider(_scope));

    if (target is EditTarget) {
      if (_heldBack()) return;
      await _sendEdit(target, _shortcodes.finish(text, before: target.text));
      return;
    }

    final poll = ref.read(roomPollDraftProvider(_scope));
    if (text.trim().isEmpty && attachments.isEmpty && poll == null) return;
    if (!inTheClear && !_silent(target) && _heldBack()) return;
    if (attachments.isEmpty &&
        isSilentCommand(text) &&
        !knowsRooms(
          ref.read(timelineControllerProvider(widget.roomId)).client,
        )) {
      Notices.maybeOf(context)?.failed(l10n.syncNotReady);
      return;
    }
    // Enter must not silently discard the file the server would refuse.
    if (attachments.any((attachment) => !attachment.isValid)) return;
    // Nor send half a poll.
    if (poll != null && !poll.isComplete) return;

    final finished = _shortcodes.finish(text);
    final keptNames = {..._shortcodes.kept};
    // Cleared first so the field feels instant; the local echo appears in the
    // timeline before the request completes anyway.
    _controller.clear();
    _refreshSuggestions();
    ref.read(messageDraftsProvider.notifier).clear(_scope);
    // Before the send rather than after: the message arriving is itself proof
    // the typing stopped, and waiting for the round trip leaves the badge up
    // alongside the message it announced.
    unawaited(_typing?.stop());
    ref.read(composerTargetsProvider.notifier).clear(_scope);
    final inReplyTo = target is ReplyTarget ? target.event : null;
    setState(() => _sending = true);
    try {
      final controller = ref.read(timelineControllerProvider(widget.roomId));
      // The chat may be closed before the poll is sent.
      final candidates = ref.read(mentionCandidatesProvider(widget.roomId));
      final drafts = ref.read(attachmentDraftsProvider.notifier);
      final texts = ref.read(messageDraftsProvider.notifier);
      final names = ref.read(keptEmojiNamesProvider);
      final targets = ref.read(composerTargetsProvider.notifier);
      final composers = ref.read(liveComposersProvider);
      final insert = ref.read(composerInsertProvider.notifier);
      final scope = _scope;

      // Before the upload, not after: sendFileEvent already shows a pending
      // tile in the timeline, so leaving the chips up would show the same files
      // twice for the length of it. And before the poll: this composer may be
      // gone by the time that is sent, and the next one would send them again.
      drafts.clear(scope);

      // In the order of the blocks: the poll, then the files or the text.
      if (poll != null) {
        ref.read(pollDraftsProvider.notifier).clear(scope);
        await controller.sendPoll(
          question: poll.question.trim(),
          answers: poll.filledOptions,
          disclosed: poll.disclosed,
          inReplyTo: inReplyTo,
          threadRootId: widget.threadRootId,
        );
        // It may only turn out now that nobody is to write in the room yet, or
        // the account was left.
        if (controller.isOver() || controller.isHeldBack()) {
          if (text.trim().isEmpty && attachments.isEmpty) return;
          drafts.putBack(scope, attachments);
          if (mounted) {
            _addUnsent(text, null, keptNames: keptNames);
            _heldBack();
          } else if (text.isNotEmpty) {
            if (composers.all.any((c) => c.scope == scope && !c.closing)) {
              // Which does not follow the draft if those are not kept.
              insert.insert(scope, text, unsent: true, keptNames: keptNames);
            } else {
              final since = texts.forRoom(scope);
              texts.set(scope, since.isEmpty ? text : '$since\n$text');
              names.update(
                scope,
                (kept) => {...kept, ...keptNames},
                ifAbsent: () => keptNames,
              );
            }
          }
          if (!controller.isOver()) {
            targets.replyAgain(inReplyTo, scope: scope);
          }
          return;
        }
      }

      if (attachments.isEmpty) {
        Future<void> send() => controller.send(
          finished,
          candidates: candidates,
          inReplyTo: inReplyTo,
          threadRootId: widget.threadRootId,
        );
        await (inTheClear ? sendInTheClear(widget.roomId, send) : send());
      } else {
        await _sendAttachments(controller, attachments, finished, inReplyTo);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
      _takeKeyboardBack();
    }
  }

  /// Sends the edit and gives the box back to whatever was being written.
  ///
  /// Emptying the text and pressing Enter abandons the edit rather than
  /// sending an empty message in its place; removing a message is a different
  /// act from editing it. An attachment loses its caption instead, since it
  /// is still there without one. Staged attachments stay in the tray for the
  /// next message — an edit can only change text.
  Future<void> _sendEdit(EditTarget target, String text) async {
    // Clearing the target is what restores the stashed draft.
    ref.read(composerTargetsProvider.notifier).clear(_scope);
    unawaited(_typing?.stop());
    setState(() => _sending = true);
    // Read now: a failure can come after the room was left.
    final notices = Notices.maybeOf(context);
    try {
      final done = await ref
          .read(timelineControllerProvider(widget.roomId))
          .edit(
            target.event,
            text,
            currentText: target.text,
            candidates: ref.read(mentionCandidatesProvider(widget.roomId)),
          );
      if (!done) notices?.failed(l10n.couldNotEditMessage);
    } finally {
      if (mounted) setState(() => _sending = false);
      _takeKeyboardBack();
    }
  }

  /// After a send or a dialog. Not when somebody has gone to the chat beside this one in
  /// the meantime.
  void _takeKeyboardBack() {
    if (mounted && !SplitPaneScope.leftBehind(context)) _focus.requestFocus();
  }

  /// Up in an empty box edits our newest message, as in most chat clients.
  bool _editNewest() {
    if (_controller.text.isNotEmpty) return false;
    if (ref.read(composerTargetProvider(_scope)) != null) return false;
    final newest = ref
        .read(timelineControllerProvider(widget.roomId))
        .newestEditableOwnMessage(threadRootId: widget.threadRootId);
    if (newest == null) return false;
    ref
        .read(composerTargetsProvider.notifier)
        .edit(
          newest.original,
          text: editableText(newest.shown, newest.original),
          scope: _scope,
        );
    return true;
  }

  Future<void> _startVoice() async {
    if (isEncryptionDown(context, widget.roomId)) return;
    // Two sounds at once helps nobody: whatever plays stops.
    ref.read(voicePlaybackProvider).pauseAll();
    _voiceHeldBack = _starting;
    await _voice.start();
  }

  Future<void> _stopAndSendVoice() async {
    // Goes on recording.
    if (_heldBack()) return;
    final draft = _waitingVoice ?? await _voice.stop();
    if (draft != null) _sendVoiceDraft(draft);
  }

  /// A finished recording that only goes when send is pressed: the room may
  /// turn out not to be encrypted, which nobody has seen yet.
  VoiceDraft? _waitingVoice;

  /// Whether the room was held back at any time during the recording.
  bool _voiceHeldBack = false;

  void _voiceAtLimit(VoiceDraft draft) {
    if (_voiceHeldBack || _starting) {
      _keepVoice(draft);
    } else {
      _sendVoiceDraft(draft);
    }
  }

  void _keepVoice(VoiceDraft? draft) {
    if (mounted) setState(() => _waitingVoice = draft);
  }

  void _sendVoiceDraft(VoiceDraft draft) {
    _live.touch(windowViewId);
    if (!mounted) return;
    if (_heldBack()) return _keepVoice(draft);
    if (_waitingVoice != null) _keepVoice(null);
    final target = ref.read(composerTargetProvider(_scope));
    final inReplyTo = target is ReplyTarget ? target.event : null;
    if (inReplyTo != null) {
      ref.read(composerTargetsProvider.notifier).clear(_scope);
    }
    // Not awaited, like files: the local echo carries the upload.
    unawaited(
      ref
          .read(timelineControllerProvider(widget.roomId))
          .sendVoiceMessage(
            draft,
            inReplyTo: inReplyTo,
            threadRootId: widget.threadRootId,
          ),
    );
    _takeKeyboardBack();
  }

  Future<void> _sendAttachments(
    TimelineController controller,
    List<PendingAttachment> attachments,
    String caption,
    Event? inReplyTo,
  ) => Transfers.instance.sending(() async {
    // Reading the bytes can fail if a staged file was moved or deleted while it
    // sat in the tray. Those are skipped rather than aborting the whole batch.
    final files = <MatrixFile>[];
    for (final attachment in attachments) {
      try {
        files.add(await attachment.toMatrixFile(controller.client));
      } catch (error) {
        debugPrint('Could not read ${attachment.name}: $error');
      }
    }

    // Deliberately not awaited. sendFileEvent resolves only once the bytes are
    // on the server, and blocking the composer on that would lock the input for
    // a minute on a large video. The local echo is already in the timeline with
    // its own progress and error states, so there is nothing left here to wait
    // for. sendFiles owns its errors; the controller outliving a room switch is
    // fine because the upload runs against the SDK's Room, not this object.
    unawaited(
      controller.sendFiles(
        files,
        caption: caption,
        inReplyTo: inReplyTo,
        // Every message of a send answers the reply.
        replyEach: true,
        threadRootId: widget.threadRootId,
      ),
    );
  });

  /// Picks on their way into the tray: the first files wait for the homeserver
  /// to say how big they may be.
  int _staging = 0;

  /// What is written may be the caption of files that are not there yet. An
  /// edit has none.
  bool _awaitsFiles(ComposerTarget? target) =>
      _staging > 0 && target is! EditTarget;

  Future<void> _pickFiles({bool media = false}) async {
    final before = TypingSnapshot.now();
    final windows = ref.read(windowReturnProvider);
    final window = windowViewId;
    var presses = windows.pressesIn(window);
    final touches = _live.touchesIn[window];
    _live.picking.add(this);
    try {
      final picked = await pickAttachments(media: media);
      if (!mounted) return;
      presses = windows.pressesIn(window);
      setState(() => _staging++);
      try {
        await stagePicked(ref, roomId: _scope, files: picked);
      } finally {
        _staging--;
        if (mounted) setState(() {});
      }
      await windows.broughtBack();
    } finally {
      _live.picking.remove(this);
    }
    if (!mounted || _live.picksIn(window)) return;
    // The dialog took the keyboard. What is written next belongs with the
    // file, in a thread as well; unless somebody went on writing elsewhere,
    // which a dialog of its own process lets them.
    // Coming back may have put the caret into the room's composer; any other
    // field somebody has gone to themselves.
    final returnedTo = ref.read(composerFocusProvider.notifier).returnedTo;
    // A field in another window only has the focus because that one was in
    // front for a moment.
    final focused = FocusManager.instance.primaryFocus?.context;
    final elsewhere =
        before.movedOn &&
        (focused == null ||
            !focused.mounted ||
            ChatWindowScope.viewIdOf(focused) == window) &&
        !_focus.hasFocus &&
        !_live.all.any((c) => c.focused && c.scope == returnedTo);
    if (onTop &&
        !elsewhere &&
        !_recordingVoice &&
        // A click decides itself where the keyboard goes.
        presses == windows.pressesIn(window) &&
        touches == _live.touchesIn[window] &&
        !ref.read(pushToTalkTypesProvider)() &&
        !isPhoneLayout(context) &&
        !onScreenKeyboard) {
      // The focus could bring the window forward from behind.
      if (!windows.inFront(window)) return windows.returnTo(_focus, window);
      ref.read(composerFocusProvider.notifier).returnedAt = DateTime.now();
      _takeKeyboardBack();
    }
  }

  /// Stages whatever a paste turned up. Returns false to let the normal text
  /// paste proceed untouched.
  Future<bool> _stageFromClipboard(IncomingAttachments found) async {
    if (!mounted) return false;
    return stageIncoming(ref, roomId: _scope, incoming: found);
  }

  /// Recomputes the completion from the caret, and closes it when there is
  /// neither an `@` nor a `:` run under it.
  void _refreshSuggestions() {
    final selection = _controller.selection;
    // A range selection is not a caret, and completing into one would replace
    // text somebody had deliberately highlighted.
    final caret = selection.isCollapsed ? selection.baseOffset : -1;
    final mention = mentionQuery(_controller.text, caret);
    var emoji = mention == null ? emojiQuery(_controller.text, caret) : null;
    // A name can have a `:…` of its own in it.
    if (emoji != null &&
        isTypingMention(
          _controller.text,
          caret,
          ref.read(mentionCandidatesProvider(widget.roomId)),
        )) {
      emoji = null;
    }

    if (mention == _mention && emoji == _emoji) return;
    setState(() {
      _mention = mention;
      _emoji = emoji;
      _suggestionIndex = mention == null ? null : 0;
    });
  }

  void _moveSuggestion(int by) {
    final count = _suggestions.length;
    final from = _suggestionIndex ?? (by > 0 ? -1 : count);
    setState(() => _suggestionIndex = (from + by) % count);
  }

  /// Whether the list was open when the text field lost the focus.
  bool _closedByBlur = false;

  final _listKey = GlobalKey();

  /// Whether the list is open and has room for a row at least. Without one,
  /// the keys would choose something nobody sees.
  bool get _listInSight {
    if (_suggestions.isEmpty) return false;
    final list = _listKey.currentContext?.findRenderObject();
    if (list is! RenderBox || !list.hasSize) return true;
    return list.size.height >= 44;
  }

  void _closeSuggestions() => setState(() {
    _mention = null;
    _emoji = null;
  });

  /// The name with what was typed in bold. Nothing is, when only the id
  /// matched.
  TextSpan _mentionTitle(String name, String query) {
    final match = mentionMatch(name, query);
    if (match == null) return highlightMatch(name);
    return highlightMatch(name, start: match.start, length: match.length);
  }

  List<Suggestion> get _suggestions {
    // A phone's keyboard leaves room for no more, and a low window has little
    // above the composer.
    final limit = isPhoneLayout(context)
        ? 4
        : ((MediaQuery.sizeOf(context).height - 460) / 36).floor().clamp(3, 8);
    if (_mention case final mention?) {
      return [
        for (final person in rankMentions(
          ref.read(mentionCandidatesProvider(widget.roomId)),
          mention.query,
          limit: limit,
        ))
          Suggestion(
            key: Key('mention_suggestion_${person.userId}'),
            leading: MxAvatar(
              name: person.displayName,
              seed: person.userId,
              mxcUri: person.avatarMxc,
              size: Suggestion.leadingWidth,
            ),
            title: _mentionTitle(person.displayName, mention.query),
            // The id as well as the name, for the same reason the profile
            // dialog shows it: two people can share a display name, and
            // picking the wrong one is silent.
            detail: person.userId,
            onPick: () => _acceptMention(person),
          ),
      ];
    }
    if (_emoji case final emoji?) {
      final tone = ref.read(skinToneProvider);
      return [
        for (final found in suggestEmoji(emoji.query, limit: limit))
          Suggestion(
            key: Key('emoji_suggestion_${found.name}'),
            leading: EmojiText(
              withSkinTone(found.emoji, tone),
              symbolsToo: true,
              style: const TextStyle(fontSize: 18, height: 1.2),
              textScaler: TextScaler.noScaling,
            ),
            title: highlightMatch(
              ':${found.name}:',
              start: found.name.indexOf(emoji.query) + 1,
              length: emoji.query.length,
            ),
            detail: found.others.isEmpty
                ? null
                : found.others.map((name) => ':$name:').join(' '),
            onPick: () => _acceptEmoji(withSkinTone(found.emoji, tone)),
          ),
      ];
    }
    return const [];
  }

  void _acceptMention(MentionCandidate candidate) {
    final mention = _mention;
    if (mention == null) return;
    _complete(
      applyMention(
        text: _controller.text,
        start: mention.start,
        cursor: mention.start + 1 + mention.query.length,
        candidate: candidate,
      ),
    );
  }

  void _acceptEmoji(String emoji) {
    final query = _emoji;
    if (query == null) return;
    _complete(
      applyEmoji(
        text: _controller.text,
        start: query.start,
        cursor: query.start + 1 + query.query.length,
        emoji: emoji,
      ),
    );
  }

  void _complete(({String text, int cursor}) result) {
    _controller.value = TextEditingValue(
      text: result.text,
      selection: TextSelection.collapsed(offset: result.cursor),
    );
    _closeSuggestions();
    _onChanged(result.text);
    _focus.requestFocus();
  }

  /// A line break at the cursor, replacing any selection.
  void _insertNewline() {
    final value = _controller.value;
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    final text = value.text.replaceRange(selection.start, selection.end, '\n');
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: selection.start + 1),
    );
    _onChanged(text);
  }

  void _format(ComposerFormat format) {
    _controller.value = applyComposerFormat(_controller.value, format);
    _onChanged(_controller.text);
    _focus.requestFocus();
  }

  void _toggleFormattingBar() {
    ref
        .read(chatPrefsProvider.notifier)
        .update((p) => p.copyWith(showFormattingBar: !p.showFormattingBar));
    _focus.requestFocus();
  }

  /// The key that picked from the list, or brought the caret here, for as long
  /// as it is held down.
  LogicalKeyboardKey? _pickedWith;

  /// The [ComposerFocus.returnedAt] since when a key was pressed here.
  DateTime? _pressedSince;

  /// An Enter pressed right after coming back, until it shows whether it is
  /// the one that brought the window forward from another program, still held:
  /// Windows reports the first repeat of that as pressed. If more repeats
  /// come it was, and does nothing. Let go without one, or followed by another
  /// key, it does what it always does. Except let go sooner than a finger
  /// would: that is more likely the end of a held one, and an Enter to be
  /// pressed again is better than half a message sent. The same goes for an
  /// Escape that would give up a reply or an edit: it may have closed a file
  /// dialog.
  KeyDownEvent? _heldKey;
  DateTime _heldKeyAt = DateTime(0);
  bool _heldKeyControl = false;

  static const _shortestPress = Duration(milliseconds: 40);

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final press =
        event is KeyDownEvent &&
        !event.synthesized &&
        !modifierKeys.contains(event.logicalKey);
    if (_heldKey case final enter?) {
      final same = event.logicalKey == enter.logicalKey;
      if (same || press) _heldKey = null;
      final pressed = same
          ? event is KeyUpEvent &&
                // By the keyboard's clock where it has one: a busy app hears
                // of both late, or at once.
                (event.timeStamp == enter.timeStamp &&
                            event.timeStamp == Duration.zero
                        ? DateTime.now().difference(_heldKeyAt)
                        : event.timeStamp - enter.timeStamp) >
                    _shortestPress
          : press;
      if (pressed &&
          _onPress(enter, heldControl: _heldKeyControl) ==
              KeyEventResult.ignored &&
          enter.logicalKey != LogicalKeyboardKey.escape) {
        // What the text field would have made of it.
        _insertNewline();
      }
    }
    if (press) {
      // Asked only now: Windows gives the focus back before it says that the
      // window is in front.
      final returnedAt = ref.read(composerFocusProvider.notifier).returnedAt;
      final first = returnedAt != _pressedSince;
      _pressedSince = returnedAt;
      final keyboard = HardwareKeyboard.instance;
      if ((event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.numpadEnter ||
              (event.logicalKey == LogicalKeyboardKey.escape &&
                  ref.read(composerTargetProvider(_scope)) != null)) &&
          !keyboard.isShiftPressed &&
          // Browsers on a Mac do not say when a key let go of had Cmd down.
          !(kIsWeb &&
              defaultTargetPlatform == TargetPlatform.macOS &&
              keyboard.isMetaPressed) &&
          first &&
          returnedAt != null &&
          // The longest a keyboard waits before it repeats is a second.
          DateTime.now().difference(returnedAt) <
              const Duration(milliseconds: 1200)) {
        _pickedWith = event.logicalKey;
        _heldKey = event;
        _heldKeyAt = DateTime.now();
        _heldKeyControl = keyboard.isControlPressed || keyboard.isMetaPressed;
        return KeyEventResult.handled;
      }
    }
    if (event is KeyRepeatEvent && event.logicalKey == _pickedWith) {
      return KeyEventResult.handled;
    }
    if (press || event.logicalKey == _pickedWith) {
      _pickedWith = null;
    }
    // A key held down goes on moving through the list, and must not reach the
    // text behind it.
    if (event is KeyRepeatEvent && _listInSight) {
      switch (event.logicalKey) {
        case LogicalKeyboardKey.arrowDown when _suggestionIndex != null:
          _moveSuggestion(1);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowUp when _suggestionIndex != null:
          _moveSuggestion(-1);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.enter:
        case LogicalKeyboardKey.tab:
          return KeyEventResult.handled;
      }
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    return _onPress(event);
  }

  /// [heldControl]: for a key held back, whether Ctrl or Cmd was down as it was
  /// pressed, whatever is by now. Shift was not.
  KeyEventResult _onPress(KeyDownEvent event, {bool? heldControl}) {
    final keyboard = HardwareKeyboard.instance;
    final shift = heldControl == null && keyboard.isShiftPressed;
    final control =
        heldControl ?? (keyboard.isControlPressed || keyboard.isMetaPressed);
    if (control && !keyboard.isAltPressed) {
      final format = switch (event.logicalKey) {
        LogicalKeyboardKey.keyB => ComposerFormat.bold,
        LogicalKeyboardKey.keyI => ComposerFormat.italic,
        _ => null,
      };
      if (format != null) {
        _format(format);
        return KeyEventResult.handled;
      }
    }

    // The completion owns these keys while it is open, and only then — Enter
    // must still send when it is closed, and Escape must still do nothing.
    final suggestions = _suggestions;
    if (suggestions.isNotEmpty &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _closeSuggestions();
      return KeyEventResult.handled;
    }
    if (_listInSight) {
      final selected = _suggestionIndex?.clamp(0, suggestions.length - 1);
      switch (event.logicalKey) {
        // Goes into the list of emoji and on through it.
        case LogicalKeyboardKey.tab when _emoji != null:
          _moveSuggestion(keyboard.isShiftPressed ? -1 : 1);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.tab when selected != null:
        // Shift+Enter is a new line and Ctrl+Enter sends, list or no list.
        case LogicalKeyboardKey.enter
            when selected != null && !shift && !control:
          _pickedWith = event.logicalKey;
          suggestions[selected].onPick();
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowDown when selected != null:
          _moveSuggestion(1);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowUp when selected != null:
          _moveSuggestion(-1);
          return KeyEventResult.handled;
      }
    }

    if (event.logicalKey == LogicalKeyboardKey.arrowUp && _editNewest()) {
      return KeyEventResult.handled;
    }

    // Escape backs out of a reply or an edit. Only when there is one:
    // otherwise the key is left alone, as it always was.
    if (event.logicalKey == LogicalKeyboardKey.escape &&
        ref.read(composerTargetProvider(_scope)) != null) {
      ref.read(composerTargetsProvider.notifier).giveUp(_scope);
      return KeyEventResult.handled;
    }

    if (event.logicalKey != LogicalKeyboardKey.enter) {
      return KeyEventResult.ignored;
    }
    if (shift) {
      return KeyEventResult.ignored; // let the newline through
    }
    // Settings › Chat: Ctrl+Enter sends and a plain Enter is a new line.
    if (ref.read(chatPrefsProvider).ctrlEnterSends && !control) {
      _insertNewline();
      return KeyEventResult.handled;
    }
    _send();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final attachments = ref.watch(roomAttachmentsProvider(_scope));
    final blocked = attachments.any((attachment) => !attachment.isValid);

    final suggestions = _suggestions;

    final target = ref.watch(composerTargetProvider(_scope));
    ref.listen<ComposerTarget?>(
      composerTargetProvider(_scope),
      _onTargetChanged,
    );
    ref.listen(roomDraftProvider(_scope), _onDraftChanged);
    ref.listen(heldBackRoomsProvider, (_, starting) {
      if (starting.contains(widget.roomId)) _voiceHeldBack = true;
    });
    ref.listen(encryptionDownProvider(widget.roomId), (_, down) {
      if (down) _voiceHeldBack = true;
    });
    ref.listen(composerFocusProvider, (_, _) => unawaited(_focusIfAsked()));
    ref.listen<ComposerInsertion?>(composerInsertProvider, (_, next) {
      if (next == null || next.roomId != _scope) return;
      next.unsent
          ? _addUnsent(next.text, next.cursor, keptNames: next.keptNames)
          : _insert(next.text);
    });

    return UnsavedInput(
      unsaved: () => _unsaved,
      child: _floatingCard(context, target, suggestions, attachments, blocked),
    );
  }

  SpellCheckConfiguration _spellCheck(AppPalette colors) {
    final (enabled, language) = ref.watch(
      chatPrefsProvider.select((p) => (p.spellCheck, p.spellCheckLanguage)),
    );
    return composerSpellCheck(
      controller: _controller,
      enabled: enabled,
      language: language,
      underline: colors.danger,
    );
  }

  Widget _textField(BuildContext context, AppPalette colors, String hint) {
    // Actions sits outside the Focus so it is an ancestor of the TextField —
    // that is what EditableText's overridable paste action looks up — while
    // still being a descendant of the root DefaultTextEditingActions it
    // delegates back to.
    return Actions(
      actions: <Type, Action<Intent>>{PasteTextIntent: _pasteAction},
      child: Focus(
        onKeyEvent: _onKey,
        child: TextField(
          key: const Key('composer_field'),
          controller: _controller,
          focusNode: _focus,
          autofocus: widget.autofocus,
          onChanged: _onChanged,
          inputFormatters: [_shortcodes],
          style: context.text.inputText,
          maxLines: 8,
          minLines: 1,
          cursorColor: colors.textHeader,
          spellCheckConfiguration: _spellCheck(colors),
          contextMenuBuilder: (context, state) =>
              AdaptiveTextSelectionToolbar.buttonItems(
                anchors: state.contextMenuAnchors,
                buttonItems: [
                  ...spellingMenuItems(state),
                  ...state.contextMenuButtonItems,
                ],
              ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: context.text.inputText.copyWith(color: colors.textFaint),
            // The container already provides the surface and padding.
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
            isDense: true,
          ),
        ),
      ),
    );
  }

  /// The composer as a card over the chat, in the floating layouts: blocks for
  /// the reply, the poll and the files, a line on what will be sent, and the
  /// input row with the add menu, emoji and a round send button.
  Widget _floatingCard(
    BuildContext context,
    ComposerTarget? target,
    List<Suggestion> suggestions,
    List<PendingAttachment> attachments,
    bool blocked,
  ) {
    final colors = context.colors;
    final poll = ref.watch(roomPollDraftProvider(_scope));
    final pollUnfinished = poll != null && !poll.isComplete;
    // Rebuilt on every keystroke by the listener below, for the note and the
    // send button.
    final hasText = _controller.text.trim().isNotEmpty;
    final replyName = target is ReplyTarget
        ? displaySafeName(
            target.event.senderFromMemoryOrFallback.calcDisplayname(),
          )
        : null;
    final note = target is EditTarget
        ? null
        : composerSendNote(
            poll: poll != null,
            files: attachments.length,
            hasText: hasText,
            replyTo: replyName,
          );

    final hint = switch (target) {
      EditTarget(:final event) when hasEditableCaption(event) =>
        l10n.addCaption,
      EditTarget() => l10n.editMessage,
      _ when attachments.isNotEmpty => l10n.addCaption,
      _ when poll != null => l10n.addMessageOptional,
      ReplyTarget() => l10n.replyReplyName(replyName ?? ''),
      _ when widget.threadRootId != null => l10n.replyThread2,
      _
          when ref.watch(
            roomHeaderProvider(
              widget.roomId,
            ).select((h) => h?.isDirect ?? false),
          ) =>
        l10n.messageNameHint(widget.roomName),
      _ => l10n.messageRoomHint(widget.roomName),
    };

    final showBar = ref.watch(
      chatPrefsProvider.select((prefs) => prefs.showFormattingBar),
    );

    final starting = ref.watch(
      heldBackRoomsProvider.select((rooms) => rooms.contains(widget.roomId)),
    );
    final down = ref.watch(encryptionDownProvider(widget.roomId));
    _offerSendAnyway(down && !_recordingVoice && _mayGoInTheClear(target));
    final canSend =
        (!down || _silent(target)) &&
        !_sending &&
        !_awaitsFiles(target) &&
        !starting &&
        !blocked &&
        !pollUnfinished &&
        (hasText ||
            attachments.isNotEmpty ||
            poll != null ||
            (target is EditTarget &&
                target.text.isNotEmpty &&
                hasEditableCaption(target.event)));

    final above = [
      if (target != null)
        ComposerTargetBlock(
          target: target,
          onCancel: () =>
              ref.read(composerTargetsProvider.notifier).giveUp(_scope),
        ),
      if (poll != null && target is! EditTarget) PollBlock(roomId: _scope),
      if (attachments.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
          child: AttachmentTray(roomId: _scope, bare: true),
        ),
    ];
    final field = _textField(context, colors, hint);

    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        // Leaves the list some room beside a text of full height.
        final maxAbove = suggestions.isEmpty
            ? double.infinity
            : math.max(96.0, height - 360);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (suggestions.isNotEmpty)
              // Gives way, and scrolls, where the composer's height is limited.
              Flexible(
                key: _listKey,
                child: SuggestionCard(
                  key: const Key('composer_suggestions'),
                  header: _mention != null ? l10n.members : l10n.emoji,
                  suggestions: suggestions,
                  selected: _suggestionIndex?.clamp(0, suggestions.length - 1),
                ),
              ),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: height),
              child: FloatingCard(
                key: const Key('composer_card'),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Scrolls where the card would outgrow its room, so that the text
                    // field stays in sight.
                    if (above.isNotEmpty)
                      Flexible(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: maxAbove),
                          child: SingleChildScrollView(
                            primary: false,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: above,
                            ),
                          ),
                        ),
                      ),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: height),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (note != null) ComposerSendNote(text: note),
                          if (showBar)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
                              child: FormattingBar(onFormat: _format),
                            ),
                          // A long text scrolls before it is cut off.
                          Flexible(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 54),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                child: _recordingVoice
                                    ? VoiceRecorderBar(
                                        recording: _voice,
                                        kept: _waitingVoice,
                                        onDiscardKept: () => _keepVoice(null),
                                        onSend: () =>
                                            unawaited(_stopAndSendVoice()),
                                        sendButton: (onPressed) =>
                                            ComposerSendButton(
                                              tooltip: l10n.sendVoiceMessage,
                                              onPressed: onPressed,
                                            ),
                                      )
                                    : Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.center,
                                        spacing: 6,
                                        children: [
                                          Builder(
                                            builder: (buttonContext) {
                                              final add = ComposerIconButton(
                                                key: const Key('composer_add'),
                                                icon: Icons.add,
                                                tooltip: l10n.add,
                                                selected: _addMenuOpen,
                                                turns: _addMenuOpen ? 0.125 : 0,
                                                onPressed:
                                                    _sending ||
                                                        target is EditTarget
                                                    ? null
                                                    : () => _openAddMenu(
                                                        buttonContext,
                                                      ),
                                              );
                                              return widget.tourTarget
                                                  ? TourTarget(
                                                      step: TourStep.attach,
                                                      child: add,
                                                    )
                                                  : add;
                                            },
                                          ),
                                          Expanded(child: field),
                                          ComposerIconButton(
                                            key: const Key(
                                              'composer_formatting',
                                            ),
                                            icon: Icons.text_format,
                                            tooltip: showBar
                                                ? l10n.hideFormatting
                                                : l10n.showFormatting,
                                            selected: showBar,
                                            onPressed: _toggleFormattingBar,
                                          ),
                                          Builder(
                                            builder: (buttonContext) =>
                                                ComposerIconButton(
                                                  key: const Key(
                                                    'composer_emoji',
                                                  ),
                                                  icon: Icons
                                                      .sentiment_satisfied_alt_outlined,
                                                  tooltip: l10n.emojiStickers,
                                                  selected: _emojiOpen,
                                                  onPressed: () =>
                                                      _openEmoji(buttonContext),
                                                ),
                                          ),
                                          // Instead of a send button with nothing to send, as in
                                          // most chat clients: the microphone is offered only
                                          // while the box is empty.
                                          if (canRecordVoiceMessages &&
                                              !hasText &&
                                              attachments.isEmpty &&
                                              poll == null &&
                                              target is! EditTarget)
                                            ComposerIconButton(
                                              key: const Key('composer_voice'),
                                              icon: Icons.mic_none_rounded,
                                              tooltip: l10n.recordVoiceMessage,
                                              onPressed: _sending || starting
                                                  ? null
                                                  : () => unawaited(
                                                      _startVoice(),
                                                    ),
                                            ),
                                          ComposerSendButton(
                                            sending:
                                                _sending ||
                                                _awaitsFiles(target),
                                            tooltip: blocked
                                                ? l10n.removeFilesServerWill
                                                : pollUnfinished
                                                ? l10n.pollNeedsQuestionTwo
                                                : down && !_silent(target)
                                                ? l10n.encryptionDown
                                                : starting
                                                ? l10n.startingChat
                                                : l10n.send,
                                            onPressed: canSend ? _send : null,
                                          ),
                                        ],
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
            ),
          ],
        );
      },
    );
  }

  bool _addMenuOpen = false;
  bool _emojiOpen = false;

  Future<void> _openEmoji(BuildContext anchor) async {
    setState(() => _emojiOpen = true);
    await showEmojiPicker(
      anchor,
      roomId: widget.roomId,
      onEmoji: _insertRaw,
      onSticker: (sticker) => unawaited(_sendSticker(sticker)),
    );
    if (mounted) setState(() => _emojiOpen = false);
  }

  /// Puts [text] in at the cursor as it is, without the spaces [_insert]
  /// adds: emoji sit against the words around them.
  void _insertRaw(String text) {
    final value = _controller.value;
    final start = value.selection.isValid
        ? value.selection.start
        : value.text.length;
    final end = value.selection.isValid ? value.selection.end : start;
    _controller.value = TextEditingValue(
      text: value.text.replaceRange(start, end, text),
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    _onChanged(_controller.text);
  }

  Future<void> _sendSticker(StickerChoice sticker) async {
    if (_heldBack()) return;
    _live.touch(windowViewId);
    final target = ref.read(composerTargetProvider(_scope));
    final inReplyTo = target is ReplyTarget ? target.event : null;
    if (inReplyTo != null) {
      ref.read(composerTargetsProvider.notifier).clear(_scope);
    }
    await ref
        .read(timelineControllerProvider(widget.roomId))
        .sendSticker(
          body: sticker.label,
          url: sticker.image.url.toString(),
          info: sticker.image.info,
          inReplyTo: inReplyTo,
          threadRootId: widget.threadRootId,
        );
    _takeKeyboardBack();
  }

  Future<void> _openAddMenu(BuildContext anchor) async {
    setState(() => _addMenuOpen = true);
    final hasPoll = ref.read(roomPollDraftProvider(_scope)) != null;
    await showContextCard<void>(
      anchor,
      above: true,
      width: 270,
      builder: (context) => ContextMenuCard(
        actions: [
          CardAction(
            key: const Key('composer_add_media'),
            label: l10n.photosVideos,
            icon: Icons.photo_outlined,
            onTap: () => unawaited(_pickFiles(media: true)),
          ),
          CardAction(
            key: const Key('composer_add_file'),
            label: l10n.file,
            icon: Icons.insert_drive_file_outlined,
            onTap: () => unawaited(_pickFiles()),
          ),
          CardAction(
            key: const Key('composer_add_paste'),
            label: l10n.pasteClipboard,
            icon: Icons.content_paste,
            shortcut: 'Ctrl+V',
            onTap: () => unawaited(_pasteFromMenu()),
          ),
          kContextDivider,
          CardAction(
            key: const Key('composer_add_location'),
            label: l10n.location,
            icon: Icons.place_outlined,
            onTap: () => unawaited(_shareLocation()),
          ),
          CardAction(
            key: const Key('composer_add_poll'),
            label: hasPoll ? l10n.removePoll : l10n.poll,
            icon: Icons.bar_chart_rounded,
            onTap: () {
              final polls = ref.read(pollDraftsProvider.notifier);
              hasPoll ? polls.clear(_scope) : polls.start(_scope);
            },
          ),
        ],
      ),
    );
    if (mounted) setState(() => _addMenuOpen = false);
  }

  Future<void> _shareLocation() async {
    if (_heldBack()) return;
    _live.touch(windowViewId);
    final picked = await askForLocation(context);
    if (picked == null || !mounted || _heldBack()) return;
    // Into the thread and as the reply, like everything else sent from here.
    final target = ref.read(composerTargetProvider(_scope));
    final inReplyTo = target is ReplyTarget ? target.event : null;
    if (inReplyTo != null) {
      ref.read(composerTargetsProvider.notifier).clear(_scope);
    }
    try {
      await ref
          .read(timelineControllerProvider(widget.roomId))
          .sendLocation(
            locationContent(picked.point, description: picked.description),
            inReplyTo: inReplyTo,
            threadRootId: widget.threadRootId,
          );
    } catch (error) {
      if (!mounted) return;
      Notices.maybeOf(context)?.failed(l10n.couldNotShareLocation(error));
    }
  }

  /// The menu's "Paste from clipboard": files and images go to the tray, text
  /// goes into the box, as Ctrl+V would.
  Future<void> _pasteFromMenu() async {
    final found = await readClipboardAttachments();
    if (!mounted) return;
    if (found != null && await _stageFromClipboard(found)) return;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (!mounted || text == null || text.isEmpty) return;
    _insert(text);
  }
}
