// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/composer_target.dart';
import 'package:hardline/features/chat/widgets/message_composer.dart';
import 'package:hardline/features/chat/widgets/suggestion_card.dart';
import 'package:hardline/features/search/search_card.dart';
import 'package:hardline/features/search/search_index.dart';
import 'package:hardline/features/search/search_indexer.dart';
import 'package:hardline/features/search/search_query.dart';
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

void main() {
  sqfliteFfiInit();

  late FakeMatrixClient client;
  late Database db;
  late SearchIndex index;
  late List<SearchAction> actions;

  setUp(() async {
    client = FakeMatrixClient();
    client.addRoom(_lobby, name: 'Lobby', members: [_lena]);
    client.member(_lobby, _lena, displayName: 'Lena');
    client.addRoom(_builds, name: 'windows-builds');
    actions = [];
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    index = await SearchIndex.open(db);
    final now = DateTime.now().millisecondsSinceEpoch;
    await index.add([
      IndexedMessage(
        eventId: r'$1',
        roomId: _builds,
        senderId: _lena,
        timestamp: now - 2000,
        body: 'Can somebody try the new build?',
      ),
      IndexedMessage(
        eventId: r'$2',
        roomId: _builds,
        senderId: _lena,
        timestamp: now - 1000,
        body: 'The deploy finished',
      ),
      IndexedMessage(
        eventId: r'$3',
        roomId: _lobby,
        senderId: _lena,
        timestamp: now,
        body: 'deploy party tonight',
        kind: IndexedKind.image,
      ),
    ]);
  });

  tearDown(() => db.close());

  Future<void> pump(
    WidgetTester tester, {
    SearchScope scope = SearchScope.everywhere,
    Size size = const Size(1300, 900),
    Map<String, Object> prefs = const {},
    IndexerState? indexer,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(prefs);
    final stored = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(stored),
          clientProvider.overrideWithValue(client),
          searchIndexProvider.overrideWith((ref) async => index),
          if (indexer != null)
            searchIndexerProvider.overrideWith(() => _FixedIndexer(indexer)),
        ],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: SearchCard(
              initialScope: scope,
              roomId: _builds,
              onAction: actions.add,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const Key('search_input')), text);
    // Debounce, the index, and the server that is not there.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }

  testWidgets('rooms and people by name, Enter opens the first', (
    tester,
  ) async {
    await pump(tester);
    await type(tester, 'lob');
    expect(find.byKey(const Key('search_result_room:$_lobby')), findsOneWidget);

    await type(tester, 'len');
    expect(
      find.byKey(const Key('search_result_person:$_lena')),
      findsOneWidget,
    );

    await type(tester, 'lob');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(actions.single, isA<OpenRoomAction>());
    expect((actions.single as OpenRoomAction).roomId, _lobby);
  });

  testWidgets('Ctrl+Enter opens the room beside the chat', (tester) async {
    await pump(tester);
    await type(tester, 'lob');
    expect(find.textContaining('beside'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(actions.single, isA<OpenBesideAction>());
    expect((actions.single as OpenBesideAction).roomId, _lobby);
  });

  testWidgets('messages from the index, narrowed by scope', (tester) async {
    await pump(tester);
    await type(tester, 'deploy');
    expect(find.byKey(const Key(r'search_result_msg:$2')), findsOneWidget);
    expect(find.byKey(const Key(r'search_result_msg:$3')), findsOneWidget);
    // Rooms and people only show without a scope that rules them out.
    expect(find.text('ROOMS'), findsNothing);

    // Tab moves to "This room", which is windows-builds.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(find.byKey(const Key(r'search_result_msg:$2')), findsOneWidget);
    expect(find.byKey(const Key(r'search_result_msg:$3')), findsNothing);
  });

  testWidgets('a finished filter becomes a chip, Backspace takes it back', (
    tester,
  ) async {
    await pump(tester);
    await type(tester, 'has:image ');
    expect(find.byKey(const Key('search_filter_has:')), findsOneWidget);
    expect(find.byKey(const Key(r'search_result_msg:$3')), findsOneWidget);
    expect(find.byKey(const Key(r'search_result_msg:$2')), findsNothing);

    await type(tester, '');
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(find.byKey(const Key('search_filter_has:')), findsNothing);
  });

  testWidgets('the Images pill adds and removes the has:image filter', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('search_filter_has_image')));
    await tester.pump();
    expect(find.byKey(const Key('search_filter_has:')), findsOneWidget);
    await tester.tap(find.byKey(const Key('search_filter_has_image')));
    await tester.pump();
    expect(find.byKey(const Key('search_filter_has:')), findsNothing);
  });

  testWidgets('nothing found says so', (tester) async {
    await pump(tester);
    await type(tester, 'zzzz');
    expect(find.byKey(const Key('search_empty')), findsOneWidget);
  });

  testWidgets('narrow windows drop the preview', (tester) async {
    await pump(tester, size: const Size(700, 700));
    await type(tester, 'lob');
    expect(find.byKey(const Key('search_result_room:$_lobby')), findsOneWidget);
    expect(find.text('Open ↵'), findsNothing);
  });

  for (final (height, lines) in [(600.0, 0), (780.0, 9), (1080.0, 9)]) {
    testWidgets('the emoji list fits above the composer at $height', (
      tester,
    ) async {
      await pump(
        tester,
        size: Size(1300, height),
        prefs: {'chat_prefs_v1': '{"showFormattingBar":true}'},
      );
      await type(tester, 'deploy finished');
      final room = client.getRoomById(_builds)!;
      ProviderScope.containerOf(tester.element(find.byType(SearchCard)))
          .read(composerTargetsProvider.notifier)
          .replyTo(
            Event(
              type: EventTypes.Message,
              content: {'msgtype': 'm.text', 'body': 'The deploy finished'},
              senderId: _lena,
              eventId: r'$2',
              room: room,
              originServerTs: DateTime(2026),
            ),
          );
      await tester.pump();
      final field = find.descendant(
        of: find.byType(MessageComposer),
        matching: find.byType(EditableText),
      );
      await tester.showKeyboard(field);
      tester.testTextInput.enterText('${'line\n' * lines}:sm');
      await tester.pump();
      await tester.pump();

      // An overflow fails the test by itself.
      expect(find.byType(SuggestionCard), findsOneWidget);
      expect(
        tester.getRect(find.byType(SuggestionCard)).top,
        greaterThan(
          tester.getRect(find.byKey(const Key('search_preview_jump'))).bottom,
        ),
      );

      // Walking through it keeps the chosen row in view.
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.pump();
        final card = tester.getRect(find.byType(SuggestionCard));
        final row = tester.getRect(
          find.descendant(
            of: find.byType(SuggestionCard),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.selected == true,
            ),
          ),
        );
        expect(row.center.dy, inInclusiveRange(card.top, card.bottom));
      }
    });
  }

  testWidgets('the room preview offers Open', (tester) async {
    await pump(tester);
    await type(tester, 'lob');
    expect(find.text('Open ↵'), findsOneWidget);
    await tester.tap(find.text('Open ↵'));
    await tester.pump();
    expect(actions.single, isA<OpenRoomAction>());
  });

  testWidgets('the footer says how much is indexed', (tester) async {
    await pump(tester);
    // The fake client has no store of ours, so there is no index behind
    // the indexer: the note says what is searched instead.
    expect(
      tester.widget<Text>(find.byKey(const Key('search_index_note'))).data,
      'Unencrypted rooms are searched on the server',
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SearchCard)),
    );
    expect(container.read(searchIndexerProvider).available, isFalse);
  });

  for (final size in const [Size(1300, 900), Size(500, 700)]) {
    testWidgets('the footer note is never cut off at ${size.width}', (
      tester,
    ) async {
      await pump(
        tester,
        size: size,
        indexer: const IndexerState(available: true, enabled: true, rooms: 12),
      );
      final note = find.byKey(const Key('search_index_note'));
      expect(
        tester.widget<Text>(note).data,
        'Encrypted rooms searched on this computer · 12 rooms indexed',
      );
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: note, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      final card = tester.getRect(find.byKey(const Key('search_card')));
      final rect = tester.getRect(note);
      expect(rect.left, greaterThanOrEqualTo(card.left));
      expect(rect.right, lessThanOrEqualTo(card.right));
      expect(rect.bottom, lessThanOrEqualTo(card.bottom));
      expect(tester.takeException(), isNull);
    });
  }
}

class _FixedIndexer extends SearchIndexer {
  _FixedIndexer(this._state);

  final IndexerState _state;

  @override
  IndexerState build() => _state;
}
