// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/activity/activity_navigation.dart';
import 'package:hardline/features/chat/composer_focus.dart';
import 'package:hardline/features/chat/composer_target.dart';
import 'package:hardline/features/chat/widgets/message_composer.dart';
import 'package:hardline/features/search/search_card.dart';
import 'package:hardline/features/search/search_index.dart';
import 'package:hardline/features/search/search_indexer.dart';
import 'package:hardline/features/shell/split_view.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/fake_matrix.dart';

const _lobby = '!lobby:example.org';
const _builds = '!builds:example.org';
const _lena = '@lena:example.org';

/// Serves the messages the tests jump to, once [gate] lets it.
class _Client extends FakeMatrixClient {
  final Map<String, MatrixEvent> served = {};
  Future<void> gate = Future.value();
  final Map<String, Future<void>> gates = {};

  @override
  Future<MatrixEvent> getOneRoomEvent(String roomId, String eventId) async {
    await (gates[eventId] ?? gate);
    return served[eventId] ?? (throw Exception('no such event'));
  }
}

void main() {
  sqfliteFfiInit();

  late _Client client;
  late Database db;
  late SearchIndex index;
  late ProviderContainer container;

  MatrixEvent message(String id, {Map<String, Object?> relates = const {}}) =>
      MatrixEvent(
        type: EventTypes.Message,
        content: {
          'msgtype': 'm.text',
          'body': 'The deploy finished',
          if (relates.isNotEmpty) 'm.relates_to': relates,
        },
        senderId: _lena,
        eventId: id,
        roomId: _builds,
        originServerTs: DateTime(2026, 12, 22),
      );

  setUp(() async {
    client = _Client();
    client.addRoom(_lobby, name: 'Lobby');
    client.addRoom(_builds, name: 'windows-builds', members: [_lena]);
    client.member(_builds, _lena, displayName: 'Lena');
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    index = await SearchIndex.open(db);
    await index.add([
      IndexedMessage(
        eventId: r'$hit',
        roomId: _builds,
        senderId: _lena,
        timestamp: DateTime(2026, 12, 22).millisecondsSinceEpoch,
        body: 'The deploy finished',
      ),
      IndexedMessage(
        eventId: r'$second',
        roomId: _builds,
        senderId: _lena,
        timestamp: DateTime(2026, 12, 23).millisecondsSinceEpoch,
        body: 'rollback',
      ),
    ]);
    client.served[r'$hit'] = message(r'$hit');
  });

  tearDown(() => db.close());

  /// The page: the active room's composer, and a thread's beside it.
  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1300, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        clientProvider.overrideWithValue(client),
        searchIndexProvider.overrideWith((ref) async => index),
      ],
    );
    addTearDown(container.dispose);
    openRoomIn(container, _lobby);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                final roomId = ref.watch(activeRoomIdProvider)!;
                return Column(
                  children: [
                    TextButton(
                      onPressed: () => showSearchCard(context, ref),
                      child: const Text('open search'),
                    ),
                    MessageComposer(
                      key: ValueKey(roomId),
                      roomId: roomId,
                      roomName: 'room',
                    ),
                    const MessageComposer(
                      key: Key('thread'),
                      roomId: _builds,
                      roomName: 'room',
                      threadRootId: r'$root',
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> search(WidgetTester tester) async {
    await tester.tap(find.text('open search'));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('search_input')), 'deploy');
    await settle(tester);
    expect(find.byKey(const Key(r'search_result_msg:$hit')), findsOneWidget);
  }

  Future<void> jump(WidgetTester tester) async {
    await search(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.byType(SearchCard), findsNothing);
    expect(container.read(activeRoomIdProvider), _builds);
  }

  bool focused(WidgetTester tester, Key key) => tester
      .widget<EditableText>(
        find.descendant(
          of: find.byKey(key),
          matching: find.byType(EditableText),
        ),
      )
      .focusNode
      .hasPrimaryFocus;

  const room = ValueKey(_builds);

  testWidgets('jumping to a message answers it, caret in the composer', (
    tester,
  ) async {
    await pump(tester);
    await jump(tester);
    final target = container.read(composerTargetsProvider)[_builds];
    expect(target, isA<ReplyTarget>());
    expect(target!.event.eventId, r'$hit');
    expect(focused(tester, room), isTrue);
  });

  testWidgets('so does Jump, with the composer of the preview used before', (
    tester,
  ) async {
    await pump(tester);
    openRoomIn(container, _builds);
    await tester.pump();
    await search(tester);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('search_composer_$_builds')),
        matching: find.byType(EditableText),
      ),
    );
    await settle(tester);
    await tester.tap(find.byKey(const Key('search_preview_jump')));
    await settle(tester);
    expect(find.byType(SearchCard), findsNothing);
    expect(
      container.read(composerTargetsProvider)[_builds]!.event.eventId,
      r'$hit',
    );
    expect(focused(tester, room), isTrue);
  });

  testWidgets('a message in a thread is answered in the thread', (
    tester,
  ) async {
    client.served[r'$hit'] = message(
      r'$hit',
      relates: {'rel_type': 'm.thread', 'event_id': r'$root'},
    );
    await pump(tester);
    await jump(tester);
    final targets = container.read(composerTargetsProvider);
    expect(targets.keys, [composerScopeKey(_builds, threadRootId: r'$root')]);
    expect(focused(tester, const Key('thread')), isTrue);
  });

  testWidgets('replaces an earlier reply but keeps an edit', (tester) async {
    await pump(tester);
    final other = Event.fromMatrixEvent(
      message(r'$other'),
      client.getRoomById(_builds)!,
    );
    final targets = container.read(composerTargetsProvider.notifier);
    targets.replyTo(other);
    await jump(tester);
    expect(
      container.read(composerTargetsProvider)[_builds]!.event.eventId,
      r'$hit',
    );

    targets.edit(other, text: 'half edited');
    await tester.pump();
    await jump(tester);
    expect(container.read(composerTargetsProvider)[_builds], isA<EditTarget>());
    expect(focused(tester, room), isTrue);
  });

  testWidgets('a message that cannot be fetched still gets the caret', (
    tester,
  ) async {
    client.served.clear();
    await pump(tester);
    await jump(tester);
    expect(container.read(composerTargetsProvider), isEmpty);
    expect(focused(tester, room), isTrue);
  });

  testWidgets('of two quick jumps the second one counts', (tester) async {
    client.served[r'$second'] = message(r'$second');
    final first = Completer<void>();
    final second = Completer<void>();
    client.gates[r'$hit'] = first.future;
    client.gates[r'$second'] = second.future;
    await pump(tester);
    await jump(tester);
    await tester.tap(find.text('open search'));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('search_input')), 'rollback');
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    first.complete();
    await settle(tester);
    expect(container.read(composerTargetsProvider), isEmpty);
    second.complete();
    await settle(tester);
    expect(
      container.read(composerTargetsProvider)[_builds]!.event.eventId,
      r'$second',
    );
    expect(focused(tester, room), isTrue);
  });

  testWidgets('leaves the caret with whoever types elsewhere by then', (
    tester,
  ) async {
    final gate = Completer<void>();
    client.gate = gate.future;
    await pump(tester);
    await jump(tester);
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('thread')),
        matching: find.byType(EditableText),
      ),
    );
    await tester.pump();
    gate.complete();
    await settle(tester);
    expect(container.read(composerTargetsProvider), isEmpty);
    expect(focused(tester, const Key('thread')), isTrue);
  });

  testWidgets('leaves a search opened again in the meantime alone', (
    tester,
  ) async {
    final gate = Completer<void>();
    client.gate = gate.future;
    await pump(tester);
    await jump(tester);
    await search(tester);
    gate.complete();
    await settle(tester);
    expect(container.read(composerTargetsProvider), isEmpty);
    expect(focused(tester, const Key('search_input')), isTrue);
  });

  testWidgets('a request nobody took is gone when the next search opens', (
    tester,
  ) async {
    await pump(tester);
    openRoomIn(container, _builds);
    await tester.pump();
    // As left behind by a jump into a room whose chat a call covers.
    container
        .read(composerFocusProvider.notifier)
        .request(ComposerFocusRequest('elsewhere'));
    await search(tester);
    expect(container.read(composerFocusProvider), isNull);
    expect(focused(tester, const Key('search_input')), isTrue);
  });

  testWidgets('no reply once the room has been left', (tester) async {
    final gate = Completer<void>();
    client.gate = gate.future;
    await pump(tester);
    await jump(tester);
    openRoomIn(container, _lobby);
    await tester.pump();
    gate.complete();
    await settle(tester);
    expect(container.read(composerTargetsProvider), isEmpty);
    expect(focused(tester, const ValueKey(_lobby)), isFalse);
  });
}
