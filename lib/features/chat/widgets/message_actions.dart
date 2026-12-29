// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../common/context_card.dart';
import '../devtools/source_view.dart';
import '../report_content.dart';
import '../composer_target.dart';
import '../forwarding.dart';
import '../message_content.dart';
import '../message_deletion.dart';
import '../message_permalink.dart';
import 'delete_message.dart';
import '../threads/open_thread.dart';
import '../threads/thread_summary.dart';
import 'forward_dialog.dart';
import '../pinned_messages.dart';
import 'pinned_banner.dart';
import 'reaction_row.dart';
import 'reply_preview.dart';
import '../../../l10n/l10n.dart';
import '../../common/notice.dart';

/// The small bar of actions that appears over a message while it is hovered.
///
/// Drawn by `MessageTile` in its top-right corner. Shown on hover only, so a
/// screen of messages is not a screen of buttons — the same trade every
/// desktop chat client makes.
class MessageActionBar extends ConsumerWidget {
  const MessageActionBar({
    super.key,
    required this.original,
    required this.shown,
  });

  /// The message as first sent: relations point at its id.
  final Event original;

  /// What is on screen — the newest edit, if any. Editing starts from it.
  final Event shown;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    // A message the server has not accepted yet has no real id to point at.
    final canRelate = original.status.isSent;
    final text = copyableText(shown, original);
    // In a thread, Reply and Edit go to the thread's composer.
    final thread = ComposerScope.threadOf(context);
    final scope = thread == null
        ? null
        : composerScopeKey(original.roomId!, threadRootId: thread);
    // A thread starts from a message in the room, never from one already in
    // a thread: Matrix threads do not nest.
    final canThread = thread == null && canRelate && !isThreadReply(original);
    final pins = ref.watch(pinnedMessagesProvider(original.roomId!));
    final pinned = pins.contains(original.eventId);

    return Material(
      color: colors.floatingSurface,
      elevation: 2,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: colors.divider),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Builder(
              builder: (context) => MessageActionButton(
                key: const Key('message_action_react'),
                icon: Icons.add_reaction_outlined,
                tooltip: l10n.addReaction,
                onPressed: canRelate
                    ? () => pickAndReact(context, ref, original)
                    : null,
              ),
            ),
            MessageActionButton(
              key: const Key('message_action_reply'),
              icon: Icons.reply,
              tooltip: l10n.reply,
              onPressed: canRelate
                  ? () => ref
                        .read(composerTargetsProvider.notifier)
                        .replyTo(original, scope: scope)
                  : null,
            ),
            if (canThread)
              Builder(
                builder: (context) => MessageActionButton(
                  key: const Key('message_action_thread'),
                  icon: Icons.forum_outlined,
                  tooltip: l10n.replyThread,
                  onPressed: () => openThread(
                    context,
                    ref,
                    roomId: original.roomId!,
                    rootId: original.eventId,
                    focusComposer: true,
                  ),
                ),
              ),
            if (text != null) _CopyTextButton(text: text),
            if (canForward(original, shown))
              MessageActionButton(
                key: const Key('message_action_forward'),
                icon: Icons.shortcut,
                tooltip: l10n.forward,
                onPressed: () => ForwardDialog.show(context, shown),
              ),
            // Only for whoever may change the pins: a button that is refused
            // after the click teaches people not to trust the bar.
            if (pins.canEdit && canRelate && !original.redacted)
              MessageActionButton(
                key: const Key('message_action_pin'),
                icon: pinned ? Icons.push_pin : Icons.push_pin_outlined,
                tooltip: pinned ? l10n.unpin : l10n.pin,
                onPressed: () => pinOrReport(
                  context,
                  original.room,
                  original.eventId,
                  pinned: !pinned,
                ),
              ),
            if (isEditableByMe(original))
              MessageActionButton(
                key: const Key('message_action_edit'),
                icon: Icons.edit_outlined,
                tooltip: l10n.edit,
                onPressed: () => ref
                    .read(composerTargetsProvider.notifier)
                    .edit(
                      original,
                      text: editableText(shown, original),
                      scope: scope,
                    ),
              ),
            if (canDeleteMessage(original))
              Builder(
                builder: (context) => MessageActionButton(
                  key: const Key('message_action_delete'),
                  icon: Icons.delete_outline,
                  tooltip: deletesSomeoneElses(original)
                      ? l10n.removeModerator
                      : l10n.delete,
                  onPressed: () => deleteMessageFromBar(context, original),
                ),
              ),
            Builder(
              builder: (context) => MessageActionButton(
                key: const Key('message_action_more'),
                icon: Icons.more_horiz,
                tooltip: l10n.more,
                onPressed: () {
                  // The card's barrier ends the hover, which takes this bar
                  // (and [context] with it) away before an action runs. The
                  // root navigator is where the follow-up dialogs open anyway,
                  // and it stays. The actions are built now, while [ref] is
                  // still live.
                  final actions = _moreActions(
                    Navigator.of(context, rootNavigator: true).context,
                    ref,
                  );
                  showContextCard<void>(
                    context,
                    width: 200,
                    builder: (_) => ContextMenuCard(actions: actions),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

extension on MessageActionBar {
  /// The rarer actions, behind "…". [host] must outlive the bar: the card
  /// is closed, and the bar usually gone, by the time an action runs.
  List<CardAction> _moreActions(BuildContext host, WidgetRef ref) {
    final client = ref.read(clientProvider);
    final mine = original.senderId == client.userID;
    return [
      // A message still on its way has no id a link could point at.
      if (original.status.isSent)
        CardAction(
          key: const Key('message_action_copy_link'),
          label: l10n.copyLink,
          icon: Icons.link,
          onTap: () => copyMessageLink(host, original),
        ),
      CardAction(
        key: const Key('message_action_source'),
        label: l10n.viewSource,
        icon: Icons.code,
        onTap: () => showEventSource(host, original),
      ),
      if (!mine && original.status.isSent)
        CardAction(
          key: const Key('message_action_report'),
          label: l10n.report2,
          icon: Icons.flag_outlined,
          danger: true,
          onTap: () => reportContent(
            host,
            client: client,
            target: ReportTarget.message,
            roomId: original.roomId!,
            eventId: original.eventId,
          ),
        ),
    ];
  }
}

/// Copies the whole message, and says so by turning into a tick for a
/// moment: the clipboard itself gives no sign that anything happened.
class _CopyTextButton extends StatefulWidget {
  const _CopyTextButton({required this.text});

  final String text;

  @override
  State<_CopyTextButton> createState() => _CopyTextButtonState();
}

class _CopyTextButtonState extends State<_CopyTextButton> {
  Timer? _reset;
  bool _copied = false;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (!mounted) return;
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return MessageActionButton(
      key: const Key('message_action_copy'),
      icon: _copied ? Icons.check : Icons.copy_outlined,
      tooltip: _copied ? l10n.copied : l10n.copyText,
      onPressed: _copy,
    );
  }
}

/// One icon in [MessageActionBar].
class MessageActionButton extends StatelessWidget {
  const MessageActionButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon),
      iconSize: 18,
      color: context.colors.textMuted,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 32, height: 30),
      padding: EdgeInsets.zero,
    );
  }
}

/// Everything [MessageActionBar] offers, as rows: the phone layout's sheet
/// for a message held down, which has no hover bar and no right-click.
///
/// [host] must outlive the sheet, which is closed by the time an action runs,
/// and so must [ref]: the sheet's own, not the message's, which may scroll
/// away meanwhile. [thread] is the thread the message is shown in, read where
/// it is. Reactions are not here: the sheet shows them as a row of their own.
List<CardAction> messageSheetActions(
  BuildContext host,
  WidgetRef ref, {
  required Event original,
  required Event shown,
  required String? thread,
}) {
  final groups = _messageRows(
    host,
    ref,
    original: original,
    shown: shown,
    thread: thread,
    keyPrefix: 'message_sheet',
  );
  return [...groups.main, ?groups.delete, ...groups.more, ?groups.report];
}

/// The same rows for the menu of a right-click: grouped, with what cannot be
/// taken back at the end. [host], [ref] and [thread] are as in
/// [messageSheetActions]. [threadOverWindow] opens a thread as a card over
/// the window, for a chat window, which [host] may not know it is in.
List<CardAction> messageMenuActions(
  BuildContext host,
  WidgetRef ref, {
  required Event original,
  required Event shown,
  required String? thread,
  required bool threadOverWindow,
}) {
  final groups = _messageRows(
    host,
    ref,
    original: original,
    shown: shown,
    thread: thread,
    threadOverWindow: threadOverWindow,
    keyPrefix: 'message_menu',
  );
  final last = [?groups.delete, ?groups.report];
  return [
    ...groups.main,
    if (groups.main.isNotEmpty) kContextDivider,
    ...groups.more,
    if (last.isNotEmpty) kContextDivider,
    ...last,
  ];
}

typedef _MessageRows = ({
  List<CardAction> main,
  List<CardAction> more,
  CardAction? delete,
  CardAction? report,
});

/// The rows of both menus. The same rules as in [MessageActionBar] decide
/// what is offered, so a message cannot be pinned or edited from a menu where
/// the bar would not allow it.
_MessageRows _messageRows(
  BuildContext host,
  WidgetRef ref, {
  required Event original,
  required Event shown,
  required String? thread,
  required String keyPrefix,
  bool threadOverWindow = false,
}) {
  final canRelate = original.status.isSent;
  final text = copyableText(shown, original);
  final scope = thread == null
      ? null
      : composerScopeKey(original.roomId!, threadRootId: thread);
  final canThread = thread == null && canRelate && !isThreadReply(original);
  final pins = ref.read(pinnedMessagesProvider(original.roomId!));
  final pinned = pins.contains(original.eventId);
  final client = ref.read(clientProvider);
  final mine = original.senderId == client.userID;
  final targets = ref.read(composerTargetsProvider.notifier);
  final notices = Notices.maybeOf(host);

  return (
    main: [
      if (canRelate)
        CardAction(
          key: Key('${keyPrefix}_reply'),
          label: l10n.reply,
          icon: Icons.reply,
          onTap: () => targets.replyTo(original, scope: scope),
        ),
      if (canThread)
        CardAction(
          key: Key('${keyPrefix}_thread'),
          label: l10n.replyThread,
          icon: Icons.forum_outlined,
          onTap: () => openThread(
            host,
            ref,
            roomId: original.roomId!,
            rootId: original.eventId,
            focusComposer: true,
            overWindow: threadOverWindow,
          ),
        ),
      if (text != null)
        CardAction(
          key: Key('${keyPrefix}_copy'),
          label: l10n.copyText,
          icon: Icons.copy_outlined,
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: text));
            notices?.done(l10n.copied);
          },
        ),
      if (canForward(original, shown))
        CardAction(
          key: Key('${keyPrefix}_forward'),
          label: l10n.forward,
          icon: Icons.shortcut,
          onTap: () => ForwardDialog.show(host, shown),
        ),
      if (pins.canEdit && canRelate && !original.redacted)
        CardAction(
          key: Key('${keyPrefix}_pin'),
          label: pinned ? l10n.unpin : l10n.pin,
          icon: pinned ? Icons.push_pin : Icons.push_pin_outlined,
          onTap: () => pinOrReport(
            host,
            original.room,
            original.eventId,
            pinned: !pinned,
          ),
        ),
      if (isEditableByMe(original))
        CardAction(
          key: Key('${keyPrefix}_edit'),
          label: l10n.edit,
          icon: Icons.edit_outlined,
          onTap: () => targets.edit(
            original,
            text: editableText(shown, original),
            scope: scope,
          ),
        ),
    ],
    more: [
      if (canRelate)
        CardAction(
          key: Key('${keyPrefix}_copy_link'),
          label: l10n.copyLink,
          icon: Icons.link,
          onTap: () => copyMessageLink(host, original),
        ),
      CardAction(
        key: Key('${keyPrefix}_source'),
        label: l10n.viewSource,
        icon: Icons.code,
        onTap: () => showEventSource(host, original),
      ),
    ],
    delete: canDeleteMessage(original)
        ? CardAction(
            key: Key('${keyPrefix}_delete'),
            label: deletesSomeoneElses(original)
                ? l10n.removeModerator
                : l10n.delete,
            icon: Icons.delete_outline,
            danger: true,
            onTap: () => deleteMessageFromBar(host, original),
          )
        : null,
    report: !mine && original.status.isSent
        ? CardAction(
            key: Key('${keyPrefix}_report'),
            label: l10n.report2,
            icon: Icons.flag_outlined,
            danger: true,
            onTap: () => reportContent(
              host,
              client: client,
              target: ReportTarget.message,
              roomId: original.roomId!,
              eventId: original.eventId,
            ),
          )
        : null,
  );
}
