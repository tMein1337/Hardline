// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/activity/activity_navigation.dart';
import 'package:hardline/features/chat/chat_prefs.dart';
import 'package:hardline/features/chat/composer_focus.dart';
import 'package:hardline/features/chat/composer_target.dart';
import 'package:hardline/features/chat/highlight_provider.dart';
import 'package:hardline/features/chat/jump_answer.dart';
import 'package:hardline/features/chat/message_drafts.dart';
import 'package:hardline/features/chat/threads/open_thread.dart';
import 'package:hardline/features/chat/threads/threads_tab.dart';
import 'package:hardline/features/chat/widgets/message_composer.dart';
import 'package:hardline/features/search/search_card.dart';
import 'package:hardline/features/search/search_index.dart';
import 'package:hardline/features/search/search_indexer.dart';
import 'package:hardline/features/shell/app_shortcuts.dart';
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

/// Serves the messages the tests search for.
class _Client extends FakeMatrixClient {
  final Map<String, MatrixEvent> served = {};
  Completer<void>? gate;

  @override
  Future<MatrixEvent> getOneRoomEvent(String roomId, String eventId) async {
    await gate?.future;
    return served[eventId] ?? (throw Exception('no such event'));
  }
}

void main() {
  sqfliteFfiInit();

  late _Client client;
  late Database db;
  late SearchIndex index;
  late ProviderContainer container;

  MatrixEvent message(String id) => MatrixEvent(
    type: EventTypes.Message,
    content: {'msgtype': 'm.text', 'body': 'The deploy finished'},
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
    ]);
    client.served[r'$hit'] = message(r'$hit');
  });

  tearDown(() => db.close());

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
                return Column(
                  children: [
                    const MessageComposer(
                      key: Key('page_composer'),
                      roomId: _builds,
                      roomName: 'windows-builds',
                    ),
                    TextButton(
                      onPressed: () => showSearchCard(context, ref),
                      child: const Text('open search'),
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

  testWidgets('a jump asks for the message to be answered', (tester) async {
    await pump(tester);
    await jump(tester);
    final request = container.read(highlightedEventProvider)!;
    expect(request.eventId, r'$hit');
    expect(request.answer, isTrue);
  });

  testWidgets('the preview answers its hit, not one jumped to before', (
    tester,
  ) async {
    await pump(tester);
    final other = Event.fromMatrixEvent(
      message(r'$other'),
      client.getRoomById(_builds)!,
    );
    final targets = container.read(composerTargetsProvider.notifier);
    Future<String> answered() async {
      await search(tester);
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('search_composer_$_builds')),
          matching: find.byType(EditableText),
        ),
      );
      await settle(tester);
      return container.read(composerTargetsProvider)[_builds]!.event.eventId;
    }

    targets.replyTo(other, automatic: true);
    expect(await answered(), r'$hit');
    await tester.tap(find.byKey(const Key('search_close')));
    await settle(tester);

    // Something half-written there still answers what it was written for.
    targets.replyTo(other, automatic: true);
    container.read(messageDraftsProvider.notifier).set(_builds, 'half');
    expect(await answered(), r'$other');
  });

  final preview = find.descendant(
    of: find.byKey(const ValueKey('search_composer_$_builds')),
    matching: find.byType(EditableText),
  );

  testWidgets('an answer taken back in the preview stays so', (tester) async {
    await pump(tester);
    await search(tester);
    await tester.tap(preview);
    await settle(tester);
    Object? target() => container.read(composerTargetsProvider)[_builds];
    // As a file dialog does.
    Future<void> focusAgain() async {
      FocusManager.instance.primaryFocus!.unfocus();
      await settle(tester);
      tester.widget<EditableText>(preview).focusNode.requestFocus();
      await settle(tester);
    }

    expect(target(), isNotNull);
    // Sent, the next one answers it as well.
    container.read(composerTargetsProvider.notifier).clear(_builds);
    await focusAgain();
    expect(target(), isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(target(), isNull);
    await focusAgain();
    expect(target(), isNull);
  });

  testWidgets('typing in the preview before the hit is fetched answers it', (
    tester,
  ) async {
    client.gate = Completer();
    await pump(tester);
    await search(tester);
    await tester.tap(preview);
    await settle(tester);
    await tester.enterText(preview, 'ok');
    client.gate!.complete();
    await settle(tester);
    expect(
      container.read(composerTargetsProvider)[_builds]?.event.eventId,
      r'$hit',
    );
  });

  testWidgets('the preview sees unsent text also without drafts', (
    tester,
  ) async {
    await pump(tester);
    await container.read(chatPrefsProvider.notifier).setKeepDrafts(false);
    container
        .read(composerTargetsProvider.notifier)
        .replyTo(
          Event.fromMatrixEvent(
            message(r'$other'),
            client.getRoomById(_builds)!,
          ),
          automatic: true,
        );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('page_composer')),
        matching: find.byType(EditableText),
      ),
      'half',
    );
    await search(tester);
    await tester.tap(preview);
    await settle(tester);
    expect(
      container.read(composerTargetsProvider)[_builds]?.event.eventId,
      r'$other',
    );
  });

  testWidgets('the preview leaves a reply somebody chose', (tester) async {
    await pump(tester);
    container
        .read(composerTargetsProvider.notifier)
        .replyTo(
          Event.fromMatrixEvent(
            message(r'$other'),
            client.getRoomById(_builds)!,
          ),
        );
    await search(tester);
    await tester.tap(preview);
    await settle(tester);
    expect(
      container.read(composerTargetsProvider)[_builds]?.event.eventId,
      r'$other',
    );
  });

  testWidgets('a composer opened to type in takes the focus from another', (
    tester,
  ) async {
    await pump(tester);
    final page = find.descendant(
      of: find.byKey(const Key('page_composer')),
      matching: find.byType(EditableText),
    );
    await tester.tap(page);
    await tester.pump();
    final shown = ValueNotifier(false);
    addTearDown(shown.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: Column(
              children: [
                const MessageComposer(
                  key: Key('page_composer'),
                  roomId: _builds,
                  roomName: 'room',
                ),
                ValueListenableBuilder(
                  valueListenable: shown,
                  builder: (_, on, _) => on
                      ? const MessageComposer(
                          key: Key('thread_composer'),
                          roomId: _builds,
                          roomName: 'room',
                          threadRootId: r'$root',
                          autofocus: true,
                        )
                      : const SizedBox(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(page);
    await tester.pump();
    shown.value = true;
    await tester.pump();
    await tester.pump();
    final thread = find.descendant(
      of: find.byKey(const Key('thread_composer')),
      matching: find.byType(EditableText),
    );
    expect(
      tester.widget<EditableText>(thread).focusNode.hasPrimaryFocus,
      isTrue,
    );
  });

  for (final typing in [false, true]) {
    testWidgets('a composer that comes late takes the caret'
        '${typing ? ', but not from somebody typing' : ''}', (tester) async {
      await pump(tester);
      openRoomIn(container, _builds);
      final shown = ValueNotifier(false);
      addTearDown(shown.dispose);
      late WidgetRef ref;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: Scaffold(
              body: Column(
                children: [
                  Consumer(
                    builder: (_, r, _) {
                      ref = r;
                      return const TextField(key: Key('elsewhere'));
                    },
                  ),
                  ValueListenableBuilder(
                    valueListenable: shown,
                    builder: (_, on, _) => on
                        ? const MessageComposer(
                            roomId: _builds,
                            roomName: 'room',
                            focusOnOpen: true,
                          )
                        : const SizedBox(),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final watch = TypingWatch(ref);
      container
          .read(composerFocusProvider.notifier)
          .request(_builds, unless: () => watch.movedOn);
      await tester.pump();
      if (typing) {
        await tester.enterText(find.byKey(const Key('elsewhere')), 'filter');
      }
      shown.value = true;
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byType(MessageComposer),
        matching: find.byType(EditableText),
      );
      expect(
        tester.widget<EditableText>(field).focusNode.hasPrimaryFocus,
        !typing,
      );
    });
  }

  testWidgets('a jump out of the preview is not undone by its fetch', (
    tester,
  ) async {
    client.gate = Completer();
    await pump(tester);
    container
        .read(composerTargetsProvider.notifier)
        .replyTo(
          Event.fromMatrixEvent(
            message(r'$other'),
            client.getRoomById(_builds)!,
          ),
          automatic: true,
        );
    await search(tester);
    await tester.tap(preview);
    await settle(tester);
    await tester.tap(find.byKey(const Key('search_preview_jump')));
    await settle(tester);
    client.gate!.complete();
    await settle(tester);
    expect(container.read(composerTargetsProvider), isEmpty);
    expect(container.read(highlightedEventProvider)!.answer, isTrue);
  });

  testWidgets('a thread opened to type in takes the caret only once', (
    tester,
  ) async {
    await pump(tester);
    container
        .read(openThreadsProvider.notifier)
        .open(_builds, r'$root', focus: true);
    Future<bool> shownWithCaret() async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            key: UniqueKey(),
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: const Scaffold(body: ThreadsTab(roomId: _builds)),
          ),
        ),
      );
      await settle(tester);
      return tester
          .widget<EditableText>(find.byType(EditableText))
          .focusNode
          .hasPrimaryFocus;
    }

    expect(await shownWithCaret(), isTrue);
    expect(await shownWithCaret(), isFalse);
  });

  testWidgets('text left without a reply answers the hit it is seen under', (
    tester,
  ) async {
    await pump(tester);
    container.read(messageDraftsProvider.notifier).set(_builds, 'ok');
    await search(tester);
    await tester.tap(preview);
    await settle(tester);
    expect(
      container.read(composerTargetsProvider)[_builds]?.event.eventId,
      r'$hit',
    );
  });

  testWidgets('text typed before a jump to the hit still answers it', (
    tester,
  ) async {
    client.gate = Completer();
    await pump(tester);
    await search(tester);
    await tester.tap(preview);
    await settle(tester);
    await tester.enterText(preview, 'ok');
    await tester.tap(find.byKey(const Key('search_preview_jump')));
    await settle(tester);
    client.gate!.complete();
    await settle(tester);
    expect(
      container.read(composerTargetsProvider)[_builds]?.event.eventId,
      r'$hit',
    );
  });

  testWidgets('what is sent after a jump is not answered again', (
    tester,
  ) async {
    client.gate = Completer();
    await pump(tester);
    await search(tester);
    await tester.tap(preview);
    await settle(tester);
    await tester.tap(find.byKey(const Key('search_preview_jump')));
    await settle(tester);
    final page = find.descendant(
      of: find.byKey(const Key('page_composer')),
      matching: find.byType(EditableText),
    );
    await tester.enterText(page, 'sent');
    await tester.enterText(page, '');
    client.gate!.complete();
    await settle(tester);
    expect(container.read(composerTargetsProvider), isEmpty);
  });

  testWidgets('a suggested reply ends with leaving the room', (tester) async {
    await pump(tester);
    openRoomIn(container, _builds);
    container.read(openThreadsProvider.notifier).open(_builds, r'$root');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: const AppShortcuts(child: SizedBox()),
        ),
      ),
    );
    await tester.pump();
    final targets = container.read(composerTargetsProvider.notifier);
    final event = Event.fromMatrixEvent(
      message(r'$other'),
      client.getRoomById(_builds)!,
    );
    final thread = composerScopeKey(_builds, threadRootId: r'$root');
    targets.replyTo(event, automatic: true);
    targets.replyTo(event, scope: thread, automatic: true);
    await tester.pump();
    expect(container.read(composerTargetsProvider), hasLength(2));
    openRoomIn(container, _lobby);
    await tester.pump();
    expect(container.read(composerTargetsProvider), isEmpty);

    openRoomIn(container, _builds);
    await tester.pump();
    targets.replyTo(event);
    openRoomIn(container, _lobby);
    await tester.pump();
    expect(container.read(composerTargetsProvider), hasLength(1));
  });
}
