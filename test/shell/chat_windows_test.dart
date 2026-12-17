// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/core/storage/account_values.dart';
import 'package:hardline/features/accounts/account_actions.dart';
import 'package:hardline/features/chat/chat_panel.dart';
import 'package:hardline/theme/theme_controller.dart';
import 'package:hardline/features/shell/chat_window_scope.dart';
import 'package:hardline/features/shell/chat_window_views.dart';
import 'package:hardline/features/shell/chat_windows.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/shell/split_view.dart';
import 'package:hardline/features/spaces/space_summary.dart';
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
  Future<void> close(int viewId) async => calls.add('close $viewId');
}

void main() {
  late FakeMatrixClient client;
  late List<VoidCallback> frames;
  late MemoryAccountValues values;

  setUp(() {
    client = FakeMatrixClient();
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
    expect(platform.calls, ['open Bravo - Hardline']);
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
      expect(platform.calls, ['open Bravo - Hardline', 'show 1']);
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

  test('the chat comes back into the pane that has the focus', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    final windows = c.read(chatWindowsProvider.notifier);
    c.read(splitViewProvider.notifier).openBeside(_c);
    await windows.open(_b, roomName: 'Bravo');

    windows.bringBack(1);
    expect(c.read(splitViewProvider).roomId, _b);
    expect(c.read(selectedRoomIdProvider), _a);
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
    expect(platform.calls, ['open Bravo - Hardline', 'close 1']);
    expect(c.read(splitViewProvider).roomId, _b);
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

  test('the title follows the room name', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    final windows = c.read(chatWindowsProvider.notifier);
    await windows.open(_b, roomName: 'Bravo');

    windows.retitle(1, 'Bravo (renamed)');
    expect(platform.calls.last, 'title 1 Bravo (renamed) - Hardline');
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
      expect(platform.calls, contains('show 1'));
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

      await tester.tap(find.byKey(const Key('chat_window_back')));
      await tester.pump();
      expect(c.read(chatWindowsProvider), isEmpty);
      expect(c.read(selectedRoomIdProvider), _b);
    });
  });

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
    expect(find.byKey(const Key('composer_field')), findsNothing);

    await tester.tap(find.byKey(const Key('chat_window_note_show')));
    expect(platform.calls.last, 'show 1');

    await tester.tap(find.byKey(const Key('chat_window_note_back')));
    await tester.pump();
    expect(c.read(chatWindowsProvider), isEmpty);
    expect(find.byKey(const Key('chat_in_window_$_a')), findsNothing);
  });
}
