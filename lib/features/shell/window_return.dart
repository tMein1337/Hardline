// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme/app_layout.dart';
import '../../core/platform/file_dialog.dart';
import '../chat/composer_focus.dart';
import '../chat/composer_target.dart';
import '../chat/jump_answer.dart';
import '../people/starting_chats.dart';
import '../phone/phone_layout.dart';
import '../voice/call_controller_provider.dart';
import '../voice/call_view_provider.dart';
import '../voice/push_to_talk_provider.dart';
import 'chat_window_scope.dart';
import 'chat_windows.dart';
import 'floating/first_start_tour.dart';
import 'selection_providers.dart';
import 'split_view.dart';

/// Which of the app's windows is in front; [viewId] is null for the main one.
typedef _Front = ({int? viewId});

/// Puts the caret into the composer when a window of the app comes to the
/// front, so that one can write right away: the active chat's in the main
/// window, or that of a chat window. Started by
/// `HardlineApp`: under a page over the shell, such as the settings, its
/// listeners would be paused.
///
/// What has the keyboard for a reason keeps it, see [_keyboardIsFree].
class WindowReturn {
  WindowReturn(this._ref) {
    _front = _inFront();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    HardwareKeyboard.instance.addHandler(_onKey);
    FocusManager.instance.addListener(_onFocus);
    final lifecycle = AppLifecycleListener(onStateChange: (_) => _check());
    _ref.listen(chatWindowsProvider, (_, _) => _check());
    _ref.listen(mainWindowStateProvider, (_, _) => _check());
    onFileDialog = _onFileDialog;
    _ref.onDispose(() {
      if (onFileDialog == _onFileDialog) onFileDialog = null;
      lifecycle.dispose();
      FocusManager.instance.removeListener(_onFocus);
      HardwareKeyboard.instance.removeHandler(_onKey);
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    });
  }

  final Ref _ref;
  _Front? _front;
  int _presses = 0;

  final Map<int?, int> _pressesIn = {};

  /// How often somebody has clicked in the window [viewId].
  int pressesIn(int? viewId) => _pressesIn[viewId] ?? 0;

  /// The window last clicked while it was not in front: the click that brings
  /// a window forward may be heard of before the window is.
  _Front? _clickedBehind;
  DateTime _clickedAt = DateTime(0);

  /// The text field that had the focus last, and since when it has not.
  FocusNode? _field;
  DateTime? _fieldLostAt;

  /// The one written in as each window was left. A browser takes the focus
  /// from it then, around the time that the app hears of leaving.
  final Map<int?, FocusNode> _leftFields = {};

  void _onFocus() {
    final focus = FocusManager.instance.primaryFocus;
    final field = focus?.context?.findAncestorWidgetOfExactType<EditableText>();
    if (field != null && !field.readOnly) {
      _field = focus;
      _fieldLostAt = null;
    } else if (_field != null) {
      _fieldLostAt ??= DateTime.now();
    }
  }

  void _rememberField(int? viewId) {
    final lostAt = _fieldLostAt;
    final justNow =
        lostAt == null ||
        DateTime.now().difference(lostAt) < const Duration(milliseconds: 300);
    final field = _field, context = field?.context;
    if (justNow &&
        field != null &&
        context != null &&
        context.mounted &&
        ChatWindowScope.viewIdOf(context) == viewId) {
      _leftFields[viewId] = field;
    }
  }

  void _onPointer(PointerEvent event) {
    if (event is! PointerDownEvent) return;
    _presses++;
    final chat = _ref
        .read(chatWindowsProvider)
        .any((entry) => entry.viewId == event.viewId);
    final window = (viewId: chat ? event.viewId : null);
    _pressesIn.update(window.viewId, (n) => n + 1, ifAbsent: () => 1);
    if (!chat) _dialogs.clear();
    _endBringingBack();
    if (window != _front) {
      _clickedBehind = window;
      _clickedAt = DateTime.now();
    }
  }

  /// Somebody writing in the main window stays there. A key that closed the
  /// dialog may be heard of here as well, but is no letter.
  bool _onKey(KeyEvent event) {
    final typed = event is KeyDownEvent ? event.character : null;
    if (typed != null &&
        typed.isNotEmpty &&
        typed.codeUnitAt(0) > 0x20 &&
        typed.codeUnitAt(0) != 0x7f &&
        _front == (viewId: null)) {
      _dialogs.clear();
    }
    return false;
  }

  /// The file dialogs open for chat windows. Forgotten once somebody
  /// clicks or writes in the main window, where the dialog does not block it.
  final Set<Object> _dialogs = {};

  /// The one asked to come forward after its dialog, until it has.
  int? _bringingBack;
  DateTime _bringingBackAt = DateTime(0);
  Completer<void>? _broughtBack;

  void _endBringingBack() {
    _bringingBack = null;
    _broughtBack?.complete();
    _broughtBack = null;
  }

  /// Done once the chat window that had a file dialog is in front again. Not
  /// every desktop lets it, so not for long.
  Future<void> broughtBack() async {
    if (_bringingBack == null) return;
    await (_broughtBack ??= Completer<void>()).future.timeout(
      const Duration(seconds: 1),
      onTimeout: _endBringingBack,
    );
  }

  bool inFront(int? viewId) => _inFront() == (viewId: viewId);

  /// Puts the caret into [field] once its window [viewId] is in front again.
  void returnTo(FocusNode field, int? viewId) => _leftFields[viewId] = field;

  /// A file dialog belongs to the main window, whichever window it was opened
  /// from, and closing it brings that one forward.
  void Function() _onFileDialog() {
    final viewId = _front?.viewId;
    if (viewId == null) return () {};
    final dialog = Object();
    _dialogs.add(dialog);
    return () {
      if (!_dialogs.remove(dialog)) return;
      // Unless somebody has gone to yet another chat window.
      if (!_ref.mounted || _front?.viewId != null) return;
      final windows = _ref.read(chatWindowsProvider);
      if (windows.any((entry) => entry.viewId == viewId)) {
        _bringingBack = viewId;
        _bringingBackAt = DateTime.now();
        _ref.read(chatWindowsProvider.notifier).show(viewId);
      }
    };
  }

  _Front? _inFront() {
    // Unknown until the engine says something, which is no return either.
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return null;
    for (final entry in _ref.read(chatWindowsProvider)) {
      if (entry.active) return (viewId: entry.viewId);
    }
    // It may be in the tray as the last chat window closes.
    return _ref.read(mainWindowStateProvider).active ? (viewId: null) : null;
  }

  void _check() {
    final front = _inFront();
    if (front == _front) return;
    final left = _front;
    _front = front;
    if (left == (viewId: null)) {
      _leftRoom = _roomIn(null);
      _fieldBefore = _field;
    }
    if (front == null) return _rememberField(left?.viewId);
    if (front.viewId == _bringingBack) _endBringingBack();
    _ref.read(composerFocusProvider.notifier).returnedAt = DateTime.now();
    // Not every click does bring it forward: a right click on macOS does not.
    final clicked =
        _clickedBehind == front &&
        DateTime.now().difference(_clickedAt) < const Duration(seconds: 1);
    _clickedBehind = null;
    // In front for a moment only, until the chat window is again.
    final bringingBack =
        _bringingBack != null &&
        DateTime.now().difference(_bringingBackAt) < const Duration(seconds: 1);
    if (!clicked &&
        front.viewId == null &&
        (_dialogs.isNotEmpty || bringingBack)) {
      return;
    }
    final field = _leftFields.remove(front.viewId);
    final notified = front.viewId == null && _notified;
    if (front.viewId == null) _notified = false;
    if (clicked) return;
    final presses = _presses;
    // Whoever closes a chat window selects its room right after.
    scheduleMicrotask(() {
      if (!_ref.mounted) return;
      if (_front != front) return _keepFor(front.viewId, field);
      // Such as the room of a chat window just closed.
      final opened =
          front.viewId == null &&
          (notified ||
              !_ref
                  .read(startingChatsProvider.notifier)
                  .isSame(_leftRoom, _roomIn(null)));
      unawaited(_return(front.viewId, presses, field, opened: opened));
    });
  }

  /// Gone again before [field] got the caret back: for the next time.
  void _keepFor(int? viewId, FocusNode? field) {
    if (field != null) _leftFields.putIfAbsent(viewId, () => field);
  }

  Future<void> _return(
    int? viewId,
    int presses,
    FocusNode? field, {
    bool opened = false,
  }) async {
    // An on-screen keyboard would cover the chat.
    if (_askedInSearch(_roomIn(viewId)) || !_wantsCaret) return;
    if (field != null && !opened) {
      // Back to where somebody was writing, such as a thread. By the end of
      // the frame, Flutter has given the focus back itself, if it does.
      await WidgetsBinding.instance.endOfFrame;
      if (!_ref.mounted) return;
      if (!inFront(viewId)) return _keepFor(viewId, field);
      if (_leaveCaret(viewId, presses)) return;
      final context = field.context;
      if (context != null &&
          context.mounted &&
          field.canRequestFocus &&
          // Not under a dialog that opened meanwhile.
          (ModalRoute.of(context)?.isCurrent ?? true) &&
          ChatWindowScope.viewIdOf(context) == viewId &&
          !SplitPaneScope.leftBehind(context)) {
        return _refocus(field);
      }
    }
    final roomId = _roomIn(viewId);
    if (roomId == null || _askedInSearch(roomId)) return;
    if (viewId == null && _wouldEdit(roomId)) return;
    _request(roomId, viewId, presses, over: opened ? _fieldBefore : null);
  }

  /// The room written in in the window [viewId]. One in a window of its own
  /// leaves only a note in the main one.
  String? _roomIn(int? viewId) {
    if (viewId == null) {
      final roomId = _ref.read(activeChatIdProvider);
      return _ref.read(roomsInWindowsProvider).contains(roomId) ? null : roomId;
    }
    for (final entry in _ref.read(chatWindowsProvider)) {
      if (entry.viewId == viewId) return entry.roomId;
    }
    return null;
  }

  /// Picked in the search, which brought the window forward: that asks for
  /// more than coming back does.
  bool _askedInSearch(String? roomId) {
    final pending = _ref.read(composerFocusProvider);
    return pending != null &&
        pending.roomId == roomId &&
        !pending.returning &&
        !pending.stale;
  }

  bool get _wantsCaret =>
      !_ref.read(phoneLayoutActiveProvider) && !onScreenKeyboard;

  /// A click, such as the one that brought the window forward, decides itself
  /// where the keyboard goes. And while the app is behind, Flutter keeps to
  /// itself what had the focus.
  bool _leaveCaret(int? viewId, int presses, {FocusNode? over}) =>
      _presses != presses ||
      !inFront(viewId) ||
      _ref.read(liveComposersProvider).picksIn(viewId) ||
      !_keyboardIsFree(viewId, over: over);

  /// Whether a notification opened a room while the main window was behind.
  bool _notified = false;

  /// The room written in there as it was left, and the text field used last.
  String? _leftRoom;
  FocusNode? _fieldBefore;

  /// For a notification that opened [roomId] in the main window. With that
  /// still behind, its return does the same.
  void write(String roomId) {
    if (!inFront(null)) {
      _notified = true;
      return;
    }
    if (!_wantsCaret || _askedInSearch(roomId)) return;
    _request(roomId, null, _presses, over: FocusManager.instance.primaryFocus);
  }

  /// A browser selects all of a line that gets the focus.
  void _refocus(FocusNode field) {
    final controller = field.context
        ?.findAncestorWidgetOfExactType<EditableText>()
        ?.controller;
    final before = controller?.value;
    field.requestFocus();
    if (controller == null || before == null || !before.selection.isValid) {
      return;
    }
    WidgetsBinding.instance.endOfFrame.then((_) {
      if (field.hasFocus && controller.text == before.text) {
        controller.selection = before.selection;
      }
    });
  }

  /// Whether [room] was a direct chat still being made before, and has a
  /// message being edited: what was typed goes on below that, out of sight, and
  /// typing on would change the message.
  bool _wouldEdit(String room) =>
      _ref.read(startingChatsProvider.notifier).wasStarting(room) &&
      _ref.read(composerTargetProvider(room)) is EditTarget;

  void _request(String roomId, int? viewId, int presses, {FocusNode? over}) {
    // Still being made, a direct chat has a text field of its own. Its room
    // may be there already, and be what is on screen instead.
    final shown = _ref.read(activeChatIdProvider);
    if (viewId == null &&
        isStartingChat(shown) &&
        (shown == roomId ||
            shown == _ref.read(startingRoomsProvider)[roomId]?.id)) {
      WidgetsBinding.instance.endOfFrame.then((_) {
        if (!_ref.mounted) return;
        final room = _roomIn(viewId);
        if (room == shown) {
          if (_leaveCaret(viewId, presses, over: over)) return;
          _ref.read(startingChatsProvider.notifier).focusNow(shown!, now: true);
          return;
        }
        // It has become its room just now.
        if (room == null ||
            _ref.read(startingChatsProvider.notifier).becameOf(shown) != room ||
            _askedInSearch(room) ||
            _wouldEdit(room)) {
          return;
        }
        _request(room, viewId, presses, over: over);
      });
      return;
    }
    _ref
        .read(composerFocusProvider.notifier)
        .request(
          roomId,
          returning: true,
          unless: () => _leaveCaret(viewId, presses, over: over),
        );
  }

  /// Whether nothing in the window [viewId] needs the keyboard: a text field,
  /// selected text (which would lose the selection), the first-start tour, a
  /// call on the stage, or a push-to-talk key that would be typed. A button
  /// or a row reached with Tab does not: coming back is for writing. Nor does
  /// the text field [over], used before the room was opened.
  bool _keyboardIsFree(int? viewId, {FocusNode? over}) {
    if (_ref.read(pushToTalkTypesProvider)()) return false;
    if (viewId == null) {
      if (_ref.read(tourProvider) != null) return false;
      // In either of two panes.
      final chats = _ref
          .read(visibleRoomIdsProvider)
          .difference(_ref.read(roomsInWindowsProvider));
      if (chats.any(_ref.read(callControllerProvider).isInCallFor) &&
          !_ref.read(timelinePreferredProvider)) {
        return false;
      }
    }
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null || !context.mounted) return true;
    // Left behind in another window.
    if (ChatWindowScope.viewIdOf(context) != viewId) return true;
    // Or in the other pane, which is about to let go of it.
    if (SplitPaneScope.leftBehind(context)) return true;
    final field = context.findAncestorWidgetOfExactType<EditableText>();
    if (field != null) {
      // The text of a message is one too, once it has been clicked.
      if (!field.readOnly) return field.focusNode == over;
      final selection = field.controller.selection;
      return !selection.isValid || selection.isCollapsed;
    }
    final region = context.findAncestorStateOfType<SelectableRegionState>();
    return region == null ||
        !region.contextMenuButtonItems.any(
          (item) => item.type == ContextMenuButtonType.copy,
        );
  }
}

final windowReturnProvider = Provider<WindowReturn>(WindowReturn.new);
