// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:ui' show FlutterView, PlatformDispatcher, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/injected_providers.dart';
import '../accounts/account_registry.dart';
import '../accounts/account_windows.dart';
import '../accounts/active_client.dart';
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
  const ChatWindowEntry({required this.viewId, required this.roomId});

  /// The engine's id for the window's view, as [FlutterView.viewId] has it.
  final int viewId;
  final String roomId;

  @override
  bool operator ==(Object other) =>
      other is ChatWindowEntry &&
      other.viewId == viewId &&
      other.roomId == roomId;

  @override
  int get hashCode => Object.hash(viewId, roomId);
}

/// How big a chat window opens, in logical pixels: a chat column, not the
/// whole app.
const kChatWindowSize = Size(720, 820);

/// The native half: makes, shows, retitles and closes the windows.
abstract class ChatWindowPlatform {
  /// Whether this platform can open a chat in a window of its own. Where it
  /// cannot (macOS so far), "Open in new window" is not offered.
  bool get supported;

  /// Makes a window, hidden, and returns its view's id, or null when it could
  /// not be made.
  Future<int?> open({required String title, required Size size});

  /// Shows the window and brings it to the front.
  Future<void> show(int viewId);

  Future<void> setTitle(int viewId, String title);

  /// Closes the window. Its view must already be out of the widget tree.
  Future<void> close(int viewId);

  /// Called when the person closes a window, with its view's id. The window
  /// stays until [close].
  set onCloseRequested(void Function(int viewId)? handler);
}

class MethodChannelChatWindows implements ChatWindowPlatform {
  MethodChannelChatWindows() {
    _channel.setMethodCallHandler(_handle);
  }

  static const _channel = MethodChannel('hardline/chat_windows');

  void Function(int viewId)? _onCloseRequested;

  @override
  set onCloseRequested(void Function(int viewId)? handler) =>
      _onCloseRequested = handler;

  Future<Object?> _handle(MethodCall call) async {
    if (call.method == 'closeRequested' && call.arguments is int) {
      final handler = _onCloseRequested;
      // Nobody to take the view out of the tree: an error, so that the
      // runner closes the window itself.
      if (handler == null) {
        throw PlatformException(code: 'no-handler');
      }
      handler(call.arguments as int);
      return null;
    }
    throw MissingPluginException();
  }

  // macOS needs its engine started with several views allowed, which its
  // embedder only offers internally so far.
  @override
  bool get supported => !kIsWeb && (Platform.isWindows || Platform.isLinux);

  @override
  Future<int?> open({required String title, required Size size}) async {
    try {
      return await _channel.invokeMethod<int>('open', {
        'engineId': PlatformDispatcher.instance.engineId,
        'title': title,
        'width': size.width.round(),
        'height': size.height.round(),
      });
    } on PlatformException catch (error) {
      debugPrint('[chat windows] open: $error');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> _call(String method, Map<String, Object?> args) async {
    try {
      await _channel.invokeMethod<Object?>(method, args);
    } on PlatformException catch (error) {
      debugPrint('[chat windows] $method: $error');
    } on MissingPluginException {
      // A runner without chat windows: nothing was opened to act on.
    }
  }

  @override
  Future<void> show(int viewId) => _call('show', {'viewId': viewId});

  @override
  Future<void> setTitle(int viewId, String title) =>
      _call('setTitle', {'viewId': viewId, 'title': title});

  @override
  Future<void> close(int viewId) => _call('close', {'viewId': viewId});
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
  binding.scheduleFrame();
}

final chatWindowAfterFrameProvider = Provider<AfterFrame>(
  (ref) => _afterNextFrame,
);

/// The chats open in windows of their own, in the order they were opened.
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
    final session = _session = _Session();
    ref.onDispose(() {
      final platform = session.platform;
      if (platform == null) return;
      platform.onCloseRequested = null;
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
  /// [visibleRoomIdsProvider], where no platform channel need exist.
  ChatWindowPlatform get _platform {
    final session = _session;
    final wired = session.platform;
    if (wired != null) return wired;
    final platform = ref.read(chatWindowPlatformProvider);
    platform.onCloseRequested = close;
    return session.platform = platform;
  }

  bool get supported => _platform.supported;

  ChatWindowEntry? entryFor(String roomId) {
    for (final entry in state) {
      if (entry.roomId == roomId) return entry;
    }
    return null;
  }

  /// Opens [roomId] in a window of its own, or brings its window to the
  /// front when it already has one.
  ///
  /// Where there are no chat windows, the room opens beside the current chat
  /// instead, which is the closest thing. Returns whether a window shows it.
  Future<bool> open(String roomId, {required String roomName}) async {
    final existing = entryFor(roomId);
    if (existing != null) {
      unawaited(_platform.show(existing.viewId));
      return true;
    }
    if (!_platform.supported) {
      ref.read(splitViewProvider.notifier).openBeside(roomId);
      return false;
    }
    if (!_opening.add(roomId)) return true;
    try {
      final platform = _platform;
      final viewId = await platform.open(
        title: _titleFor(roomName),
        size: kChatWindowSize,
      );
      if (!ref.mounted) {
        if (viewId != null) unawaited(platform.close(viewId));
        return false;
      }
      final arrived =
          viewId != null &&
          await ref.read(chatWindowViewLookupProvider)(viewId);
      if (!ref.mounted || viewId == null || !arrived) {
        if (viewId != null) unawaited(platform.close(viewId));
        if (ref.mounted) {
          ref.read(splitViewProvider.notifier).openBeside(roomId);
        }
        return false;
      }
      // Moved out of the second pane rather than shown twice.
      final split = ref.read(splitViewProvider.notifier);
      if (ref.read(splitViewProvider).roomId == roomId) split.close();
      _session.views.add(viewId);
      state = [...state, ChatWindowEntry(viewId: viewId, roomId: roomId)];
      return true;
    } finally {
      _opening.remove(roomId);
    }
  }

  /// Takes the window's view out of the tree, then closes the window.
  void close(int viewId) {
    _session.views.remove(viewId);
    final before = state;
    state = [
      for (final entry in before)
        if (entry.viewId != viewId) entry,
    ];
    final platform = _platform;
    ref.read(chatWindowAfterFrameProvider)(() => platform.close(viewId));
  }

  void closeRoom(String roomId) {
    final entry = entryFor(roomId);
    if (entry != null) close(entry.viewId);
  }

  /// The window's title follows the room's name.
  void retitle(int viewId, String roomName) =>
      unawaited(_platform.setTitle(viewId, _titleFor(roomName)));

  String _titleFor(String roomName) =>
      '$roomName - ${ref.read(mainWindowTitleProvider)}';
}

class _Session {
  ChatWindowPlatform? platform;

  /// The view ids of the state.
  final views = <int>{};
}

final chatWindowsProvider =
    NotifierProvider<ChatWindows, List<ChatWindowEntry>>(ChatWindows.new);

/// Whether a click on a room should open it in a window of its own:
/// Shift-click, as in a browser.
bool opensInWindow() => HardwareKeyboard.instance.isShiftPressed;
