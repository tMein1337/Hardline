// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme/app_layout.dart';
import '../../theme/theme_context.dart';
import '../chat/backgrounds/chat_background.dart';
import '../home/home_view.dart';
import '../shell/floating/floating_card.dart';
import '../shell/selection_providers.dart';
import '../../l10n/l10n.dart';
import 'phone_chat.dart';
import 'phone_chats.dart';
import 'phone_layout.dart';
import 'phone_theme.dart';
import 'phone_you.dart';

/// The three tabs of the phone layout.
enum PhoneTab { home, chats, you }

/// The tab the phone layout shows; kept outside the shell so it survives a
/// rotation to the desktop layout and back.
class PhoneTabController extends Notifier<PhoneTab> {
  @override
  PhoneTab build() => PhoneTab.chats;

  void show(PhoneTab tab) => state = tab;
}

final phoneTabProvider = NotifierProvider<PhoneTabController, PhoneTab>(
  PhoneTabController.new,
);

/// The phone layout: Home, Chats and You as tabs on a card at the bottom,
/// and a chat, once one is open, over all of it.
///
/// The same cards on the same base plate as the desktop's floating layouts,
/// whichever layout is chosen there: the legacy columns have no phone
/// version.
class PhoneShell extends ConsumerStatefulWidget {
  const PhoneShell({super.key});

  @override
  ConsumerState<PhoneShell> createState() => _PhoneShellState();
}

class _PhoneShellState extends ConsumerState<PhoneShell> {
  late final PhoneLayoutActive _active;
  bool _entered = false;

  @override
  void initState() {
    super.initState();
    // Rooms opened from search or a notification are filed by the floating
    // rules while this is on screen (`placementLayoutProvider`). Not during
    // build: providers may not change then.
    _active = ref.read(phoneLayoutActiveProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _entered = true;
      _active.enter();
    });
  }

  @override
  void dispose() {
    final active = _active;
    if (_entered) {
      WidgetsBinding.instance.addPostFrameCallback((_) => active.leave());
    }
    super.dispose();
  }

  // Also above the navigator (app.dart); here too for a shell built without
  // it, as in tests.
  @override
  Widget build(BuildContext context) =>
      const PhoneTheme(child: _PhoneShellBody());
}

class _PhoneShellBody extends ConsumerStatefulWidget {
  const _PhoneShellBody();

  @override
  ConsumerState<_PhoneShellBody> createState() => _PhoneShellBodyState();
}

class _PhoneShellBodyState extends ConsumerState<_PhoneShellBody> {
  // Each opening of a chat is a layer of its own: the same chat opened again
  // while it still slides away must not share that layer's key.
  String? _shownRoom;
  int _openings = 0;

  @override
  Widget build(BuildContext context) {
    final tab = ref.watch(phoneTabProvider);
    final roomId = ref.watch(selectedRoomIdProvider);
    if (roomId != _shownRoom) {
      _shownRoom = roomId;
      if (roomId != null) _openings++;
    }
    final media = MediaQuery.of(context);
    final safe = media.padding;
    // The tab pages end above the tab bar, which is laid over them.
    const barHeight = 64.0;
    final barBottom = safe.bottom > 0 ? safe.bottom : 8.0;
    final pages = MediaQuery(
      data: media.copyWith(
        padding: safe.copyWith(bottom: barBottom + barHeight + 8),
      ),
      child: Padding(
        padding: EdgeInsets.only(top: safe.top),
        child: IndexedStack(
          index: tab.index,
          children: const [HomeView(), PhoneChatsTab(), PhoneYouTab()],
        ),
      ),
    );

    return PopScope(
      // Back on Android leaves the chat before it leaves the app.
      canPop: roomId == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) closePhoneChat(ref);
      },
      child: Stack(
        key: const Key('phone_shell'),
        children: [
          const Positioned.fill(child: _Background()),
          Positioned.fill(child: pages),
          Positioned(
            left: 12,
            right: 12,
            bottom: barBottom,
            height: barHeight,
            child: _TabBar(
              tab: tab,
              onTap: (next) => ref.read(phoneTabProvider.notifier).show(next),
            ),
          ),
          Positioned.fill(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              reverseDuration: const Duration(milliseconds: 180),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) => SlideTransition(
                position: Tween(
                  begin: const Offset(1, 0),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
              child: roomId == null
                  ? const SizedBox.shrink(key: Key('phone_no_chat'))
                  : _ChatLayer(
                      key: ValueKey('phone_chat_${roomId}_$_openings'),
                      roomId: roomId,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The open chat, on the base plate's background, so nothing of the tabs
/// shows through behind its messages.
class _ChatLayer extends StatelessWidget {
  const _ChatLayer({super.key, required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context) {
    return Stack(
      key: const Key('phone_chat'),
      children: [
        Positioned.fill(child: _Background(roomId: roomId)),
        Positioned.fill(child: PhoneChatPage(roomId: roomId)),
      ],
    );
  }
}

class _Background extends ConsumerWidget {
  const _Background({this.roomId});

  /// The chat's room; null behind the tabs, which show the global one.
  final String? roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roomId = this.roomId;
    final background = roomId == null
        ? ref.watch(chatBackgroundsProvider).global
        : ref.watch(roomChatBackgroundProvider(roomId));
    return RepaintBoundary(
      child: ChatBackdropView(
        background: background,
        base: context.colors.timelineBackground,
      ),
    );
  }
}

class _TabBar extends StatelessWidget {
  const _TabBar({required this.tab, required this.onTap});

  final PhoneTab tab;
  final ValueChanged<PhoneTab> onTap;

  @override
  Widget build(BuildContext context) {
    return FloatingCard(
      key: const Key('phone_tab_bar'),
      padding: const EdgeInsets.all(6),
      child: Row(
        children: [
          for (final t in PhoneTab.values)
            Expanded(
              child: _TabButton(
                tab: t,
                selected: t == tab,
                onTap: () => onTap(t),
              ),
            ),
        ],
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  final PhoneTab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (icon, label) = switch (tab) {
      PhoneTab.home => (Icons.home_rounded, l10n.home),
      PhoneTab.chats => (Icons.chat_bubble_outline, l10n.chats),
      PhoneTab.you => (Icons.person_outline, l10n.you),
    };
    final fg = selected ? colors.textHeader : colors.textMuted;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? colors.cardSelected : Colors.transparent,
        shape: context.shapes.rounded(context.shapes.cardRadius * 0.7),
        child: InkWell(
          key: Key('phone_tab_${tab.name}'),
          customBorder: context.shapes.rounded(context.shapes.cardRadius * 0.7),
          onTap: onTap,
          child: SizedBox(
            height: kPhoneTouchTarget + 8,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 22, color: fg),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: context.text.timestamp.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w600 : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
