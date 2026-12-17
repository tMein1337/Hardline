// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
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

  var _nextView = 1;
  final calls = <String>[];
  void Function(int viewId)? closeHandler;
  void Function(int viewId, bool active)? activeHandler;

  @override
  set onCloseRequested(void Function(int viewId)? handler) =>
      closeHandler = handler;

  @override
  set onActiveChanged(void Function(int viewId, bool active)? handler) =>
      activeHandler = handler;

  @override
  Future<int?> open({required String title, required Size size}) async {
    calls.add('open $title');
    if (refuse) return null;
    return _nextView++;
  }

  @override
  Future<void> show(int viewId) async => calls.add('show $viewId');

  @override
  Future<void> setTitle(int viewId, String title) async =>
      calls.add('title $viewId $title');

  @override
  Future<void> close(int viewId) async => calls.add('close $viewId');
}

void main() {
  late FakeMatrixClient client;
  late List<VoidCallback> frames;

  setUp(() {
    client = FakeMatrixClient();
    client.addRoom(_a, name: 'Alpha');
    client.addRoom(_b, name: 'Bravo');
    client.addRoom(_c, name: 'Charlie');
    frames = [];
  });

  /// Runs what was waiting for the next frame.
  void frame() {
    final pending = [...frames];
    frames.clear();
    for (final action in pending) {
      action();
    }
  }

  Future<ProviderContainer> container(
    _FakePlatform platform, {
    bool viewArrives = true,
    bool listen = true,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        clientProvider.overrideWithValue(client),
        chatWindowPlatformProvider.overrideWithValue(platform),
        chatWindowViewLookupProvider.overrideWithValue(
          (_) async => viewArrives,
        ),
        chatWindowAfterFrameProvider.overrideWithValue(frames.add),
        mainWindowTitleProvider.overrideWithValue('Hardline'),
      ],
    );
    addTearDown(c.dispose);
    // Watched in the app, by the chat windows' views: Riverpod pauses a
    // provider nobody listens to, its own listeners included.
    if (listen) c.listen(chatWindowsProvider, (_, _) {});
    c.read(selectedSpaceIdProvider.notifier).select(kOtherRoomsId);
    c
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: kOtherRoomsId, roomId: _a);
    return c;
  }

  test('opens a room in a window, which counts as on screen', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    final windows = c.read(chatWindowsProvider.notifier);

    expect(await windows.open(_b, roomName: 'Bravo'), isTrue);
    expect(platform.calls, ['open Bravo - Hardline']);
    expect(c.read(chatWindowsProvider), [
      const ChatWindowEntry(viewId: 1, roomId: _b, active: true),
    ]);
    expect(c.read(roomsInFrontProvider), {_b});
    expect(c.read(visibleRoomIdsProvider), {_a});
  });

  test('a window behind others does not count as being read', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');

    platform.activeHandler!(1, false);
    expect(c.read(roomsInFrontProvider), {_a});
    platform.activeHandler!(1, true);
    expect(c.read(roomsInFrontProvider), {_b});
  });

  test('the room the main window shows moves into its window', () async {
    final platform = _FakePlatform();
    final c = await container(platform);

    await c.read(chatWindowsProvider.notifier).open(_a, roomName: 'Alpha');
    expect(c.read(selectedRoomIdProvider), isNull);
  });

  test(
    'with two chats beside, the second takes the first one\'s place',
    () async {
      final platform = _FakePlatform();
      final c = await container(platform);
      c.read(splitViewProvider.notifier).openBeside(_b);

      await c.read(chatWindowsProvider.notifier).open(_a, roomName: 'Alpha');
      expect(c.read(selectedRoomIdProvider), _b);
      expect(c.read(splitViewProvider).isOpen, isFalse);
    },
  );

  test('picking a room that has a window brings the window forward', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');

    c
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: kOtherRoomsId, roomId: _b);
    await c.pump();
    await Future<void>.delayed(Duration.zero);
    expect(platform.calls.last, 'show 1');
    expect(c.read(selectedRoomIdProvider), _a);

    c.read(splitViewProvider.notifier).openBeside(_b);
    await c.pump();
    expect(platform.calls.last, 'show 1');
    expect(c.read(splitViewProvider).isOpen, isFalse);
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

  test('the room moves out of the second pane into its window', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    c.read(splitViewProvider.notifier).openBeside(_b);

    await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');
    expect(c.read(splitViewProvider).isOpen, isFalse);
    expect(c.read(visibleRoomIdsProvider), {_a});
  });

  test(
    'closing takes the view out first, then the window, after a frame',
    () async {
      final platform = _FakePlatform();
      final c = await container(platform);
      final windows = c.read(chatWindowsProvider.notifier);
      await windows.open(_b, roomName: 'Bravo');
      await windows.open(_c, roomName: 'Charlie');

      // The person closes Bravo's window with its close button.
      platform.closeHandler!(1);
      expect(c.read(chatWindowsProvider), [
        const ChatWindowEntry(viewId: 2, roomId: _c, active: true),
      ]);
      expect(platform.calls, isNot(contains('close 1')));
      frame();
      expect(platform.calls.last, 'close 1');
    },
  );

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

  test('another account closes every window', () async {
    final platform = _FakePlatform();
    final c = await container(platform);
    await c.read(chatWindowsProvider.notifier).open(_b, roomName: 'Bravo');

    c.updateOverrides([
      prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
      clientProvider.overrideWithValue(FakeMatrixClient()),
      chatWindowPlatformProvider.overrideWithValue(platform),
      chatWindowViewLookupProvider.overrideWithValue((_) async => true),
      chatWindowAfterFrameProvider.overrideWithValue(frames.add),
      mainWindowTitleProvider.overrideWithValue('Hardline'),
    ]);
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
      final c = await container(platform, listen: false);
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
      expect(platform.calls, contains('show 1'));
    });

    testWidgets('Ctrl+W closes it', (tester) async {
      final platform = _FakePlatform();
      final c = await pumpWindow(tester, platform);
      await tester.tap(find.byKey(const Key('chat_window_$_b')));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(c.read(chatWindowsProvider), isEmpty);
      frame();
      expect(platform.calls.last, 'close 1');
    });

    testWidgets('the "…" menu offers no window inside a window', (
      tester,
    ) async {
      final platform = _FakePlatform();
      await pumpWindow(tester, platform);
      await tester.tap(find.byKey(const Key('chat_header_more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chat_more_jump_date')), findsOneWidget);
      expect(find.byKey(const Key('chat_more_open_window')), findsNothing);
    });
  });
}
