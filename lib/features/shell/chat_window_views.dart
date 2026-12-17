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
import 'chat_windows.dart';

/// The views of the chat windows (`chat_windows.dart`), one [View] each.
///
/// Hung beside the main window's tree with a [ViewAnchor] in `app.dart`, so it
/// sits under the same `ProviderScope`: the windows read the same client and
/// the same state as the main window, not a copy.
class ChatWindowViews extends ConsumerWidget {
  const ChatWindowViews({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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

/// Tells what is below it that it is drawn in a chat window, where what is
/// about the main window (the side card) has no place.
class ChatWindowScope extends InheritedWidget {
  const ChatWindowScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ChatWindowScope>() != null;

  @override
  bool updateShouldNotify(ChatWindowScope oldWidget) => false;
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

    return MaterialApp(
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
          const SingleActivator(LogicalKeyboardKey.keyW, control: true): _close,
          const SingleActivator(LogicalKeyboardKey.keyW, meta: true): _close,
        },
        child: ChatWindowScope(
          child: Builder(
            builder: (context) => Scaffold(
              key: Key('chat_window_$roomId'),
              backgroundColor: context.colors.timelineBackground,
              body: ChatPanel(roomId: roomId),
            ),
          ),
        ),
      ),
    );
  }
}
