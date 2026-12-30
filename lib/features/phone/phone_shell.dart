// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../people/starting_chats.dart';
import '../../theme/app_layout.dart';
import '../../theme/theme_context.dart';
import '../chat/backgrounds/chat_background.dart';
import '../home/home_view.dart';
import '../shell/floating/floating_card.dart';
import '../shell/selection_providers.dart';
import '../../l10n/l10n.dart';
import '../voice/call_controller_provider.dart';
import '../voice/call_view_provider.dart';
import 'phone_call.dart';
import 'phone_chat.dart';
import 'phone_chats.dart';
import 'phone_layout.dart';
import 'phone_you.dart';
import 'still_backdrop.dart';

/// Whether a call is up, for the bar over the tabs: told apart from the
/// controller's other news, so the tabs are not rebuilt for each of them.
final _inCallProvider = NotifierProvider<_InCall, bool>(_InCall.new);

class _InCall extends Notifier<bool> {
  @override
  bool build() {
    final controller = ref.watch(callControllerProvider);
    void update() => state = controller.isInCall;
    controller.addListener(update);
    ref.onDispose(() => controller.removeListener(update));
    return controller.isInCall;
  }
}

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
    // The split view and the pin menus know a phone is on screen
    // (`phoneLayoutActiveProvider`). Not during build: providers may not
    // change then.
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

  @override
  Widget build(BuildContext context) => const _PhoneShellBody();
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

  /// The room the latest opening was of; see the stand-in ids of chats that
  /// are still being made.
  String? _openedAs;
  int _openings = 0;

  /// The opening whose layer has slid all the way in, and so covers the tabs.
  int? _arrivedOpening;

  void _arrived(int opening) {
    if (mounted && opening != _arrivedOpening) {
      setState(() => _arrivedOpening = opening);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tab = ref.watch(phoneTabProvider);
    final roomId = ref.watch(selectedRoomIdProvider);
    if (roomId != _shownRoom) {
      // A chat that has been made stays the layer it was while it was being
      // made; only its content changes.
      final made =
          roomId != null &&
          ref.read(startingChatsProvider.notifier).becameOf(_shownRoom) ==
              roomId;
      _shownRoom = roomId;
      if (roomId != null && !made) {
        _openings++;
        _openedAs = roomId;
      }
    }
    // From the moment it starts to slide away, the tabs are drawn again.
    final covered = roomId != null && _arrivedOpening == _openings;
    final media = MediaQuery.of(context);
    final safe = media.padding;
    // The tab pages end above the tab bar, which is laid over them, and
    // above the call bar while a call runs.
    const barHeight = 64.0;
    final barBottom = safe.bottom > 0 ? safe.bottom : 8.0;
    final controller = ref.watch(callControllerProvider);
    final callBar = ref.watch(_inCallProvider);
    // A call that starts on a phone opens full screen, even after an earlier
    // one was made small (which asked for the chat over the call).
    ref.listen(_inCallProvider, (was, now) {
      if (now && !(was ?? false)) {
        ref.read(timelinePreferredProvider.notifier).showCall();
      }
    });
    final pages = MediaQuery(
      data: media.copyWith(
        padding: safe.copyWith(
          bottom:
              barBottom +
              barHeight +
              8 +
              (callBar ? kPhoneCallBarHeight + 8 : 0),
        ),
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
          // Laid out, but neither drawn nor animated while a chat is over it:
          // a browser draws the whole screen anew in every frame, whatever is
          // on top.
          Positioned.fill(
            child: TickerMode(
              enabled: !covered,
              child: Offstage(
                offstage: covered,
                child: Stack(
                  key: const Key('phone_tabs'),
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
                        onTap: (next) =>
                            ref.read(phoneTabProvider.notifier).show(next),
                      ),
                    ),
                    // The call, made small: over the tabs, under an open chat
                    // (which shows it under its own header).
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: barBottom + barHeight + 8,
                      child: AnimatedSwitcher(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        switchInCurve: Curves.easeOutCubic,
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: Tween(
                              begin: const Offset(0, 8 / kPhoneCallBarHeight),
                              end: Offset.zero,
                            ).animate(animation),
                            child: child,
                          ),
                        ),
                        child: callBar
                            ? ListenableBuilder(
                                key: const Key('phone_call_bar_layer'),
                                listenable: controller,
                                builder: (context, _) =>
                                    PhoneCallBar(controller: controller),
                              )
                            : const SizedBox.shrink(
                                key: Key('phone_no_call_bar'),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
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
                child: child is _ChatLayer
                    ? _WhenArrived(
                        animation: animation,
                        onArrived: () => _arrived(child.opening),
                        child: child,
                      )
                    : child,
              ),
              child: roomId == null
                  ? const SizedBox.shrink(key: Key('phone_no_chat'))
                  : _ChatLayer(
                      key: ValueKey('phone_chat_${_openedAs}_$_openings'),
                      roomId: roomId,
                      opening: _openings,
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
  const _ChatLayer({super.key, required this.roomId, required this.opening});

  final String roomId;

  /// Which opening of a chat this layer is.
  final int opening;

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

/// Calls [onArrived] once [animation] has run to its end.
class _WhenArrived extends StatefulWidget {
  const _WhenArrived({
    required this.animation,
    required this.onArrived,
    required this.child,
  });

  final Animation<double> animation;
  final VoidCallback onArrived;
  final Widget child;

  @override
  State<_WhenArrived> createState() => _WhenArrivedState();
}

class _WhenArrivedState extends State<_WhenArrived> {
  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_onStatus);
    // A chat that is there from the start does not slide in.
    _onStatus(widget.animation.status);
  }

  @override
  void didUpdateWidget(_WhenArrived oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation == widget.animation) return;
    oldWidget.animation.removeStatusListener(_onStatus);
    widget.animation.addStatusListener(_onStatus);
    _onStatus(widget.animation.status);
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onStatus);
    super.dispose();
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    // This can be the middle of a build.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted && widget.animation.isCompleted) widget.onArrived();
      })
      ..scheduleFrame();
  }

  @override
  Widget build(BuildContext context) => widget.child;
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
      child: StillBackdrop(
        background: background,
        base: context.colors.timelineBackground,
        light: context.colors.hasDarkText,
      ),
    );
  }
}

class _TabBar extends ConsumerWidget {
  const _TabBar({required this.tab, required this.onTap});

  final PhoneTab tab;
  final ValueChanged<PhoneTab> onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FloatingCard(
      key: const Key('phone_tab_bar'),
      // The room list ends above the bar; the other tabs scroll under it.
      plainBehind: tab == PhoneTab.chats && ref.watch(plainBackdropProvider),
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
