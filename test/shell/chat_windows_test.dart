// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/platform/file_dialog.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/core/storage/account_values.dart';
import 'package:hardline/features/accounts/account_actions.dart';
import 'package:hardline/features/chat/chat_panel.dart';
import 'package:hardline/theme/theme_controller.dart';
import 'package:hardline/features/shell/chat_window_scope.dart';
import 'package:hardline/features/shell/chat_window_views.dart';
import 'package:hardline/features/shell/chat_windows.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/settings/system/system_prefs.dart';
import 'package:hardline/features/shell/split_view.dart';
import 'package:hardline/features/shell/window_return.dart';
import 'package:hardline/features/chat/composer_focus.dart';
import 'package:hardline/features/spaces/space_summary.dart';
import 'package:hardline/features/voice/voice_participants_provider.dart';
import 'package:hardline/core/util/snapshot_list.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _a = '!a:example.org';
const _b = '!b:example.org';
const _c = '!c:example.org';

/// Records what the app asked of the runner, and hands out view ids.
class _FakePlatform implements ChatWindowPlatform {
  _FakePlatform({this.supported = true, this.refuse = false});

  @override
  final bool supported;

  /// Every `open` fails, as when the runner could not make the window.
  final bool refuse;

  /// While set, `open` waits for it, as the runner takes its time.
  Completer<void>? holdOpen;

  var _nextView = 1;
  final calls = <String>[];
  final framesAsked = <ChatWindowFrame?>[];
  ChatWindowFrame? currentFrame = (x: 10, y: 20, width: 500, height: 600);
  void Function(int viewId)? closeHandler;
  WindowStateHandler? stateHandler;
  WindowStateHandler? mainHandler;
  Future<void> Function()? closeAllHandler;

  @override
  set onCloseRequested(void Function(int viewId)? handler) =>
      closeHandler = handler;

  @override
  set onStateChanged(WindowStateHandler? handler) => stateHandler = handler;

  @override
  set onMainStateChanged(WindowStateHandler? handler) => mainHandler = handler;

  @override
  Future<void> showMain() async => calls.add('showMain');

  /// What the runner says of the main window when asked.
  ({bool active, bool visible})? mainNow;

  @override
  Future<({bool active, bool visible})?> mainState() async => mainNow;

  /// The runner reporting that [viewId] came to the front or left it.
  void activate(int viewId, bool active) =>
      stateHandler!(viewId, active: active, visible: true);

  @override
  set onCloseAll(Future<void> Function()? handler) => closeAllHandler = handler;

  @override
  Future<int?> open({
    required String title,
    required Size size,
    ChatWindowFrame? frame,
  }) async {
    calls.add('open $title');
    framesAsked.add(frame);
    await holdOpen?.future;
    if (refuse) return null;
    return _nextView++;
  }

  @override
  Future<void> show(int viewId) async => calls.add('show $viewId');

  @override
  Future<void> setTitle(int viewId, String title) async =>
      calls.add('title $viewId $title');

  @override
  Future<void> setAlwaysOnTop(int viewId, bool onTop) async =>
      calls.add('onTop $viewId $onTop');

  @override
  Future<ChatWindowFrame?> frameOf(int viewId) async => currentFrame;

  @override
  Future<void> widen(int viewId, int by) async =>
      calls.add('widen $viewId $by');

  @override
  Future<void> close(int viewId) async => calls.add('close $viewId');
}

void main() {
  late FakeMatrixClient client;
  late List<VoidCallback> frames;
  late MemoryAccountValues values;

  setUp(() {
    // As after `Client.init`: the rooms are loaded.
    client = FakeMatrixClient()..roomsLoading = Future<void>.value();
    client.addRoom(_a, name: 'Alpha');
    client.addRoom(_b, name: 'Bravo');
    client.addRoom(_c, name: 'Charlie');
    frames = [];
    values = MemoryAccountValues();
  });

  /// Runs what was waiting for the next frame.
  void frame() {
    final pending = [...frames];
    frames.clear();
    for (final action in pending) {
      action();
    }
  }

  /// Lets a close ask the runner where the window was, then runs the frame
  /// it waits for.
  Future<void> settleClose() async {
    await pumpEventQueue();
    frame();
    await pumpEventQueue();
  }

  List<Override> overrides(
    SharedPreferences prefs,
    _FakePlatform platform, {
    bool viewArrives = true,
    FakeMatrixClient? account,
  }) => [
    prefsProvider.overrideWithValue(prefs),
    clientProvider.overrideWithValue(account ?? client),
    accountValuesProvider.overrideWithValue(values),
    chatWindowPlatformProvider.overrideWithValue(platform),
    chatWindowViewLookupProvider.overrideWithValue((_) async => viewArrives),
    chatWindowAfterFrameProvider.overrideWithValue(frames.add),
    mainWindowTitleProvider.overrideWithValue('Hardline'),
    // Nobody in a call; and no wall-clock timer left behind by a test.
    voiceParticipantsProvider.overrideWith(
      (ref, roomId) => const ListSnapshot.empty(),
    ),
  ];

  Future<ProviderContainer> container(
    _FakePlatform platform, {
    bool viewArrives = true,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(
      overrides: overrides(prefs, platform, viewArrives: viewArrives),
    );
    addTearDown(c.dispose);
    c.read(selectedSpaceIdProvider.notifier).select(kOtherRoomsId);
    c
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: kOtherRoomsId, roomId: _a);
    return c;
  }

  test('opens a room in a window, in front once the runner says so', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    final windows = c.read(chatWindowsProvider.notifier);

    expect(await windows.open(_b, roomName: 'Bravo'), isTrue);
    expect(platform.calls, ['open #Bravo - Hardline']);
    expect(c.read(chatWindowsProvider), [
      const ChatWindowEntry(viewId: 1, roomId: _b),
    ]);
    // Still hidden: the main window's room is the one being read.
    expect(c.read(roomsInFrontProvider), {_a});

    platform.activate(1, true);
    expect(c.read(roomsInFrontProvider), {_b});
    platform.activate(1, false);
    expect(c.read(roomsInFrontProvider), {_a});
  });

  test('a minimised window is neither in front nor on screen', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');

    platform.stateHandler!(1, active: false, visible: false);
    expect(c.read(chatWindowsProvider).single.visible, isFalse);
    expect(c.read(roomsInFrontProvider), {_a});

    platform.mainHandler!(-1, active: false, visible: false);
    expect(c.read(mainWindowStateProvider), (active: false, visible: false));
    // Neither window in front (another app is): nothing is being read.
    expect(c.read(roomsInFrontProvider), isEmpty);
    platform.mainHandler!(-1, active: true, visible: true);
    expect(c.read(roomsInFrontProvider), {_a});
  });

  test('asks how the main window stands once it starts listening', () async {
    final platform = _FakePlatform()..mainNow = (active: false, visible: false);
    final c = await container(platform);
    await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');
    await pumpEventQueue();
    expect(c.read(mainWindowStateProvider), (active: false, visible: false));
  });

  test('the main window keeps the room, which is not read there', () async {
    final platform = _FakePlatform();
    final c = await container(platform);

    await c.read(chatWindowsProvider.notifier).open(_a, roomName: 'Alpha');
    expect(c.read(selectedRoomIdProvider), _a);
    expect(c.read(roomsInWindowsProvider), {_a});
    // Only a note shows it in the main window.
    expect(c.read(roomsInFrontProvider), isEmpty);
  });

  test(
    'a room that has a window is brought forward, not opened twice',
    () async {
      final platform = _FakePlatform();
      final c = await container(platform);
      final windows = c.read(chatWindowsProvider.notifier);

      await windows.open(_b, roomName: 'Bravo');
      await windows.open(_b, roomName: 'Bravo');
      expect(platform.calls, ['open #Bravo - Hardline', 'show 1']);
      expect(c.read(chatWindowsProvider), hasLength(1));
    },
  );

  test('a double click opens one window', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    final windows = c.read(chatWindowsProvider.notifier);

    await Future.wait([
      windows.open(_b, roomName: 'Bravo'),
      windows.open(_b, roomName: 'Bravo'),
    ]);
    expect(
      platform.calls.where((call) => call.startsWith('open')),
      hasLength(1),
    );
    expect(c.read(chatWindowsProvider), hasLength(1));
  });

  test('closing by hand takes the view out, closes the window after a frame '
      'and brings the chat back', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    final windows = c.read(chatWindowsProvider.notifier);
    await windows.open(_b, roomName: 'Bravo');
    await windows.open(_c, roomName: 'Charlie');

    // The person closes Bravo's window with its close button.
    platform.closeHandler!(1);
    expect(c.read(chatWindowsProvider), [
      const ChatWindowEntry(viewId: 2, roomId: _c),
    ]);
    expect(c.read(selectedRoomIdProvider), _b);
    expect(platform.calls, isNot(contains('close 1')));
    await settleClose();
    expect(platform.calls.last, 'close 1');
  });

  test('the chat comes back into the first pane', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    final windows = c.read(chatWindowsProvider.notifier);
    c.read(splitViewProvider.notifier).openBeside(_c);
    await windows.open(_b, roomName: 'Bravo');

    windows.bringBack(1);
    expect(c.read(splitViewProvider).roomId, _c);
    expect(c.read(selectedRoomIdProvider), _b);
  });

  test(
    'a room still in a pane comes back there, the other pane kept',
    () async {
      final platform = _FakePlatform();
      final c = await container(platform);
      final windows = c.read(chatWindowsProvider.notifier);
      c.read(splitViewProvider.notifier).openBeside(_c);
      await windows.open(_c, roomName: 'Charlie');

      windows.bringBack(1);
      expect(c.read(selectedRoomIdProvider), _a);
      expect(c.read(splitViewProvider).roomId, _c);
      expect(c.read(splitViewProvider).secondFocused, isTrue);
    },
  );

  test('a window this side does not know closes when asked', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');
    platform.closeHandler!(9);
    await pumpEventQueue();
    expect(platform.calls.last, 'close 9');
  });

  test('a second close request waits for the first', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');
    platform.closeHandler!(1);
    platform.closeHandler!(1);
    await pumpEventQueue();
    // The view is still in the tree until the frame.
    expect(platform.calls, isNot(contains('close 1')));
    await settleClose();
    expect(platform.calls.where((call) => call == 'close 1'), hasLength(1));
  });

  test('the main window waits for a window closed just before', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');
    platform.closeHandler!(1);
    var answered = false;
    unawaited(platform.closeAllHandler!().then((_) => answered = true));
    await pumpEventQueue();
    expect(answered, isFalse);
    await settleClose();
    expect(answered, isTrue);
    expect(platform.calls.last, 'close 1');
  });

  test(
    'a window still opening when the main window closes is closed',
    () async {
      final platform = _FakePlatform()..holdOpen = Completer<void>();
      final c = await container(platform);
      final opened = c
          .read(chatWindowsProvider.notifier)
          .open(_b, roomName: 'Bravo');
      await pumpEventQueue();
      await platform.closeAllHandler!();
      platform.holdOpen!.complete();
      expect(await opened, isFalse);
      expect(c.read(chatWindowsProvider), isEmpty);
      expect(platform.calls.last, 'close 1');
    },
  );

  test('a window the runner destroyed on its own leaves the state', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    final windows = c.read(chatWindowsProvider.notifier);
    await windows.open(_b, roomName: 'Bravo');
    windows.viewGone(1);
    expect(c.read(chatWindowsProvider), isEmpty);
    expect(windows.entryFor(_b), isNull);
  });

  test('while the app quits, nothing opens by itself', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    final windows = c.read(chatWindowsProvider.notifier);
    await windows.open(_b, roomName: 'Bravo');
    final closing = platform.closeAllHandler!();
    await settleClose();
    await closing;
    expect(await windows.open(_c, roomName: 'Charlie', beside: false), isFalse);
    expect(
      platform.calls.where((call) => call.startsWith('open')),
      hasLength(1),
    );
    // The person asking for one means the app stays.
    expect(await windows.open(_c, roomName: 'Charlie'), isTrue);
  });

  test('closed while the main window is in the tray, it stays there', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');
    platform.mainHandler!(-1, active: false, visible: false);

    platform.closeHandler!(1);
    expect(c.read(chatWindowsProvider), isEmpty);
    expect(platform.calls, isNot(contains('showMain')));
  });

  test('a window opens where its room\'s window was last', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    final windows = c.read(chatWindowsProvider.notifier);
    await windows.open(_b, roomName: 'Bravo');
    windows.close(1);
    await settleClose();
    expect(values.values.keys, contains('chat_window_frames_v1'));

    platform.currentFrame = null;
    await windows.open(_b, roomName: 'Bravo');
    await windows.open(_c, roomName: 'Charlie');
    expect(platform.framesAsked, [
      null,
      (x: 10, y: 20, width: 500, height: 600),
      null,
    ]);
  });

  test('a frame kept by an earlier run is used', () async {
    values.values['chat_window_frames_v1'] =
        '{"$_b":{"x":1,"y":2,"width":400,"height":500}}';
    final platform = _FakePlatform();
    final c = await container(platform);
    await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');
    expect(platform.framesAsked.single, (x: 1, y: 2, width: 400, height: 500));
  });

  test('always on top is passed on and remembered on the entry', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    final windows = c.read(chatWindowsProvider.notifier);
    await windows.open(_b, roomName: 'Bravo');

    windows.setAlwaysOnTop(1, true);
    windows.setAlwaysOnTop(1, true);
    expect(platform.calls.where((call) => call.startsWith('onTop')), [
      'onTop 1 true',
    ]);
    expect(c.read(chatWindowsProvider).single.onTop, isTrue);
  });

  test('the main window closing closes every window first', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    final windows = c.read(chatWindowsProvider.notifier);
    await windows.open(_b, roomName: 'Bravo');
    await windows.open(_c, roomName: 'Charlie');

    var done = false;
    unawaited(platform.closeAllHandler!().then((_) => done = true));
    expect(c.read(chatWindowsProvider), isEmpty);
    await pumpEventQueue();
    expect(done, isFalse);
    await settleClose();
    expect(done, isTrue);
    expect(platform.calls, containsAll(['close 1', 'close 2']));
    // Not brought back: the main window is on its way out.
    expect(c.read(selectedRoomIdProvider), _a);
  });

  test('a runner that cannot make the window opens the room beside', () async {
    final platform = _FakePlatform(refuse: true);
    final c = await container(platform);

    expect(
      await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo'),
      isFalse,
    );
    expect(c.read(chatWindowsProvider), isEmpty);
    expect(c.read(splitViewProvider).roomId, _b);
  });

  test('a view the engine never announces is closed again', () async {
    final platform = _FakePlatform();
    final c = await container(platform, viewArrives: false);

    expect(
      await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo'),
      isFalse,
    );
    expect(platform.calls, ['open #Bravo - Hardline', 'close 1']);
    expect(c.read(splitViewProvider).roomId, _b);
  });

  test('where there are no chat windows, the open room stays put', () async {
    final c = await container(_FakePlatform(supported: false));
    await c.read(chatWindowsProvider.notifier).open(_a, roomName: 'Alpha');
    expect(c.read(selectedRoomIdProvider), _a);
    expect(c.read(splitViewProvider).isOpen, isFalse);
  });

  test('where there are no chat windows, the room opens beside', () async {
    final platform = _FakePlatform(supported: false);
    final c = await container(platform);

    await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');
    expect(platform.calls, isEmpty);
    expect(c.read(splitViewProvider).roomId, _b);
  });

  test('signing in, out or over closes every window', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    c.listen(chatWindowsProvider, (_, _) {});
    await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');

    c.read(accountActionsProvider.notifier).state = const AccountActionState(
      busy: true,
    );
    expect(c.read(chatWindowsProvider), isEmpty);
    await settleClose();
    expect(platform.calls.last, 'close 1');
  });

  test('signing out an account that is not shown leaves them', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    c.listen(chatWindowsProvider, (_, _) {});
    await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');

    c.read(accountActionsProvider.notifier).state = const AccountActionState(
      busy: true,
      keepsClient: true,
    );
    await settleClose();
    expect(c.read(chatWindowsProvider), hasLength(1));
    expect(platform.calls, isNot(contains('close 1')));
  });

  test('a window still opening when the account changes is closed', () async {
    final platform = _FakePlatform()..holdOpen = Completer<void>();
    final c = await container(platform);
    c.listen(chatWindowsProvider, (_, _) {});
    final opened = c
        .read(chatWindowsProvider.notifier)
        .open(_b, roomName: 'Bravo');
    await pumpEventQueue();

    c.updateOverrides(
      overrides(
        await SharedPreferences.getInstance(),
        platform,
        account: FakeMatrixClient(),
      ),
    );
    c.read(chatWindowsProvider);
    platform.holdOpen!.complete();
    expect(await opened, isFalse);
    expect(c.read(chatWindowsProvider), isEmpty);
    expect(platform.calls.last, 'close 1');
  });

  test('bringing a chat back shows the main window', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    final windows = c.read(chatWindowsProvider.notifier);
    await windows.open(_b, roomName: 'Bravo');
    windows.bringBack(1);
    expect(platform.calls, contains('showMain'));
  });

  test('another account closes every window', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    c.listen(chatWindowsProvider, (_, _) {});
    await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');

    c.updateOverrides(
      overrides(
        await SharedPreferences.getInstance(),
        platform,
        account: FakeMatrixClient(),
      ),
    );
    expect(c.read(chatWindowsProvider), isEmpty);
    frame();
    expect(platform.calls.last, 'close 1');
  });

  test('the members card widens the window, and narrows it again', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    final windows = c.read(chatWindowsProvider.notifier);
    await windows.open(_b, roomName: 'Bravo');

    windows.toggleMembers(1);
    expect(c.read(chatWindowsProvider).single.membersOpen, isTrue);
    windows.toggleMembers(1);
    expect(c.read(chatWindowsProvider).single.membersOpen, isFalse);
    expect(platform.calls.where((call) => call.startsWith('widen')), [
      'widen 1 $kMembersCardGrowth',
      'widen 1 -$kMembersCardGrowth',
    ]);
  });

  group('reopening at the next start', () {
    Future<void> turnOn(ProviderContainer c) => c
        .read(systemPrefsProvider.notifier)
        .update((p) => p.copyWith(reopenChatWindows: true));

    test('opens what was open when the main window closed', () async {
      final platform = _FakePlatform();
      final c = await container(platform);
      final windows = c.read(chatWindowsProvider.notifier);
      await windows.open(_b, roomName: 'Bravo');
      await windows.open(_c, roomName: 'Charlie');
      final closing = platform.closeAllHandler!();
      await settleClose();
      await closing;
      expect(c.read(chatWindowsProvider), isEmpty);

      // The next start, with the same account's storage.
      final next = _FakePlatform();
      final c2 = await container(next);
      await turnOn(c2);
      await c2.read(chatWindowsProvider.notifier).reopen();
      expect(c2.read(chatWindowsProvider).map((e) => e.roomId), [_b, _c]);
    });

    test('waits for a main window started minimised', () async {
      final platform = _FakePlatform();
      final c = await container(platform);
      await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');
      await pumpEventQueue();

      final next = _FakePlatform()..mainNow = (active: false, visible: false);
      final c2 = await container(next);
      await turnOn(c2);
      final reopening = c2.read(chatWindowsProvider.notifier).reopen();
      await pumpEventQueue();
      expect(c2.read(chatWindowsProvider), isEmpty);

      next.mainHandler!(-1, active: true, visible: true);
      await reopening;
      expect(c2.read(chatWindowsProvider).map((e) => e.roomId), [_b]);
    });

    test('not a window the person closed', () async {
      final platform = _FakePlatform();
      final c = await container(platform);
      final windows = c.read(chatWindowsProvider.notifier);
      await windows.open(_b, roomName: 'Bravo');
      await windows.open(_c, roomName: 'Charlie');
      windows.bringBack(1);
      await settleClose();

      final next = _FakePlatform();
      final c2 = await container(next);
      await turnOn(c2);
      await c2.read(chatWindowsProvider.notifier).reopen();
      expect(c2.read(chatWindowsProvider).map((e) => e.roomId), [_c]);
    });

    test('closed by "Close all windows" on the taskbar, still open', () async {
      final platform = _FakePlatform();
      final c = await container(platform);
      final windows = c.read(chatWindowsProvider.notifier);
      await windows.open(_b, roomName: 'Bravo');
      // The chat window gets its close a moment before the main window.
      platform.closeHandler!(1);
      final closing = platform.closeAllHandler!();
      await settleClose();
      await closing;

      final next = _FakePlatform();
      final c2 = await container(next);
      await turnOn(c2);
      await c2.read(chatWindowsProvider.notifier).reopen();
      expect(c2.read(chatWindowsProvider).map((e) => e.roomId), [_b]);
    });

    test('every window closed by the taskbar before the main window, still '
        'open', () async {
      final platform = _FakePlatform();
      final c = await container(platform);
      final windows = c.read(chatWindowsProvider.notifier);
      await windows.open(_b, roomName: 'Bravo');
      platform.closeHandler!(1);
      await settleClose();
      // No chat window left, so the main window closes straight away.
      expect(
        await WidgetsBinding.instance.handleRequestAppExit(),
        AppExitResponse.exit,
      );

      final next = _FakePlatform();
      final c2 = await container(next);
      await turnOn(c2);
      await c2.read(chatWindowsProvider.notifier).reopen();
      expect(c2.read(chatWindowsProvider).map((e) => e.roomId), [_b]);
    });

    test(
      'a window that cannot be made is skipped, not opened beside',
      () async {
        final platform = _FakePlatform();
        final c = await container(platform);
        await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');
        await pumpEventQueue();

        final next = _FakePlatform(refuse: true);
        final c2 = await container(next);
        await turnOn(c2);
        await c2.read(chatWindowsProvider.notifier).reopen();
        expect(c2.read(chatWindowsProvider), isEmpty);
        expect(c2.read(splitViewProvider).roomId, isNull);
      },
    );

    test(
      'nothing, and nothing forgotten, before the client is set up',
      () async {
        final platform = _FakePlatform();
        final c = await container(platform);
        await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');
        await pumpEventQueue();

        client.roomsLoading = null;
        final c2 = await container(_FakePlatform());
        await turnOn(c2);
        await c2.read(chatWindowsProvider.notifier).reopen();
        expect(c2.read(chatWindowsProvider), isEmpty);

        client.roomsLoading = Future<void>.value();
        final c3 = await container(_FakePlatform());
        await turnOn(c3);
        await c3.read(chatWindowsProvider.notifier).reopen();
        expect(c3.read(chatWindowsProvider).map((e) => e.roomId), [_b]);
      },
    );

    test('nothing while the setting is off, its default', () async {
      final platform = _FakePlatform();
      final c = await container(platform);
      await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');
      await pumpEventQueue();

      final next = _FakePlatform();
      final c2 = await container(next);
      await c2.read(chatWindowsProvider.notifier).reopen();
      expect(c2.read(chatWindowsProvider), isEmpty);
      expect(next.calls, isEmpty);
    });

    test('not a room the account has left since', () async {
      final platform = _FakePlatform();
      final c = await container(platform);
      await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');
      await pumpEventQueue();
      client.rooms.removeWhere((room) => room.id == _b);

      final next = _FakePlatform();
      final c2 = await container(next);
      await turnOn(c2);
      await c2.read(chatWindowsProvider.notifier).reopen();
      expect(c2.read(chatWindowsProvider), isEmpty);
      expect(values.values['chat_windows_open_v1'], '[]');
    });
  });

  test('the title follows the room name', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    final windows = c.read(chatWindowsProvider.notifier);
    await windows.open(_b, roomName: 'Bravo');

    windows.retitle(1, 'Bravo (renamed)');
    expect(platform.calls.last, 'title 1 #Bravo (renamed) - Hardline');
  });

  group('the window', () {
    Future<ProviderContainer> pumpWindow(
      WidgetTester tester,
      _FakePlatform platform,
    ) async {
      tester.view.physicalSize = const Size(720, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = await container(platform);
      await tester.runAsync(
        () => c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo'),
      );
      // Drawn here into the test's own view: a second one cannot be made
      // under `flutter test`. integration_test/chat_window_flow.dart does it
      // in a real window.
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: ChatWindowApp(entry: c.read(chatWindowsProvider).single),
        ),
      );
      await tester.pump();
      return c;
    }

    testWidgets('shows the chat, then itself, without the side card', (
      tester,
    ) async {
      final platform = _FakePlatform();
      await pumpWindow(tester, platform);
      expect(find.byKey(const Key('chat_window_$_b')), findsOneWidget);
      expect(find.text('Bravo'), findsWidgets);
      expect(find.byKey(const Key('chat_header_side_card')), findsNothing);
      expect(find.byKey(const Key('chat_header_open_window')), findsNothing);
      // The window's own buttons, in the design's order; not the main
      // window's menu.
      final order = [
        'chat_window_members',
        'chat_window_on_top',
        'chat_window_back',
      ].map((key) => tester.getCenter(find.byKey(Key(key))).dx).toList();
      expect(order, [...order]..sort());
      expect(find.byKey(const Key('chat_header_more')), findsNothing);
      expect(platform.calls, contains('show 1'));
    });

    testWidgets('its members card opens beside the chat', (tester) async {
      final platform = _FakePlatform();
      final c = await pumpWindow(tester, platform);
      expect(find.byKey(const Key('chat_window_members_card')), findsNothing);
      await tester.tap(find.byKey(const Key('chat_window_members')));
      await tester.pump();
      expect(c.read(chatWindowsProvider).single.membersOpen, isTrue);
      expect(platform.calls, contains('widen 1 $kMembersCardGrowth'));
      expect(find.byKey(const Key('chat_window_members_card')), findsOneWidget);
    });

    testWidgets('Ctrl+W brings the chat back', (tester) async {
      final platform = _FakePlatform();
      final c = await pumpWindow(tester, platform);
      await tester.tap(find.byKey(const Key('chat_window_$_b')));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(c.read(chatWindowsProvider), isEmpty);
      expect(c.read(selectedRoomIdProvider), _b);
      await tester.pump();
      frame();
      await tester.pump();
      expect(platform.calls.last, 'close 1');
    });

    testWidgets('its header keeps it on top and brings the chat back', (
      tester,
    ) async {
      final platform = _FakePlatform();
      final c = await pumpWindow(tester, platform);
      await tester.tap(find.byKey(const Key('chat_window_on_top')));
      await tester.pump();
      expect(platform.calls, contains('onTop 1 true'));
      // Pressed, it says so.
      expect(find.byTooltip('Always on top: on'), findsOneWidget);

      await tester.tap(find.byKey(const Key('chat_window_back')));
      await tester.pump();
      expect(c.read(chatWindowsProvider), isEmpty);
      expect(c.read(selectedRoomIdProvider), _b);
    });
  });

  testWidgets('a window coming to the front takes the keyboard back', (
    tester,
  ) async {
    final main = FocusNode();
    final chat = FocusNode();
    addTearDown(main.dispose);
    addTearDown(chat.dispose);
    Widget build({required bool mainActive}) => Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          FollowWindowFocus(
            active: mainActive,
            child: Focus(focusNode: main, child: const SizedBox()),
          ),
          FollowWindowFocus(
            active: !mainActive,
            child: Focus(focusNode: chat, child: const SizedBox()),
          ),
        ],
      ),
    );

    await tester.pumpWidget(build(mainActive: true));
    main.requestFocus();
    await tester.pump();
    // The chat window comes to the front by its title bar.
    await tester.pumpWidget(build(mainActive: false));
    chat.requestFocus();
    await tester.pump();
    expect(chat.hasPrimaryFocus, isTrue);
    // Back to the main window: its composer has the keyboard again.
    await tester.pumpWidget(build(mainActive: true));
    await tester.pump();
    expect(main.hasPrimaryFocus, isTrue);
  });

  testWidgets(
    'the window that comes to the front gets the caret',
    (tester) async {
      final platform = _FakePlatform();
      final c = await container(platform);
      c
          .read(splitViewProvider.notifier)
          .open(spaceId: kOtherRoomsId, roomId: _a);
      final sub = c.listen(windowReturnProvider, (_, _) {});
      addTearDown(sub.close);
      await tester.runAsync(
        () => c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo'),
      );
      String? asked() => c.read(composerFocusProvider)?.roomId;

      platform.mainHandler!(0, active: false, visible: true);
      platform.activate(1, true);
      await tester.pump();
      expect(asked(), _b);
      c.read(composerFocusProvider.notifier).clear();
      platform.activate(1, false);
      expect(asked(), isNull);
      platform.mainHandler!(0, active: true, visible: true);
      await tester.pump();
      expect(asked(), _a);

      // Clicked in while the chat window is still in front: the click decides.
      c.read(composerFocusProvider.notifier).clear();
      platform.mainHandler!(0, active: false, visible: true);
      platform.activate(1, true);
      await tester.pump();
      c.read(composerFocusProvider.notifier).clear();
      await tester.tapAt(Offset.zero);
      platform.activate(1, false);
      platform.mainHandler!(0, active: true, visible: true);
      await tester.pump();
      expect(asked(), isNull);

      // With only the note about its window there, nothing is written in.
      c.read(composerFocusProvider.notifier).clear();
      c
          .read(selectedRoomIdsProvider.notifier)
          .select(spaceId: kOtherRoomsId, roomId: _b);
      platform.mainHandler!(0, active: false, visible: true);
      platform.mainHandler!(0, active: true, visible: true);
      await tester.pump();
      expect(asked(), isNull);

      // A file dialog of the chat window belongs to the main one on Windows.
      platform.mainHandler!(0, active: false, visible: true);
      platform.activate(1, true);
      await tester.pump();
      c.read(composerFocusProvider.notifier).clear();
      platform.calls.clear();
      final dialog = Completer<void>();
      final done = fileDialog(() => dialog.future);
      platform.activate(1, false);
      platform.mainHandler!(0, active: true, visible: true);
      await tester.pump();
      expect(asked(), isNull);
      dialog.complete();
      await done;
      expect(platform.calls, ['show 1']);
      final back = c.read(windowReturnProvider);
      // On its way to the front, which takes a moment.
      expect(back.inFront(1), isFalse);
      var waited = false;
      unawaited(back.broughtBack().then((_) => waited = true));
      await tester.pump();
      expect(waited, isFalse);
      platform.mainHandler!(0, active: false, visible: true);
      platform.activate(1, true);
      await tester.pump();
      expect(waited, isTrue);
      expect(back.inFront(1), isTrue);
      platform.activate(1, false);
      platform.mainHandler!(0, active: true, visible: true);
      await tester.pump();
      expect(back.inFront(1), isFalse);

      // Each of two dialogs brings it back.
      platform.mainHandler!(0, active: false, visible: true);
      platform.activate(1, true);
      await tester.pump();
      platform.calls.clear();
      final two = [Completer<void>(), Completer<void>()];
      final both = [for (final one in two) fileDialog(() => one.future)];
      for (var i = 1; i >= 0; i--) {
        platform.activate(1, false);
        platform.mainHandler!(0, active: true, visible: true);
        two[i].complete();
        await both[i];
        platform.mainHandler!(0, active: false, visible: true);
        platform.activate(1, true);
        await tester.pump();
      }
      expect(platform.calls, ['show 1', 'show 1']);

      // One forgotten in the main window does not stand in for a later one.
      platform.calls.clear();
      final old = Completer<void>(), later = Completer<void>();
      final oldDone = fileDialog(() => old.future);
      platform.activate(1, false);
      platform.mainHandler!(0, active: true, visible: true);
      await tester.tapAt(Offset.zero);
      platform.mainHandler!(0, active: false, visible: true);
      platform.activate(1, true);
      await tester.pump();
      final laterDone = fileDialog(() => later.future);
      platform.activate(1, false);
      platform.mainHandler!(0, active: true, visible: true);
      old.complete();
      await oldDone;
      expect(platform.calls, isEmpty);
      later.complete();
      await laterDone;
      expect(platform.calls, ['show 1']);

      // But not over somebody who writes in the main window by then.
      platform.mainHandler!(0, active: false, visible: true);
      platform.activate(1, true);
      await tester.pump();
      platform.calls.clear();
      final open = Completer<void>();
      final closed = fileDialog(() => open.future);
      platform.activate(1, false);
      platform.mainHandler!(0, active: true, visible: true);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      open.complete();
      await closed;
      expect(platform.calls, isEmpty);

      // Closing its window puts it back there, ready to write in.
      c
          .read(selectedRoomIdsProvider.notifier)
          .select(spaceId: kOtherRoomsId, roomId: _a);
      platform.mainHandler!(0, active: false, visible: true);
      platform.activate(1, true);
      await tester.pump();
      c.read(composerFocusProvider.notifier).clear();
      c.read(chatWindowsProvider.notifier).bringBack(1);
      await tester.pump();
      // It is still behind, or in the tray.
      expect(asked(), isNull);
      platform.mainHandler!(0, active: true, visible: true);
      await tester.pump();
      expect(asked(), _b);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('"this room" in a chat window is its own room', (tester) async {
    final platform = _FakePlatform();
    final c = await container(platform);
    await tester.runAsync(
      () => c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo'),
    );
    String? inWindow, inMain;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: Column(
          children: [
            ChatWindowScope(
              viewId: 1,
              child: Consumer(
                builder: (context, ref, _) {
                  inWindow = roomIdHere(context, ref);
                  return const SizedBox();
                },
              ),
            ),
            Consumer(
              builder: (context, ref, _) {
                inMain = roomIdHere(context, ref);
                return const SizedBox();
              },
            ),
          ],
        ),
      ),
    );
    expect(inWindow, _b);
    expect(inMain, _a);
  });

  testWidgets('the main window shows a note where the chat was', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final platform = _FakePlatform();
    final c = await container(platform);
    await tester.runAsync(
      () => c.read(chatWindowsProvider.notifier).open(_a, roomName: 'Alpha'),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: Consumer(
          builder: (context, ref, _) => MaterialApp(
            theme: ref.watch(themeDataProvider),
            home: const Scaffold(body: ChatPanel()),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('chat_in_window_$_a')), findsOneWidget);
    expect(find.text('#Alpha is in its own window'), findsOneWidget);
    expect(find.byKey(const Key('composer_field')), findsNothing);

    await tester.tap(find.byKey(const Key('chat_window_note_show')));
    expect(platform.calls.last, 'show 1');

    await tester.tap(find.byKey(const Key('chat_window_note_back')));
    await tester.pump();
    expect(c.read(chatWindowsProvider), isEmpty);
    expect(find.byKey(const Key('chat_in_window_$_a')), findsNothing);
  });
}
