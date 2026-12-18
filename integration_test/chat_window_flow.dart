// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/shell/chat_window_views.dart';
import 'package:hardline/features/shell/chat_windows.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/fake_matrix.dart';
import 'support/fakes.dart';
import 'support/win32.dart';

// A chat in a window of its own (lib/features/shell/chat_windows.dart).
//
// The first test checks what the feature stands on: that the runner can give
// this engine a second native window, that the engine tells the isolate about
// its view, and that closing takes both away again. The second drives the
// feature through it: the chat drawn in that window, typed into there, and
// sent by the one client the main window has. Against a `FakeMatrixClient`.

const _room = '!lobby:example.org';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  requireOwnDesktop();

  final theme = buildThemeData(AppPalettes.dark, AppMetrics.standard);

  testWidgets('the runner gives the engine a second window and takes it back', (
    tester,
  ) async {
    expect(chatWindows, isEmpty, reason: 'left over from an earlier test');
    final platform = MethodChannelChatWindows();
    addTearDown(() => platform.onCloseRequested = null);

    final viewId = await platform.open(
      title: 'Hardline chat window test',
      size: const Size(480, 360),
    );
    expect(viewId, isNotNull, reason: 'the runner could not make the window');
    final id = viewId!;
    expect(id, isNot(PlatformDispatcher.instance.implicitView!.viewId));

    await pumpUntil(
      tester,
      () => PlatformDispatcher.instance.view(id: id) != null,
      reason: 'the engine to tell this isolate about the new view',
    );
    expect(chatWindows, hasLength(1));
    final window = chatWindows.single;
    expect(window.title, 'Hardline chat window test');
    // Made hidden, so it never opens empty.
    expect(window.isVisible, isFalse);

    await platform.show(id);
    await pumpUntil(
      tester,
      () => window.isVisible,
      reason: 'the window to show',
    );

    await platform.setTitle(id, 'Renamed');
    expect(window.title, 'Renamed');

    // Where it is, to open there next time; and kept on top on request.
    final frame = await platform.frameOf(id);
    expect(frame, isNotNull);
    expect(frame!.width, greaterThan(0));
    expect(frame.height, greaterThan(0));
    await platform.setAlwaysOnTop(id, true);
    await platform.setAlwaysOnTop(id, false);

    await platform.close(id);
    await pumpUntil(
      tester,
      () =>
          chatWindows.isEmpty &&
          PlatformDispatcher.instance.view(id: id) == null,
      reason: 'the window and its view to be gone',
    );
  });

  testWidgets('a chat in its own window is drawn, typed into and closed', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final client = FakeMatrixClient();
    client.addRoom(_room, name: 'Lobby');
    final container = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        clientProvider.overrideWithValue(client),
        mainWindowTitleProvider.overrideWithValue('Hardline'),
      ],
    );
    addTearDown(container.dispose);

    // The main window's tree with the chat windows anchored beside it, as in
    // lib/app.dart.
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: ViewAnchor(
          view: const ChatWindowViews(),
          child: MaterialApp(
            theme: theme,
            home: const Scaffold(body: Center(child: Text('main window'))),
          ),
        ),
      ),
    );

    final opened = container
        .read(chatWindowsProvider.notifier)
        .open(_room, roomName: 'Lobby');
    await pumpUntil(
      tester,
      () => container.read(chatWindowsProvider).isNotEmpty,
      reason: 'the chat window to open',
    );
    expect(await opened, isTrue);
    final entry = container.read(chatWindowsProvider).single;

    final chat = find.byKey(const Key('chat_window_$_room'));
    await pumpUntil(
      tester,
      () => chat.evaluate().isNotEmpty,
      reason: 'the chat to be drawn',
    );
    // Drawn into the new view, not the main window's.
    expect(tester.viewOf(chat).viewId, entry.viewId);
    expect(tester.viewOf(find.text('main window')).viewId, isNot(entry.viewId));

    await pumpUntil(
      tester,
      () => chatWindows.length == 1 && chatWindows.single.isVisible,
      reason: 'the window to show once drawn',
    );
    final window = chatWindows.single;
    expect(window.title, '#Lobby - Hardline');

    // Typed into there, and sent by the one client both windows share.
    final field = find.descendant(
      of: chat,
      matching: find.byKey(const Key('composer_field')),
    );
    await tester.tap(field);
    await tester.pump();
    await tester.enterText(field, 'from the other window');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await pumpUntil(
      tester,
      () => client.sentMessages.any((m) => m.roomId == _room),
      reason: 'the message to be sent',
    );
    expect(client.sentMessages.last.content['body'], 'from the other window');

    // Its close button: the view leaves the tree first, then the window goes.
    window.requestClose();
    await pumpUntil(
      tester,
      () =>
          container.read(chatWindowsProvider).isEmpty &&
          chatWindows.isEmpty &&
          PlatformDispatcher.instance.view(id: entry.viewId) == null,
      reason: 'the window, its view and its entry to be gone',
    );
    expect(chat, findsNothing);
    expect(find.text('main window'), findsOneWidget);
  });
}
