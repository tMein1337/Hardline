// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse, FlutterView, PlatformDispatcher, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleListener, BuildContext, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/matrix/hardline_client.dart';
import '../../core/matrix/group_chats.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/storage/account_values.dart';
import '../../core/util/display_name.dart';
import '../accounts/account_actions.dart';
import '../accounts/account_registry.dart';
import '../accounts/account_windows.dart';
import '../accounts/active_client.dart';
import '../people/starting_chats.dart';
import '../settings/system/system_prefs.dart';
import '../spaces/space_summary.dart';
import 'chat_window_scope.dart';
import 'selection_providers.dart';
import 'split_view.dart';

/// A chat in a window of its own.
///
/// Not a second process, like "Open in new window" for an account
/// (`account_windows.dart`), and not a second engine, like the call overlay:
/// a second **view** of this engine. The engine has been able to draw into
/// several native windows since Flutter 3.22; what stable Flutter still lacks
/// is a public API that makes the window (`RegularWindow`, behind
/// `--enable-windowing` on the main channel only). So the runner makes it
/// (`windows/runner/chat_windows.cpp`, `linux/runner/chat_windows.cc`) and
/// hands back the new view's id, and this isolate draws the chat into it
/// through a [View] beside the main window's (`chat_window_views.dart`).
///
/// Because it is the same isolate, the window has everything the main window
/// has — the client, the providers, the drafts — without passing a message.
/// When Flutter's own API reaches stable, the runner half can go and this
/// stays.
@immutable
class ChatWindowEntry {
  const ChatWindowEntry({
    required this.viewId,
    required this.roomId,
    this.active = false,
    this.visible = true,
    this.onTop = false,
    this.membersOpen = false,
  });

  /// The engine's id for the window's view, as [FlutterView.viewId] has it.
  final int viewId;
  final String roomId;

  /// Whether the window is the one in front, with the keyboard. Only then is
  /// its room being read: a window behind others, or minimised, is not.
  final bool active;

  /// Whether the window is on screen at all: not minimised. One that is,
  /// though not in front, is still read, as the main window is on a second
  /// monitor (`ReadReceiptSender`).
  final bool visible;

  /// Whether the window stays above all others.
  final bool onTop;

  /// Whether the members card is open beside the chat, which made the
  /// window [kMembersCardGrowth] wider.
  final bool membersOpen;

  ChatWindowEntry copyWith({
    bool? active,
    bool? visible,
    bool? onTop,
    bool? membersOpen,
  }) => ChatWindowEntry(
    viewId: viewId,
    roomId: roomId,
    active: active ?? this.active,
    visible: visible ?? this.visible,
    onTop: onTop ?? this.onTop,
    membersOpen: membersOpen ?? this.membersOpen,
  );

  @override
  bool operator ==(Object other) =>
      other is ChatWindowEntry &&
      other.viewId == viewId &&
      other.roomId == roomId &&
      other.active == active &&
      other.visible == visible &&
      other.onTop == onTop &&
      other.membersOpen == membersOpen;

  @override
  int get hashCode =>
      Object.hash(viewId, roomId, active, visible, onTop, membersOpen);
}

/// How big a chat window opens the first time, in logical pixels: a chat
/// column, not the whole app. After that it opens as it was last left.
const kChatWindowSize = Size(720, 820);

/// Width of the members card in a chat window, in logical pixels.
const kMembersCardWidth = 220.0;

/// How much wider a chat window gets while its members card is open: the
/// card and the gap before it. The chat keeps its width.
const kMembersCardGrowth = 230;

/// Whether this platform can open a chat in a window of its own. Where it
/// cannot (macOS so far, and the browser), "Open in new window" opens the
/// room beside the current chat instead.
bool get chatWindowsSupported =>
    !kIsWeb && (Platform.isWindows || Platform.isLinux);

/// Where a window was and how big, in the runner's own units (physical
/// pixels on Windows, logical on Linux). Only the runner reads it.
typedef ChatWindowFrame = ({int x, int y, int width, int height});

typedef WindowStateHandler =
    void Function(int viewId, {required bool active, required bool visible});

/// The native half: makes, shows, retitles and closes the windows.
abstract class ChatWindowPlatform {
  /// Whether this platform can open a chat in a window of its own
  /// ([chatWindowsSupported]).
  bool get supported;

  /// Makes a window, hidden, and returns its view's id, or null when it could
  /// not be made. At [frame] when there is one and it is still on a screen,
  /// else [size] beside the main window.
  Future<int?> open({
    required String title,
    required Size size,
    ChatWindowFrame? frame,
  });

  /// Shows the window and brings it to the front.
  Future<void> show(int viewId);

  Future<void> setTitle(int viewId, String title);

  /// Keeps the window above all others, or stops doing so.
  Future<void> setAlwaysOnTop(int viewId, bool onTop);

  /// Where the window is now, to open it there next time: without what
  /// [widen] added, since the members card opens closed.
  Future<ChatWindowFrame?> frameOf(int viewId);

  /// Makes the window [by] logical pixels wider, keeping it on its screen,
  /// or narrower if negative, though never by more than was added. A
  /// maximised window stays as it is.
  Future<void> widen(int viewId, int by);

  /// Closes the window. Its view must already be out of the widget tree.
  Future<void> close(int viewId);

  /// Called when the person closes a window, with its view's id. The window
  /// stays until [close]; its chat goes back to the main window.
  set onCloseRequested(void Function(int viewId)? handler);

  /// Called when a window comes to the front or leaves it (another window
  /// activated), and when it is minimised or comes back.
  set onStateChanged(WindowStateHandler? handler);

  /// Called when the main window is minimised or comes back, and when it
  /// comes to the front or leaves it. While a chat window has the focus the
  /// app counts as in front, whatever the main window does, so this is the
  /// only way to know.
  set onMainStateChanged(WindowStateHandler? handler);

  /// Brings the main window to the front.
  Future<void> showMain();

  /// Whether the main window is in front and on screen now. After this, the
  /// runner reports only changes ([onMainStateChanged]).
  Future<({bool active, bool visible})?> mainState();

  /// Called when the main window closes, so that every chat window goes
  /// first. The runner waits for the returned future.
  set onCloseAll(Future<void> Function()? handler);
}

class MethodChannelChatWindows implements ChatWindowPlatform {
  MethodChannelChatWindows() {
    _channel.setMethodCallHandler(_handle);
  }

  static const _channel = MethodChannel('hardline/chat_windows');

  void Function(int viewId)? _onCloseRequested;
  WindowStateHandler? _onStateChanged;
  WindowStateHandler? _onMainStateChanged;
  Future<void> Function()? _onCloseAll;

  @override
  set onCloseRequested(void Function(int viewId)? handler) =>
      _onCloseRequested = handler;

  @override
  set onStateChanged(WindowStateHandler? handler) => _onStateChanged = handler;

  @override
  set onMainStateChanged(WindowStateHandler? handler) =>
      _onMainStateChanged = handler;

  @override
  set onCloseAll(Future<void> Function()? handler) => _onCloseAll = handler;

  Future<Object?> _handle(MethodCall call) async {
    switch (call.method) {
      case 'closeRequested' when call.arguments is int:
        final handler = _onCloseRequested;
        // Nobody to take the view out of the tree: an error, so that the
        // runner closes the window itself.
        if (handler == null) {
          throw PlatformException(code: 'no-handler');
        }
        handler(call.arguments as int);
        return null;
      case 'stateChanged' when call.arguments is Map:
        final args = call.arguments as Map;
        final viewId = args['viewId'];
        final active = args['active'];
        final visible = args['visible'];
        if (viewId is int && active is bool && visible is bool) {
          _onStateChanged?.call(viewId, active: active, visible: visible);
        }
        return null;
      case 'mainStateChanged' when call.arguments is Map:
        final args = call.arguments as Map;
        final active = args['active'];
        final visible = args['visible'];
        if (active is bool && visible is bool) {
          _onMainStateChanged?.call(-1, active: active, visible: visible);
        }
        return null;
      case 'closeAll':
        final handler = _onCloseAll;
        if (handler == null) throw PlatformException(code: 'no-handler');
        await handler();
        return null;
    }
    throw MissingPluginException();
  }

  // macOS needs its engine started with several views allowed, which its
  // embedder only offers internally so far.
  @override
  bool get supported => chatWindowsSupported;

  @override
  Future<int?> open({
    required String title,
    required Size size,
    ChatWindowFrame? frame,
  }) async {
    try {
      return await _channel.invokeMethod<int>('open', {
        'engineId': PlatformDispatcher.instance.engineId,
        'title': title,
        'width': size.width.round(),
        'height': size.height.round(),
        if (frame != null)
          'frame': {
            'x': frame.x,
            'y': frame.y,
            'width': frame.width,
            'height': frame.height,
          },
      });
    } on PlatformException catch (error) {
      debugPrint('[chat windows] open: $error');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<Object?> _call(String method, Map<String, Object?> args) async {
    try {
      return await _channel.invokeMethod<Object?>(method, args);
    } on PlatformException catch (error) {
      debugPrint('[chat windows] $method: $error');
    } on MissingPluginException {
      // A runner without chat windows: nothing was opened to act on.
    }
    return null;
  }

  @override
  Future<void> show(int viewId) => _call('show', {'viewId': viewId});

  @override
  Future<void> showMain() => _call('showMain', const {});

  @override
  Future<({bool active, bool visible})?> mainState() async {
    final value = await _call('getMainState', const {});
    if (value is! Map) return null;
    final active = value['active'], visible = value['visible'];
    if (active is! bool || visible is! bool) return null;
    return (active: active, visible: visible);
  }

  @override
  Future<void> setTitle(int viewId, String title) =>
      _call('setTitle', {'viewId': viewId, 'title': title});

  @override
  Future<void> setAlwaysOnTop(int viewId, bool onTop) =>
      _call('setAlwaysOnTop', {'viewId': viewId, 'onTop': onTop});

  @override
  Future<ChatWindowFrame?> frameOf(int viewId) async =>
      _frameFrom(await _call('getFrame', {'viewId': viewId}));

  @override
  Future<void> widen(int viewId, int by) =>
      _call('widen', {'viewId': viewId, 'by': by});

  @override
  Future<void> close(int viewId) => _call('close', {'viewId': viewId});
}

ChatWindowFrame? _frameFrom(Object? value) {
  if (value is! Map) return null;
  final x = value['x'], y = value['y'];
  final width = value['width'], height = value['height'];
  if (x is! int || y is! int || width is! int || height is! int) return null;
  if (width <= 0 || height <= 0) return null;
  return (x: x, y: y, width: width, height: height);
}

final chatWindowPlatformProvider = Provider<ChatWindowPlatform>(
  (ref) => MethodChannelChatWindows(),
);

/// Whether the engine has told this isolate about the view [viewId] yet.
///
/// The runner answers `open` once the engine has the view, but the isolate
/// hears of a new view through its own message, which on Linux can come a
/// moment after the answer. Gives up after a second.
typedef ViewLookup = Future<bool> Function(int viewId);

Future<bool> _waitForView(int viewId) async {
  final dispatcher = WidgetsBinding.instance.platformDispatcher;
  for (var i = 0; i < 40; i++) {
    if (dispatcher.view(id: viewId) != null) return true;
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  return false;
}

final chatWindowViewLookupProvider = Provider<ViewLookup>(
  (ref) => _waitForView,
);

/// The main window's title, which a chat window's title ends in, so a
/// taskbar full of Hardline windows says which account each chat is on once
/// there is more than one (`windowTitleFor`).
final mainWindowTitleProvider = Provider<String>(
  (ref) => windowTitleFor(
    ref.watch(accountRegistryProvider),
    ref.watch(activeClientProvider.select((active) => active.storageKey)),
  ),
);

/// Runs [action] after the next frame, and makes sure there is one.
///
/// A window's view is closed only once a frame without its [View] has been
/// built: the engine is not to be asked to draw into a view it no longer has.
typedef AfterFrame = void Function(VoidCallback action);

void _afterNextFrame(VoidCallback action) {
  final binding = SchedulerBinding.instance;
  binding.addPostFrameCallback((_) => action());
  // Forced: an ordinary frame is not scheduled while the app counts as
  // hidden (every window minimised, say), and without one the view would
  // never leave the tree.
  binding.scheduleForcedFrame();
}

final chatWindowAfterFrameProvider = Provider<AfterFrame>(
  (ref) => _afterNextFrame,
);

/// Where each room's window was last, by room id, in the account's own
/// storage: a room id says which rooms the account is in.
const _framesKey = 'chat_window_frames_v1';

/// Which rooms had a window open, for "Reopen chat windows when Hardline
/// starts", in the account's own storage like the frames.
const _openKey = 'chat_windows_open_v1';

/// Rooms whose frame is kept at most; the oldest goes first.
const _maxFrames = 40;

/// The chats open in windows of their own, in the order they were opened.
///
/// The room also stays where it was in the main window, with a note in place
/// of the chat there (`ChatInWindowNote`): moving the main window's selection
/// away would leave it somewhere nobody chose.
class ChatWindows extends Notifier<List<ChatWindowEntry>> {
  /// What [build] hands to [Ref.onDispose], where neither the state nor
  /// other providers can be read any more.
  late _Session _session;

  /// Rooms being opened right now, so that a double click opens one window.
  final _opening = <String>{};

  @override
  List<ChatWindowEntry> build() {
    // Another account's rooms are not this one's: its windows close.
    ref.watch(clientProvider);
    final afterFrame = ref.read(chatWindowAfterFrameProvider);
    final client = ref.read(clientProvider);
    final values = ref.read(accountValuesProvider);
    // A room the account has left keeps no frame, and neither does one of
    // an account signed out, whose rooms are gone with its emptied store:
    // that store is kept for the next sign-in.
    final session = _session = _Session(
      values,
      keep: (roomId) => roomToShow(client, roomId) != null,
    );
    // Signing in, out or over: the main window shows a splash meanwhile, so
    // nothing acts on a client being swapped or emptied. Chat windows close.
    // Signing out an account that is not shown leaves them be.
    ref.listen(accountActionsProvider.select((actions) => actions.swapping), (
      _,
      busy,
    ) {
      if (busy && session.views.isNotEmpty) unawaited(closeAll());
    });
    ref.onDispose(() {
      session.exitListener?.dispose();
      final platform = session.platform;
      if (platform == null) return;
      platform.onCloseRequested = null;
      platform.onStateChanged = null;
      platform.onMainStateChanged = null;
      platform.onCloseAll = null;
      if (session.views.isEmpty) return;
      final open = session.views.toList();
      afterFrame(() {
        for (final viewId in open) {
          platform.close(viewId);
        }
      });
    });
    return const [];
  }

  /// Not touched until a window is wanted: this provider is also read for
  /// [roomsInFrontProvider], where no platform channel need exist.
  ChatWindowPlatform get _platform {
    final session = _session;
    final wired = session.platform;
    if (wired != null) return wired;
    final platform = ref.read(chatWindowPlatformProvider);
    platform.onCloseRequested = _closeRequested;
    platform.onStateChanged = _setState;
    void setMain(MainWindowState main) {
      if (ref.mounted) ref.read(mainWindowStateProvider.notifier).set(main);
    }

    platform.onMainStateChanged = (_, {required active, required visible}) =>
        setMain((active: active, visible: visible));
    // What the runner reported before this went unheard, and it reports
    // only changes: ask how things stand now.
    unawaited(
      platform.mainState().then((main) {
        if (main != null) setMain(main);
      }),
    );
    platform.onCloseAll = () => closeAll(mainWindowCloses: true);
    // The app quits. The taskbar's "Close all windows" may have closed every
    // chat window, each as if by hand, before the main window: they still
    // count as open at the next start.
    session.exitListener = AppLifecycleListener(
      onExitRequested: () async {
        session.closingAll = true;
        await session.unforgetRecent().timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
        return AppExitResponse.exit;
      },
    );
    return session.platform = platform;
  }

  bool get supported => _platform.supported;

  ChatWindowEntry? entryFor(String roomId) {
    for (final entry in state) {
      if (entry.roomId == roomId) return entry;
    }
    return null;
  }

  ChatWindowEntry? _entryOf(int viewId) {
    for (final entry in state) {
      if (entry.viewId == viewId) return entry;
    }
    return null;
  }

  /// Opens [roomId] in a window of its own, or brings its window to the
  /// front when it already has one.
  ///
  /// Where there are no chat windows, the room opens beside the current chat
  /// instead, which is the closest thing. Returns whether a window shows it.
  ///
  /// [beside]: false when the room only opens because its window was open
  /// last time, where a chat beside the current one would come from
  /// nowhere.
  Future<bool> open(
    String roomId, {
    required String roomName,
    bool beside = true,
  }) async {
    // Not to be written in yet: the chat that says so opens instead.
    if (ref.read(startingRoomsProvider).containsKey(roomId)) {
      ref
          .read(splitViewProvider.notifier)
          .open(spaceId: kHomeSpaceId, roomId: roomId);
      return true;
    }
    final existing = entryFor(roomId);
    if (existing != null) {
      unawaited(_platform.show(existing.viewId));
      return true;
    }
    if (!_platform.supported) {
      if (beside) _openBeside(roomId);
      return false;
    }
    if (!_opening.add(roomId)) return true;
    final session = _session;
    if (session.closingAll) {
      // Quitting: nothing opens by itself any more. A window the person
      // asks for means the app stays after all.
      if (!beside) {
        _opening.remove(roomId);
        return false;
      }
      session.closingAll = false;
    }
    // Still the account the room is from, not being swapped, and the main
    // window not closing: after a switch the notifier lives on with a new
    // session, and a closing main window takes every chat window along,
    // including one that is not in the state yet.
    bool current() =>
        ref.mounted &&
        identical(_session, session) &&
        !session.closingAll &&
        !ref.read(accountActionsProvider).swapping;
    try {
      final platform = _platform;
      final frame = (await session.frames())[roomId];
      if (!current()) return false;
      final viewId = await platform.open(
        title: _titleFor(roomId, roomName),
        size: kChatWindowSize,
        frame: frame,
      );
      if (!current()) {
        if (viewId != null) unawaited(platform.close(viewId));
        return false;
      }
      final arrived =
          viewId != null &&
          await ref.read(chatWindowViewLookupProvider)(viewId);
      if (!current() || viewId == null || !arrived) {
        if (viewId != null) unawaited(platform.close(viewId));
        if (current() && beside) {
          _openBeside(roomId);
        }
        return false;
      }
      session.views.add(viewId);
      // Not in front yet: the window is still hidden until its first frame,
      // and the runner says when it comes to the front.
      state = [...state, ChatWindowEntry(viewId: viewId, roomId: roomId)];
      unawaited(session.markOpen(roomId, true));
      return true;
    } finally {
      _opening.remove(roomId);
    }
  }

  /// Brings the window to the front.
  void show(int viewId) => unawaited(_platform.show(viewId));

  /// Brings the main window to the front.
  void showMain() => unawaited(_platform.showMain());

  /// Brings the main window to the front if a chat window is in front of
  /// it: for something done in a chat window whose result shows in the main
  /// window, such as following a link to another room.
  void showMainIfBehind() {
    if (state.any((entry) => entry.active)) unawaited(_platform.showMain());
  }

  void _setState(int viewId, {required bool active, required bool visible}) {
    final next = [
      for (final entry in state)
        if (entry.viewId == viewId)
          entry.copyWith(active: active, visible: visible)
        // Only one window is in front at a time.
        else if (active)
          entry.copyWith(active: false)
        else
          entry,
    ];
    if (!listEquals(next, state)) state = next;
  }

  void setAlwaysOnTop(int viewId, bool onTop) {
    final entry = _entryOf(viewId);
    if (entry == null || entry.onTop == onTop) return;
    state = [
      for (final e in state) e.viewId == viewId ? e.copyWith(onTop: onTop) : e,
    ];
    unawaited(_platform.setAlwaysOnTop(viewId, onTop));
  }

  /// Opens or closes the members card beside the chat. The window grows by
  /// the card's width rather than squeezing the chat, and shrinks again.
  void toggleMembers(int viewId) {
    final entry = _entryOf(viewId);
    if (entry == null) return;
    final open = !entry.membersOpen;
    state = [
      for (final e in state)
        e.viewId == viewId ? e.copyWith(membersOpen: open) : e,
    ];
    unawaited(
      _platform.widen(viewId, open ? kMembersCardGrowth : -kMembersCardGrowth),
    );
  }

  /// Takes the window's view out of the tree, then closes the window.
  void close(int viewId) => unawaited(_close(viewId));

  /// [forget]: the person closed it, so it does not open again at the next
  /// start. Windows closed with the main window, or for an account change,
  /// are still open as far as the next start is concerned.
  Future<void> _close(int viewId, {bool forget = true}) async {
    final entry = _entryOf(viewId);
    if (entry == null) return;
    final platform = _platform;
    final session = _session;
    final afterFrame = ref.read(chatWindowAfterFrameProvider);
    final closed = Completer<void>();
    session.views.remove(viewId);
    session.closing[viewId] = closed.future;
    state = [
      for (final e in state)
        if (e.viewId != viewId) e,
    ];
    // Where it was, for next time: asked before the window goes.
    final frame = await platform.frameOf(viewId);
    afterFrame(() {
      session.closing.remove(viewId);
      closed.complete(platform.close(viewId));
    });
    await Future.wait([
      closed.future,
      ?session.remember(entry.roomId, frame),
      if (forget && !session.closingAll) session.markOpen(entry.roomId, false),
    ]);
  }

  /// Where there is no window to open: beside the chat, unless the room is on
  /// screen already.
  void _openBeside(String roomId) {
    final split = ref.read(splitViewProvider.notifier);
    if (ref.read(selectedRoomIdProvider) == roomId) {
      split.focus(second: false);
    } else {
      split.openBeside(roomId);
    }
  }

  /// Closes the window and shows its room in the main window again, as if
  /// picked from the room list. The draft and the reply are the room's, not
  /// the window's, so they come along.
  void bringBack(int viewId, {bool showMain = true}) {
    final entry = _entryOf(viewId);
    if (entry == null) return;
    close(viewId);
    final roomId = entry.roomId;
    final split = ref.read(splitViewProvider);
    final inPane =
        ref.read(selectedRoomIdProvider) == roomId ||
        (split.isOpen && split.roomId == roomId);
    if (inPane) {
      // Still in one of the main window's panes: that pane gets the focus,
      // and the other keeps its room.
      ref
          .read(splitViewProvider.notifier)
          .openFromList(
            spaceId: ref.read(selectedSpaceIdProvider),
            roomId: roomId,
          );
    } else {
      final spaceId = placeOfRoom(ref.read(clientProvider), roomId);
      ref.read(selectedSpaceIdProvider.notifier).select(spaceId);
      ref
          .read(splitViewProvider.notifier)
          .openFromList(spaceId: spaceId, roomId: roomId);
    }
    // Where the chat now is: the main window may be minimised or in the tray.
    if (showMain) unawaited(_platform.showMain());
  }

  /// The window's own close button (or the taskbar's "Close all windows"):
  /// the chat goes back, but a main window in the tray stays there.
  void _closeRequested(int viewId) {
    final entry = _entryOf(viewId);
    if (entry == null) {
      // Closing already: it goes once its view is out of the tree.
      if (_session.closing.containsKey(viewId)) return;
      // A window this side does not know (yet, or any more): no view of it
      // is in the tree, so it can simply go.
      unawaited(_platform.close(viewId));
      return;
    }
    _session.noteClosedByRunner(entry.roomId);
    bringBack(viewId, showMain: ref.read(mainWindowStateProvider).visible);
  }

  /// The runner destroyed the window on its own (no answer from here in
  /// time, say), and the engine its view: only the entry is left to go.
  void viewGone(int viewId) {
    final entry = _entryOf(viewId);
    if (entry == null) return;
    final session = _session;
    session.views.remove(viewId);
    state = [
      for (final e in state)
        if (e.viewId != viewId) e,
    ];
    if (!session.closingAll) unawaited(session.markOpen(entry.roomId, false));
  }

  void closeRoom(String roomId) {
    final entry = entryFor(roomId);
    if (entry != null) close(entry.viewId);
  }

  /// Every window, before the main window closes.
  ///
  /// The runner waits for this before the main window closes, though not
  /// for long: a frame that never comes, or a store that does not answer, is
  /// no reason to keep the app open, and the runner stops waiting by itself.
  /// No earlier answer from here: the runner takes one as leave to destroy
  /// the windows, whose views may still be in the tree.
  ///
  /// [mainWindowCloses]: the app is going, so everything still on its way
  /// out counts as open at the next start.
  Future<void> closeAll({bool mainWindowCloses = false}) async {
    final session = _session;
    // A window still on its way stops there ([open]); the runner closes it
    // with the rest.
    if (mainWindowCloses) session.closingAll = true;
    await Future.wait([
      for (final entry in state) _close(entry.viewId, forget: false),
      // Closed a moment ago and still on the way out: the runner takes the
      // answer as leave to destroy every window.
      ...session.closing.values,
      // "Close all windows" on the taskbar closes the chat windows a moment
      // before the main window, each as if by hand: they still count as
      // open at the next start.
      if (mainWindowCloses) session.unforgetRecent(),
    ]);
  }

  /// Opens the windows that were open when Hardline last closed, if
  /// Settings › System says to. Once per start: [chatWindowsReopenProvider].
  Future<void> reopen() async {
    if (!ref.read(systemPrefsProvider).reopenChatWindows) return;
    if (!_platform.supported) return;
    final session = _session;
    final client = ref.read(clientProvider);
    // The rooms come from the database a moment after sign-in. Not loading
    // yet means a client not set up: no room is known, and none is to be
    // taken for left.
    final loading = client.roomsLoading;
    if (loading == null) return;
    try {
      await loading;
    } on Object catch (error) {
      debugPrint('[chat windows] reopen: $error');
      return;
    }
    if (!ref.mounted || !identical(_session, session)) return;
    // Started minimised or into the tray: the chats wait for the main
    // window rather than jump in front of whatever the person is doing.
    final main = await _platform.mainState();
    if (!ref.mounted || !identical(_session, session)) return;
    if (main != null) {
      final state = ref.read(mainWindowStateProvider.notifier)..set(main);
      await state.untilVisible();
    }
    if (!ref.mounted || !identical(_session, session)) return;
    for (final roomId in await session.openRooms()) {
      if (!ref.mounted || !identical(_session, session)) return;
      if (session.closingAll) return;
      final room = client.getRoomById(roomId);
      if (room == null) {
        await session.markOpen(roomId, false);
        continue;
      }
      await open(
        roomId,
        roomName: displaySafeName(room.shownName()),
        beside: false,
      );
    }
  }

  /// The window's title follows the room's name.
  void retitle(int viewId, String roomName) {
    final entry = _entryOf(viewId);
    if (entry == null) return;
    unawaited(_platform.setTitle(viewId, _titleFor(entry.roomId, roomName)));
  }

  /// As the header names the room: `#room` for a room, the person for a
  /// direct chat, the name alone for a group chat.
  String _titleFor(String roomId, String roomName) {
    final room = ref.read(clientProvider).getRoomById(roomId);
    final name = room != null && isPeopleChat(room) ? roomName : '#$roomName';
    return '$name - ${ref.read(mainWindowTitleProvider)}';
  }
}

/// Reopens last time's chat windows ([ChatWindows.reopen]) the first time
/// the main window's shell is up. Built once per start: nothing it watches
/// changes.
final chatWindowsReopenProvider = Provider<void>((ref) {
  final windows = ref.read(chatWindowsProvider.notifier);
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(windows.reopen());
  });
});

class _Session {
  _Session(this._values, {required this.keep});

  final AccountValues _values;

  /// Whether a frame for this room may still be written.
  final bool Function(String roomId) keep;
  ChatWindowPlatform? platform;
  AppLifecycleListener? exitListener;

  /// The view ids of the state.
  final views = <int>{};

  /// Views out of the state whose window has not been asked to close yet:
  /// their view may still be in the tree.
  /// Each completes once its window has been asked to close.
  final closing = <int, Future<void>>{};

  Future<Map<String, ChatWindowFrame>>? _frames;

  /// The rooms with a window open, for [ChatWindows.reopen]. Written one
  /// change after another, so that two quick ones do not undo each other.
  Future<List<String>>? _open;
  Future<void> _openWrites = Future.value();

  Future<List<String>> openRooms() async =>
      List.of(await (_open ??= _loadOpen()));

  Future<List<String>> _loadOpen() async {
    try {
      final raw = await _values.read(_openKey);
      final decoded = raw == null ? null : jsonDecode(raw);
      if (decoded is List) return [...decoded.whereType<String>()];
    } on Object catch (error) {
      debugPrint('[chat windows] open rooms: $error');
    }
    return [];
  }

  /// Rooms whose window was closed from outside (its close button, the
  /// taskbar), and when: see [unforgetRecent].
  final _forgotten = <String, DateTime>{};

  /// Set once the main window closes or the app quits: from then on no
  /// window counts as closed by hand. Cleared when a window opens, which
  /// means the app stayed after all.
  bool closingAll = false;

  void noteClosedByRunner(String roomId) => _forgotten[roomId] = DateTime.now();

  /// Counts the windows closed from outside in the last moment as open
  /// again: the taskbar's "Close all windows" closes them just before the
  /// main window.
  Future<void> unforgetRecent() async {
    final since = DateTime.now().subtract(const Duration(milliseconds: 500));
    final recent = [
      for (final MapEntry(:key, :value) in _forgotten.entries)
        if (value.isAfter(since)) key,
    ];
    _forgotten.clear();
    await Future.wait([for (final roomId in recent) markOpen(roomId, true)]);
  }

  Future<void> markOpen(String roomId, bool open) {
    if (open && !keep(roomId)) return Future.value();
    return _openWrites = _openWrites.then((_) async {
      final rooms = await (_open ??= _loadOpen());
      final had = rooms.contains(roomId);
      if (had == open) return;
      open ? rooms.add(roomId) : rooms.remove(roomId);
      try {
        await _values.write(_openKey, jsonEncode(rooms));
      } on Object catch (error) {
        debugPrint('[chat windows] open rooms: $error');
      }
    });
  }

  Future<Map<String, ChatWindowFrame>> frames() => _frames ??= _load();

  Future<Map<String, ChatWindowFrame>> _load() async {
    final frames = <String, ChatWindowFrame>{};
    try {
      final raw = await _values.read(_framesKey);
      final decoded = raw == null ? null : jsonDecode(raw);
      if (decoded is Map) {
        for (final MapEntry(:key, :value) in decoded.entries) {
          final frame = _frameFrom(value);
          if (key is String && frame != null) frames[key] = frame;
        }
      }
    } on Object catch (error) {
      debugPrint('[chat windows] frames: $error');
    }
    return frames;
  }

  Future<void>? remember(String roomId, ChatWindowFrame? frame) {
    if (frame == null || !keep(roomId)) return null;
    return _remember(roomId, frame);
  }

  Future<void> _remember(String roomId, ChatWindowFrame frame) async {
    final frames = await this.frames();
    if (!keep(roomId)) return;
    // Last used goes to the end, so the oldest is first to go.
    frames
      ..remove(roomId)
      ..[roomId] = frame;
    while (frames.length > _maxFrames) {
      frames.remove(frames.keys.first);
    }
    try {
      await _values.write(
        _framesKey,
        jsonEncode({
          for (final MapEntry(:key, :value) in frames.entries)
            key: {
              'x': value.x,
              'y': value.y,
              'width': value.width,
              'height': value.height,
            },
        }),
      );
    } on Object catch (error) {
      // The account was signed out meanwhile, say: next time it opens
      // beside the main window, which is no loss.
      debugPrint('[chat windows] frames: $error');
    }
  }
}

/// Whether the main window is in front, and whether it is on screen (not
/// minimised), as the runner last said. Only of use while there are chat
/// windows: without them the app's lifecycle says it all.
typedef MainWindowState = ({bool active, bool visible});

class MainWindowStateNotifier extends Notifier<MainWindowState> {
  final _waiting = <Completer<void>>[];

  @override
  MainWindowState build() {
    // [ChatWindows] stops listening to the runner then, and asks again once a
    // window is wanted: until then nothing would correct this.
    ref.watch(clientProvider);
    ref.onDispose(() {
      for (final waiter in _waiting) {
        waiter.complete();
      }
      _waiting.clear();
    });
    return (active: true, visible: true);
  }

  void set(MainWindowState next) {
    if (state == next) return;
    state = next;
    if (!next.visible) return;
    for (final waiter in _waiting) {
      waiter.complete();
    }
    _waiting.clear();
  }

  /// Completes once the main window is on screen: at once if it is.
  Future<void> untilVisible() {
    if (state.visible) return Future.value();
    final waiter = Completer<void>();
    _waiting.add(waiter);
    return waiter.future;
  }
}

final mainWindowStateProvider =
    NotifierProvider<MainWindowStateNotifier, MainWindowState>(
      MainWindowStateNotifier.new,
    );

final chatWindowsProvider =
    NotifierProvider<ChatWindows, List<ChatWindowEntry>>(ChatWindows.new);

/// The rooms that have a window of their own.
final roomsInWindowsProvider = Provider<Set<String>>(
  (ref) => {for (final entry in ref.watch(chatWindowsProvider)) entry.roomId},
);

/// The rooms being read: those in the window in front, which is the one
/// chat window that is (`ChatWindowEntry.active`), or the main window's —
/// less those that only show a note there, since their chat is elsewhere.
/// None while there are chat windows and neither they nor the main window
/// are in front.
///
/// Read together with whether the app has the focus at all
/// (`appFocusedProvider`), which is true while *any* of its windows does. So
/// the main window's rooms drop out while a chat window has the focus, just
/// as they do while another app has it, and a chat window behind others or
/// minimised does not keep its room quiet.
final roomsInFrontProvider = Provider<Set<String>>((ref) {
  for (final entry in ref.watch(chatWindowsProvider)) {
    if (entry.active) return {entry.roomId};
  }
  final windowed = ref.watch(roomsInWindowsProvider);
  if (windowed.isNotEmpty &&
      !ref.watch(mainWindowStateProvider.select((main) => main.active))) {
    return const {};
  }
  return ref.watch(visibleRoomIdsProvider).difference(windowed);
});

/// The room [context] is about: a chat window's own room, or in the main
/// window the room in the pane that has the focus ([activeRoomIdProvider]).
/// For what is opened from a chat and acts on "this room" (a mention).
String? roomIdHere(BuildContext context, WidgetRef ref) {
  final viewId = ChatWindowScope.viewIdOf(context);
  if (viewId == null) return ref.watch(activeRoomIdProvider);
  return ref.watch(
    chatWindowsProvider.select(
      (entries) =>
          entries.where((entry) => entry.viewId == viewId).firstOrNull?.roomId,
    ),
  );
}

/// Whether a click on a room should open it in a window of its own:
/// Shift-click, as in a browser.
bool opensInWindow() => HardwareKeyboard.instance.isShiftPressed;
