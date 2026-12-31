// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/matrix/group_chats.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../common/app_splash.dart';
import '../../common/short_space.dart';
import '../../people/plain_chat.dart';
import '../../shell/floating/user_card.dart';
import '../composer_target.dart';
import '../message_item.dart';
import '../timeline_controller.dart';
import '../timeline_provider.dart';
import '../widgets/date_separator.dart';
import '../widgets/message_composer.dart';
import '../widgets/message_tile.dart';
import '../widgets/system_event_tile.dart';
import '../../../l10n/l10n.dart';

/// One thread: its root, every message in it, and a composer that writes
/// into it.
///
/// Shares the room's timeline rather than opening a second one: the thread's
/// messages arrive by the room's sync anyway, and the timeline already folds
/// edits and reactions onto them.
class ThreadView extends ConsumerWidget {
  const ThreadView({
    super.key,
    required this.roomId,
    required this.rootId,
    this.onBack,
    this.onClose,
    this.autofocus = false,
    this.onAutofocus,
  });

  final String roomId;
  final String rootId;

  /// Back to the list of threads, where there is one.
  final VoidCallback? onBack;

  /// Shown as a close button.
  final VoidCallback? onClose;

  /// Whether the composer takes the focus straight away.
  final bool autofocus;

  /// Called once [autofocus] has been acted on.
  final VoidCallback? onAutofocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) => _ThreadView(
    // Another one opens once the rooms were loaded anew.
    key: ObjectKey(ref.watch(timelineControllerProvider(roomId))),
    roomId: roomId,
    rootId: rootId,
    onBack: onBack,
    onClose: onClose,
    autofocus: autofocus,
    onAutofocus: onAutofocus,
  );
}

class _ThreadView extends ConsumerStatefulWidget {
  const _ThreadView({
    super.key,
    required this.roomId,
    required this.rootId,
    required this.onBack,
    required this.onClose,
    required this.autofocus,
    required this.onAutofocus,
  });

  final String roomId;
  final String rootId;
  final VoidCallback? onBack;
  final VoidCallback? onClose;
  final bool autofocus;
  final VoidCallback? onAutofocus;

  @override
  ConsumerState<_ThreadView> createState() => _ThreadViewState();
}

class _ThreadViewState extends ConsumerState<_ThreadView> {
  final _scroll = ScrollController();
  late final TimelineController _controller;
  bool _loaded = false;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _controller = ref.read(timelineControllerProvider(widget.roomId));
    _controller.addListener(_maybeLoad);
    _maybeLoad();
  }

  @override
  void dispose() {
    _controller.removeListener(_maybeLoad);
    _scroll.dispose();
    super.dispose();
  }

  /// Fetches the thread once the room's timeline is open.
  void _maybeLoad() {
    if (_loaded || _loading) return;
    if (_controller.status != TimelineStatus.ready) return;
    _loading = true;
    unawaited(
      _controller.loadThread(widget.rootId).whenComplete(() {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _loaded = true;
        });
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // Keeps the room's timeline alive while the thread is open, also where
    // the room itself is not (a dialog over another room).
    final controller = ref.watch(timelineControllerProvider(widget.roomId));
    final room = ref.watch(clientProvider).getRoomById(widget.roomId);
    final roomName = room?.shownName() ?? '';

    return ComposerScope(
      threadRootId: widget.rootId,
      child: Column(
        key: const Key('thread_view'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
            child: Row(
              children: [
                if (widget.onBack case final back?)
                  CardIconButton(
                    key: const Key('thread_back'),
                    icon: Icons.arrow_back,
                    tooltip: l10n.allThreads,
                    size: 26,
                    onTap: back,
                  ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    l10n.thread,
                    style: context.text.channelNameActive.copyWith(
                      color: colors.textHeader,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (widget.onClose case final close?)
                  CardIconButton(
                    key: const Key('thread_close'),
                    icon: Icons.close,
                    tooltip: l10n.closeThread,
                    size: 26,
                    onTap: close,
                  ),
              ],
            ),
          ),
          Expanded(
            child: MessagesAndComposer(
              messages: ListenableBuilder(
                listenable: controller,
                builder: (context, _) {
                  final items = controller.threadItems(widget.rootId);
                  if (items.isEmpty) {
                    if (!_loaded ||
                        controller.status == TimelineStatus.loading) {
                      return AppSplash(transparent: true);
                    }
                    return Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        l10n.threadCouldNotLoaded,
                        textAlign: TextAlign.center,
                        style: context.text.subtitle,
                      ),
                    );
                  }
                  return Scrollbar(
                    controller: _scroll,
                    child: ListView.builder(
                      key: const Key('thread_messages'),
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.only(bottom: 8),
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final item = items[index];
                        return switch (item) {
                          MessageItem() => MessageTile(
                            key: ValueKey(item.key),
                            event: item.event,
                            original: item.original,
                            edited: item.edited,
                            reactions: item.reactions,
                            showHeader: item.showHeader,
                          ),
                          SystemItem() => SystemEventTile(
                            key: ValueKey(item.key),
                            event: item.event,
                            declinedBy: item.declinedBy,
                          ),
                          DateSeparatorItem() => DateSeparator(
                            key: ValueKey(item.key),
                            date: item.date,
                          ),
                        };
                      },
                    ),
                  );
                },
              ),
              composer: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: PlainChatNote(
                  roomId: widget.roomId,
                  composer: MessageComposer(
                    key: ValueKey(
                      composerScopeKey(
                        widget.roomId,
                        threadRootId: widget.rootId,
                      ),
                    ),
                    roomId: widget.roomId,
                    roomName: roomName,
                    threadRootId: widget.rootId,
                    autofocus: widget.autofocus,
                    onAutofocus: widget.onAutofocus,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
