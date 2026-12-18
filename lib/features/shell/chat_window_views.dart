// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../theme/theme_context.dart';
import '../../theme/theme_controller.dart';
import '../chat/chat_panel.dart';
import '../rooms/room_list_provider.dart';
import '../settings/system/system_prefs.dart';
import 'chat_window_scope.dart';
import 'chat_windows.dart';
import 'floating/floating_card.dart';
import 'floating/side_card.dart';

/// The views of the chat windows (`chat_windows.dart`), one [View] each.
///
/// Hung beside the main window's tree with a [ViewAnchor] in `app.dart`, so it
/// sits under the same `ProviderScope`: the windows read the same client and
/// the same state as the main window, not a copy.
class ChatWindowViews extends ConsumerStatefulWidget {
  const ChatWindowViews({super.key});

  @override
  ConsumerState<ChatWindowViews> createState() => _ChatWindowViewsState();
}

class _ChatWindowViewsState extends ConsumerState<ChatWindowViews>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Also called when a view goes. One whose window the runner destroyed on
  /// its own takes its entry along, or the main window would keep pointing
  /// at a window that is not there.
  @override
  void didChangeMetrics() {
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    final windows = ref.read(chatWindowsProvider.notifier);
    for (final entry in ref.read(chatWindowsProvider)) {
      if (dispatcher.view(id: entry.viewId) == null) {
        windows.viewGone(entry.viewId);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = ref.watch(chatWindowsProvider);
    // The binding's, not `PlatformDispatcher.instance`: under test it wraps
    // each view, as tests expect to find them.
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    return ViewCollection(
      views: [
        for (final entry in entries)
          if (dispatcher.view(id: entry.viewId) case final view?)
            View(
              key: ValueKey(entry.viewId),
              view: view,
              child: ChatWindowApp(entry: entry),
            ),
      ],
    );
  }
}

/// One chat window: its own app shell (theme, language, navigator for its
/// dialogs) around the chat.
class ChatWindowApp extends ConsumerStatefulWidget {
  const ChatWindowApp({super.key, required this.entry});

  final ChatWindowEntry entry;

  @override
  ConsumerState<ChatWindowApp> createState() => _ChatWindowAppState();
}

class _ChatWindowAppState extends ConsumerState<ChatWindowApp> {
  @override
  void initState() {
    super.initState();
    // The window was made hidden; it shows once there is something in it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(chatWindowPlatformProvider).show(widget.entry.viewId);
    });
  }

  void _close() =>
      ref.read(chatWindowsProvider.notifier).close(widget.entry.viewId);

  /// Closing the window by hand puts the chat back in the main window.
  void _bringBack() =>
      ref.read(chatWindowsProvider.notifier).bringBack(widget.entry.viewId);

  @override
  Widget build(BuildContext context) {
    final roomId = widget.entry.roomId;
    final name = ref.watch(roomHeaderProvider(roomId).select((h) => h?.name));
    ref.listen(roomHeaderProvider(roomId).select((h) => h?.name), (_, next) {
      if (next == null) {
        // The room was left, or is gone: the window has nothing to show.
        _close();
      } else {
        ref
            .read(chatWindowsProvider.notifier)
            .retitle(widget.entry.viewId, next);
      }
    });

    // Above the app, so its dialogs and cards know where they are too.
    return ChatWindowScope(
      viewId: widget.entry.viewId,
      child: FollowWindowFocus(
        active: widget.entry.active,
        child: MaterialApp(
          title: name ?? 'Hardline',
          debugShowCheckedModeBanner: false,
          theme: ref.watch(themeDataProvider),
          locale: ref.watch(appLocaleProvider),
          supportedLocales: kSupportedLocales,
          localizationsDelegates: kLocalizationsDelegates,
          builder: (context, child) => L10nScope(child: child),
          home: CallbackShortcuts(
            bindings: {
              // As in a browser tab or an editor window.
              const SingleActivator(LogicalKeyboardKey.keyW, control: true):
                  _bringBack,
              const SingleActivator(LogicalKeyboardKey.keyW, meta: true):
                  _bringBack,
            },
            child: Builder(
              builder: (context) => Scaffold(
                key: Key('chat_window_$roomId'),
                backgroundColor: context.colors.timelineBackground,
                body: _WindowBody(entry: widget.entry),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The chat, and the members card beside it while it is open. The window
/// grew by the card's width when it opened (`ChatWindows.toggleMembers`), so
/// the chat keeps its own.
class _WindowBody extends ConsumerWidget {
  const _WindowBody({required this.entry});

  final ChatWindowEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chat = ChatPanel(roomId: entry.roomId);
    final membersOpen = ref.watch(
      chatWindowsProvider.select(
        (entries) =>
            entries.any((e) => e.viewId == entry.viewId && e.membersOpen),
      ),
    );
    final floating = context.shapes.floating;
    final members = RoomMembersList(roomId: entry.roomId);
    // The same Row either way, so the chat keeps its scroll position and
    // composer when the card comes and goes.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: chat),
        if (!membersOpen)
          const SizedBox.shrink()
        else if (floating)
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 10, 10, 10),
            child: SizedBox(
              key: const Key('chat_window_members_card'),
              width: kMembersCardWidth,
              child: FloatingCard(radius: 16, child: members),
            ),
          )
        else
          Container(
            key: const Key('chat_window_members_card'),
            width: kMembersCardWidth + 10,
            decoration: BoxDecoration(
              color: context.colors.roomSidebar,
              border: Border(left: BorderSide(color: context.colors.divider)),
            ),
            child: members,
          ),
      ],
    );
  }
}

/// Takes the keyboard into its window's view when the window comes to the
/// front, back to what had it there last.
///
/// The engine has one keyboard focus for all its views, and a window brought
/// to the front by its title bar or the taskbar need not move it: what is
/// typed would still go to the other window's chat.
class FollowWindowFocus extends StatefulWidget {
  const FollowWindowFocus({
    super.key,
    required this.active,
    required this.child,
  });

  /// Whether the window is in front, as the runner reports it.
  final bool active;
  final Widget child;

  @override
  State<FollowWindowFocus> createState() => _FollowWindowFocusState();
}

class _FollowWindowFocusState extends State<FollowWindowFocus> {
  final _scope = FocusScopeNode(debugLabel: 'window');

  @override
  void didUpdateWidget(FollowWindowFocus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active && !_scope.hasFocus) {
      _scope.requestFocus();
    }
  }

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FocusScope(node: _scope, child: widget.child);
}
