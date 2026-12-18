// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../core/util/display_name.dart';
import '../../../theme/color_slots.dart';
import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../attachments/attachment_draft_controller.dart';
import '../attachments/attachment_picker_source.dart';
import '../attachments/attachment_staging.dart';
import '../attachments/pending_attachment.dart';
import '../chat_prefs.dart';
import '../composer_format.dart';
import '../location/geo.dart';
import '../location/location_widgets.dart';
import '../composer_insert.dart';
import '../attachments/attachment_clipboard_source.dart';
import '../polls/poll_block.dart';
import '../polls/poll_draft.dart';
import '../spellcheck/spell_check.dart';
import '../../common/context_card.dart';
import '../../shell/floating/floating_card.dart';
import 'composer_card.dart';
import 'emoji_picker.dart';
import 'formatting_bar.dart';
import '../composer_target.dart';
import '../mention_candidates_provider.dart';
import '../mentions.dart';
import '../message_drafts.dart';
import '../timeline_controller.dart';
import '../typing_notifier.dart';
import '../timeline_provider.dart';
import 'attachment_tray.dart';
import 'paste_attachment_action.dart';
import 'reply_preview.dart';
import '../voice_messages/voice_backends.dart';
import '../voice_messages/voice_playback.dart';
import '../voice_messages/voice_recorder_bar.dart';
import '../voice_messages/voice_recording.dart';
import '../../../l10n/l10n.dart';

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
  });

  /// Whether the box takes the focus as soon as it appears.
  final bool autofocus;

  final String roomId;
  final String roomName;

  /// The thread this composer writes in; null for the room itself.
  final String? threadRootId;

  @override
  ConsumerState<MessageComposer> createState() => _MessageComposerState();
}

class _MessageComposerState extends ConsumerState<MessageComposer> {
  /// Where this composer's draft, target, files and poll are kept.
  String get _scope =>
      composerScopeKey(widget.roomId, threadRootId: widget.threadRootId);

  final _controller = TextEditingController();
  final _focus = FocusNode();
  bool _sending = false;
  bool _hadText = false;

  TypingNotifier? _typing;

  /// The voice message being recorded here, if any.
  late final VoiceRecording _voice = VoiceRecording(
    createRecorder: ref.read(voiceRecorderFactoryProvider),
    directory: ref.read(voiceTempDirectoryProvider),
  )..onLimitReached = _sendVoiceDraft;

  /// Whether the input row gives way to the recorder.
  bool get _recordingVoice =>
      _voice.isActive || _voice.phase == VoiceRecordingPhase.failed;

  /// The `@…` being completed, and where it starts in the text.
  ///
  /// Null whenever the popup is closed, which is most of the time.
  ({String query, int start})? _mention;

  /// Which suggestion the arrow keys are on.
  int _mentionIndex = 0;

  /// What was in the box before an edit replaced it, given back when the edit
  /// is sent or abandoned. Starting an edit must not cost a half-written
  /// message.
  String? _stashedDraft;

  @override
  void initState() {
    super.initState();

    final room = ref.read(clientProvider).getRoomById(widget.roomId);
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
    // text; rebuild when that flips, not on every keystroke.
    _controller.addListener(() {
      final hasText = _controller.text.trim().isNotEmpty;
      if (hasText != _hadText && mounted) setState(() => _hadText = hasText);
    });

    // Withdrawn on blur as well as on send: leaving the box to read something
    // else is not typing, and the badge would otherwise stand until the
    // server's own timeout.
    _focus.addListener(() {
      if (!_focus.hasFocus) unawaited(_typing?.stop());
    });
    // Restores what was typed here before. `ChatPanel` gives this widget a
    // `ValueKey(roomId)`, so `initState` runs once per room rather than the
    // `State` being reused across them — which is what used to carry one
    // room's draft into the next.
    final draft = ref.read(roomDraftProvider(_scope));
    final target = ref.read(composerTargetProvider(_scope));
    if (target is EditTarget) {
      // Came back mid-edit: the box holds the message being edited, and the
      // draft waits until the edit is done.
      _stashedDraft = draft;
      _setText(target.text);
    } else if (draft.isNotEmpty) {
      _controller.text = draft;
      _controller.selection = TextSelection.collapsed(offset: draft.length);
    }
  }

  bool get _editing => ref.read(composerTargetProvider(_scope)) is EditTarget;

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
      if (previous is! EditTarget) _stashedDraft = _controller.text;
      _setText(next.text);
    } else if (previous is EditTarget && next is! EditTarget) {
      final draft = _stashedDraft ?? '';
      _stashedDraft = null;
      _setText(draft);
      if (ref.read(chatPrefsProvider).keepDrafts) {
        ref.read(messageDraftsProvider.notifier).set(_scope, draft);
      }
    }
    _refreshMention();
    // Choosing "Reply" or "Edit" on a message is a request to type; the caret
    // should already be there.
    if (next != null && next != previous) _focus.requestFocus();
  }

  /// Held here rather than built inline: a fresh instance on every rebuild
  /// would reset the action's own re-entrancy guard, so a second Ctrl+V while
  /// the first clipboard read is still in flight would stage the image twice.
  late final _pasteAction = PasteAttachmentAction(
    onAttachments: _stageFromClipboard,
  );

  @override
  void dispose() {
    _voice.dispose();
    unawaited(_typing?.dispose());
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Records the draft, so it survives this widget being taken down.
  ///
  /// Which happens far more often than it looks: joining a call swaps the
  /// conversation out for the grid, and a settings action that invalidates the
  /// account-sync provider rebuilds the whole shell. Neither is navigation the
  /// user would describe as leaving the room.
  void _onChanged(String text) {
    _typing?.onChanged(text);
    _refreshMention();
    // The text of a message being edited is not a draft of a new one.
    if (_editing) return;
    if (!ref.read(chatPrefsProvider).keepDrafts) return;
    ref.read(messageDraftsProvider.notifier).set(_scope, text);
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

  Future<void> _send() async {
    if (_sending) return;

    final text = _controller.text;
    final attachments = ref.read(roomAttachmentsProvider(_scope));
    final target = ref.read(composerTargetProvider(_scope));

    if (target is EditTarget) {
      await _sendEdit(target, text);
      return;
    }

    final poll = ref.read(roomPollDraftProvider(_scope));
    if (text.trim().isEmpty && attachments.isEmpty && poll == null) return;
    // Enter must not silently discard the file the server would refuse.
    if (attachments.any((attachment) => !attachment.isValid)) return;
    // Nor send half a poll.
    if (poll != null && !poll.isComplete) return;
    // In the floating card every message of a send answers the reply; the
    // legacy composer keeps answering it once.
    final replyEach = context.shapes.floating;

    // Cleared first so the field feels instant; the local echo appears in the
    // timeline before the request completes anyway.
    _controller.clear();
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

      // In the order of the blocks: the poll, then the files or the text.
      if (poll != null) {
        ref.read(pollDraftsProvider.notifier).clear(_scope);
        await controller.sendPoll(
          question: poll.question.trim(),
          answers: poll.filledOptions,
          disclosed: poll.disclosed,
          inReplyTo: inReplyTo,
          threadRootId: widget.threadRootId,
        );
      }

      if (attachments.isEmpty) {
        await controller.send(
          text,
          candidates: ref.read(mentionCandidatesProvider(widget.roomId)),
          inReplyTo: inReplyTo,
          threadRootId: widget.threadRootId,
        );
      } else {
        await _sendAttachments(
          controller,
          attachments,
          text,
          inReplyTo,
          replyEach: replyEach,
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
      _focus.requestFocus();
    }
  }

  /// Sends the edit and gives the box back to whatever was being written.
  ///
  /// Emptying the text and pressing Enter abandons the edit rather than
  /// sending an empty message in its place; removing a message is a different
  /// act from editing it. Staged attachments stay in the tray for the next
  /// message — an edit can only change text.
  Future<void> _sendEdit(EditTarget target, String text) async {
    // Clearing the target is what restores the stashed draft.
    ref.read(composerTargetsProvider.notifier).clear(_scope);
    unawaited(_typing?.stop());
    setState(() => _sending = true);
    try {
      await ref
          .read(timelineControllerProvider(widget.roomId))
          .edit(
            target.event,
            text,
            currentText: target.text,
            candidates: ref.read(mentionCandidatesProvider(widget.roomId)),
          );
    } finally {
      if (mounted) setState(() => _sending = false);
      _focus.requestFocus();
    }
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
        .edit(newest.original, text: editableText(newest.shown), scope: _scope);
    return true;
  }

  Future<void> _startVoice() async {
    // Two sounds at once helps nobody: whatever plays stops.
    ref.read(voicePlaybackProvider).pauseAll();
    await _voice.start();
  }

  Future<void> _stopAndSendVoice() async {
    final draft = await _voice.stop();
    if (draft != null) _sendVoiceDraft(draft);
  }

  void _sendVoiceDraft(VoiceDraft draft) {
    if (!mounted) return;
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
    _focus.requestFocus();
  }

  Future<void> _sendAttachments(
    TimelineController controller,
    List<PendingAttachment> attachments,
    String caption,
    Event? inReplyTo, {
    bool replyEach = false,
  }) async {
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

    // Cleared before the upload, not after: sendFileEvent already shows a
    // pending tile in the timeline, so leaving the chips up would show the same
    // files twice for the length of the upload.
    ref.read(attachmentDraftsProvider.notifier).clear(_scope);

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
        replyEach: replyEach,
        threadRootId: widget.threadRootId,
      ),
    );
  }

  Future<void> _pickFiles({bool media = false}) async {
    final paths = media ? await pickMediaPaths() : await pickAttachmentPaths();
    if (!mounted) return;
    await stagePaths(ref, roomId: _scope, paths: paths);
  }

  /// Stages whatever a paste turned up. Returns false to let the normal text
  /// paste proceed untouched.
  Future<bool> _stageFromClipboard(IncomingAttachments found) async {
    if (!mounted) return false;
    return stageIncoming(ref, roomId: _scope, incoming: found);
  }

  /// Recomputes the completion from the caret, and closes it when there is no
  /// `@` run under it.
  void _refreshMention() {
    final selection = _controller.selection;
    // A range selection is not a caret, and completing into one would replace
    // text somebody had deliberately highlighted.
    final query = selection.isCollapsed
        ? mentionQuery(_controller.text, selection.baseOffset)
        : null;

    if (query == _mention) return;
    setState(() {
      _mention = query;
      _mentionIndex = 0;
    });
  }

  List<MentionCandidate> get _suggestions {
    final mention = _mention;
    if (mention == null) return const [];
    return rankMentions(
      ref.read(mentionCandidatesProvider(widget.roomId)),
      mention.query,
    );
  }

  void _accept(MentionCandidate candidate) {
    final mention = _mention;
    if (mention == null) return;

    final result = applyMention(
      text: _controller.text,
      start: mention.start,
      cursor: _controller.selection.baseOffset,
      candidate: candidate,
    );

    _controller.value = TextEditingValue(
      text: result.text,
      selection: TextSelection.collapsed(offset: result.cursor),
    );
    setState(() => _mention = null);
    _onChanged(result.text);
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

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final keyboard = HardwareKeyboard.instance;
    if ((keyboard.isControlPressed || keyboard.isMetaPressed) &&
        !keyboard.isAltPressed) {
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
    final suggestions = _mention == null
        ? const <MentionCandidate>[]
        : _suggestions;
    if (suggestions.isNotEmpty) {
      switch (event.logicalKey) {
        case LogicalKeyboardKey.tab:
        case LogicalKeyboardKey.enter:
          _accept(suggestions[_mentionIndex.clamp(0, suggestions.length - 1)]);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowDown:
          setState(
            () => _mentionIndex = (_mentionIndex + 1) % suggestions.length,
          );
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowUp:
          setState(
            () => _mentionIndex =
                (_mentionIndex - 1 + suggestions.length) % suggestions.length,
          );
          return KeyEventResult.handled;
        case LogicalKeyboardKey.escape:
          setState(() => _mention = null);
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
      ref.read(composerTargetsProvider.notifier).clear(_scope);
      return KeyEventResult.handled;
    }

    if (event.logicalKey != LogicalKeyboardKey.enter) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isShiftPressed) {
      return KeyEventResult.ignored; // let the newline through
    }
    // Settings › Chat: Ctrl+Enter sends and a plain Enter is a new line.
    if (ref.read(chatPrefsProvider).ctrlEnterSends &&
        !(keys.isControlPressed || keys.isMetaPressed)) {
      _insertNewline();
      return KeyEventResult.handled;
    }
    _send();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final metrics = context.metrics;
    final attachments = ref.watch(roomAttachmentsProvider(_scope));
    final blocked = attachments.any((attachment) => !attachment.isValid);

    final suggestions = _mention == null
        ? const <MentionCandidate>[]
        : _suggestions;

    final target = ref.watch(composerTargetProvider(_scope));
    ref.listen<ComposerTarget?>(
      composerTargetProvider(_scope),
      _onTargetChanged,
    );
    ref.listen<ComposerInsertion?>(composerInsertProvider, (_, next) {
      if (next != null && next.roomId == _scope) _insert(next.text);
    });

    if (context.shapes.floating) {
      return _floatingCard(context, target, suggestions, attachments, blocked);
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(
        metrics.contentPadding,
        0,
        metrics.contentPadding,
        24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Above the box rather than floating over the timeline: an overlay
          // would need a `CompositedTransformFollower` and would still be
          // wrong the moment the composer grew to two lines. This just pushes
          // the input down, which is what every other client does.
          if (suggestions.isNotEmpty)
            _MentionList(
              suggestions: suggestions,
              selected: _mentionIndex.clamp(0, suggestions.length - 1),
              onPick: _accept,
            ),
          if (target != null)
            _TargetBanner(
              target: target,
              onCancel: () =>
                  ref.read(composerTargetsProvider.notifier).clear(_scope),
            ),
          _inputBox(context, colors, attachments, blocked),
        ],
      ),
    );
  }

  SpellCheckConfiguration _spellCheck(AppPalette colors) {
    final (enabled, language) = ref.watch(
      chatPrefsProvider.select((p) => (p.spellCheck, p.spellCheckLanguage)),
    );
    return composerSpellCheck(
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
    List<MentionCandidate> suggestions,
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
      EditTarget() => l10n.editMessage,
      _ when attachments.isNotEmpty => l10n.addCaption,
      _ when poll != null => l10n.addMessageOptional,
      ReplyTarget() => l10n.replyReplyName(replyName ?? ''),
      _ when widget.threadRootId != null => l10n.replyThread2,
      _ => l10n.messageRoomHint(widget.roomName),
    };

    final showBar = ref.watch(
      chatPrefsProvider.select((prefs) => prefs.showFormattingBar),
    );

    final canSend =
        !_sending &&
        !blocked &&
        !pollUnfinished &&
        (hasText || attachments.isNotEmpty || poll != null);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (suggestions.isNotEmpty)
          _MentionList(
            suggestions: suggestions,
            selected: _mentionIndex.clamp(0, suggestions.length - 1),
            onPick: _accept,
          ),
        FloatingCard(
          key: const Key('composer_card'),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (target != null)
                ComposerTargetBlock(
                  target: target,
                  onCancel: () =>
                      ref.read(composerTargetsProvider.notifier).clear(_scope),
                ),
              if (poll != null && target is! EditTarget)
                PollBlock(roomId: _scope),
              if (attachments.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
                  child: AttachmentTray(roomId: _scope, bare: true),
                ),
              if (note != null) ComposerSendNote(text: note),
              if (showBar)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
                  child: FormattingBar(onFormat: _format),
                ),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 54),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: _recordingVoice
                      ? VoiceRecorderBar(
                          recording: _voice,
                          onSend: () => unawaited(_stopAndSendVoice()),
                          sendButton: (onPressed) => ComposerSendButton(
                            tooltip: l10n.sendVoiceMessage,
                            onPressed: onPressed,
                          ),
                        )
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          spacing: 6,
                          children: [
                            Builder(
                              builder: (buttonContext) => ComposerIconButton(
                                key: const Key('composer_add'),
                                icon: Icons.add,
                                tooltip: l10n.add,
                                selected: _addMenuOpen,
                                turns: _addMenuOpen ? 0.125 : 0,
                                onPressed: _sending || target is EditTarget
                                    ? null
                                    : () => _openAddMenu(buttonContext),
                              ),
                            ),
                            Expanded(child: _textField(context, colors, hint)),
                            ComposerIconButton(
                              key: const Key('composer_formatting'),
                              icon: Icons.text_format,
                              tooltip: showBar
                                  ? l10n.hideFormatting
                                  : l10n.showFormatting,
                              selected: showBar,
                              onPressed: _toggleFormattingBar,
                            ),
                            Builder(
                              builder: (buttonContext) => ComposerIconButton(
                                key: const Key('composer_emoji'),
                                icon: Icons.sentiment_satisfied_alt_outlined,
                                tooltip: l10n.emojiStickers,
                                selected: _emojiOpen,
                                onPressed: () => _openEmoji(buttonContext),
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
                                onPressed: _sending
                                    ? null
                                    : () => unawaited(_startVoice()),
                              ),
                            ComposerSendButton(
                              sending: _sending,
                              tooltip: blocked
                                  ? l10n.removeFilesServerWill
                                  : pollUnfinished
                                  ? l10n.pollNeedsQuestionTwo
                                  : l10n.send,
                              onPressed: canSend ? _send : null,
                            ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ],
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
    if (mounted) _focus.requestFocus();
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
    final picked = await askForLocation(context);
    if (picked == null || !mounted) return;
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
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(l10n.couldNotShareLocation(error))),
      );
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

  Widget _inputBox(
    BuildContext context,
    AppPalette colors,
    List<PendingAttachment> attachments,
    bool blocked,
  ) {
    final showBar = ref.watch(
      chatPrefsProvider.select((prefs) => prefs.showFormattingBar),
    );
    return Container(
      decoration: BoxDecoration(
        color: colors.inputBackground,
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AttachmentTray(roomId: _scope),
          if (showBar)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: FormattingBar(onFormat: _format),
            ),
          if (_recordingVoice)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: VoiceRecorderBar(
                recording: _voice,
                onSend: () => unawaited(_stopAndSendVoice()),
              ),
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: _textField(
                    context,
                    colors,
                    _editing
                        ? l10n.editMessage
                        : attachments.isEmpty
                        ? (widget.threadRootId != null
                              ? l10n.replyThread
                              : l10n.messageRoomHint(widget.roomName))
                        : l10n.addCaption2,
                  ),
                ),
                IconButton(
                  key: const Key('composer_formatting'),
                  onPressed: _toggleFormattingBar,
                  iconSize: 20,
                  color: showBar ? colors.textHeader : colors.textMuted,
                  tooltip: showBar ? l10n.hideFormatting : l10n.showFormatting,
                  icon: const Icon(Icons.text_format),
                ),
                if (canRecordVoiceMessages)
                  IconButton(
                    key: const Key('composer_voice'),
                    onPressed: _sending || _editing
                        ? null
                        : () => unawaited(_startVoice()),
                    iconSize: 20,
                    color: colors.textMuted,
                    tooltip: l10n.recordVoiceMessage,
                    icon: const Icon(Icons.mic_none),
                  ),
                IconButton(
                  onPressed: _sending ? null : _pickFiles,
                  iconSize: 20,
                  color: colors.textMuted,
                  tooltip: l10n.attachFile,
                  icon: const Icon(Icons.attach_file),
                ),
                IconButton(
                  onPressed: _sending || blocked ? null : _send,
                  iconSize: 20,
                  color: colors.textMuted,
                  tooltip: blocked ? l10n.removeFilesServerWill : l10n.send,
                  icon: _sending
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.textMuted,
                          ),
                        )
                      : const Icon(Icons.send),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// What the next send is about, drawn as a strip above the input.
class _TargetBanner extends StatelessWidget {
  const _TargetBanner({required this.target, required this.onCancel});

  final ComposerTarget target;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final event = target.event;
    final name = displaySafeName(
      event.senderFromMemoryOrFallback.calcDisplayname(),
    );

    final (icon, label) = switch (target) {
      ReplyTarget() => (Icons.reply, l10n.replyingName(name)),
      EditTarget() => (Icons.edit_outlined, l10n.editingMessage),
    };

    return Container(
      key: const Key('composer_target_banner'),
      decoration: BoxDecoration(
        color: colors.inputBackgroundAlt,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      child: Row(
        children: [
          Icon(icon, size: 16, color: colors.textMuted),
          const SizedBox(width: 8),
          Text(
            label,
            style: context.text.timestamp.copyWith(
              color: colors.textHeader,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              messageSnippet(event),
              style: context.text.timestamp.copyWith(color: colors.textMuted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            key: const Key('composer_target_cancel'),
            onPressed: onCancel,
            tooltip: l10n.cancelEsc,
            icon: const Icon(Icons.close),
            iconSize: 16,
            color: colors.textMuted,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

/// The `@` completion, drawn above the composer.
///
/// Keyboard-first: the arrow keys move the highlight and Tab or Enter accepts,
/// which is what people type without being told. Clicking works too, for the
/// people who look.
class _MentionList extends StatelessWidget {
  const _MentionList({
    required this.suggestions,
    required this.selected,
    required this.onPick,
  });

  final List<MentionCandidate> suggestions;
  final int selected;
  final ValueChanged<MentionCandidate> onPick;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: colors.floatingSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.divider),
      ),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, candidate) in suggestions.indexed)
            Hoverable(
              onTap: () => onPick(candidate),
              builder: (context, hovered) => Container(
                color: index == selected
                    ? (context.shapes.floating
                          ? colors.cardSelected
                          : colors.listItemSelected)
                    : hovered
                    ? colors.listItemHover
                    : Colors.transparent,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                child: Row(
                  children: [
                    MxAvatar(
                      name: candidate.displayName,
                      seed: candidate.userId,
                      mxcUri: candidate.avatarMxc,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        candidate.displayName,
                        style: context.text.messageBody,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    // The id as well as the name, for the same reason the
                    // profile dialog shows it: two people can share a display
                    // name, and picking the wrong one is silent.
                    Flexible(
                      child: Text(
                        candidate.userId,
                        style: context.text.timestamp,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
