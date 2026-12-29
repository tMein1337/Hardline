// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/hotkeys/hotkey.dart';
import 'package:hardline/features/search/media_tab.dart';
import 'package:hardline/features/search/search_index.dart';
import 'package:hardline/features/search/search_indexer.dart';
import 'package:hardline/features/search/search_prefs.dart';
import 'package:hardline/features/settings/panes/search_settings.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/fake_matrix.dart';

const _room = '!room:example.org';

void main() {
  sqfliteFfiInit();

  group('indexedBody', () {
    test('keeps the file name beside a caption', () {
      Map<String, Object?> content(String msgtype, String body) => {
        'msgtype': msgtype,
        'body': body,
        'filename': 'bill.pdf',
      };
      expect(indexedBody(content('m.file', 'see this')), 'bill.pdf\nsee this');
      expect(indexedBody(content('m.image', 'see this')), 'see this\nbill.pdf');
      expect(indexedBody(content('m.file', 'bill.pdf')), 'bill.pdf');
    });

    test('leaves voice messages alone', () {
      expect(
        indexedBody({
          'msgtype': 'm.audio',
          'body': 'Voice message',
          'filename': 'Voice message.ogg',
          'org.matrix.msc3245.voice': <String, Object?>{},
        }),
        'Voice message',
      );
    });
  });

  group('IndexedMessage.fromEvent', () {
    late FakeMatrixClient client;
    late Room room;

    setUp(() {
      client = FakeMatrixClient();
      room = client.addRoom(_room, name: 'Room');
    });

    Event event(
      Map<String, Object?> content, {
      String type = 'm.room.message',
    }) => Event(
      type: type,
      content: content,
      eventId: r'$e',
      senderId: '@kai:example.org',
      originServerTs: DateTime(2026, 12, 1),
      room: room,
    );

    test('takes messages, with their kind and links', () {
      final text = IndexedMessage.fromEvent(
        event({'msgtype': 'm.text', 'body': 'see https://example.org'}),
      )!;
      expect(text.kind, IndexedKind.text);
      expect(text.hasLink, isTrue);
      expect(text.roomId, _room);

      final image = IndexedMessage.fromEvent(
        event({'msgtype': 'm.image', 'body': 'cat.png', 'url': 'mxc://x/y'}),
      )!;
      expect(image.kind, IndexedKind.image);
      expect(image.body, 'cat.png');

      final audio = IndexedMessage.fromEvent(
        event({'msgtype': 'm.audio', 'body': 'voice.ogg'}),
      )!;
      expect(audio.kind, IndexedKind.file);
    });

    test('leaves out state, edits, empty and encrypted events', () {
      expect(
        IndexedMessage.fromEvent(event({'name': 'x'}, type: 'm.room.name')),
        isNull,
      );
      expect(
        IndexedMessage.fromEvent(
          event({
            'msgtype': 'm.text',
            'body': '* fixed',
            'm.new_content': {'msgtype': 'm.text', 'body': 'fixed'},
            'm.relates_to': {'rel_type': 'm.replace', 'event_id': r'$o'},
          }),
        ),
        isNull,
      );
      expect(
        IndexedMessage.fromEvent(event({'msgtype': 'm.text', 'body': '  '})),
        isNull,
      );
      expect(
        IndexedMessage.fromEvent(
          event({
            'algorithm': 'm.megolm.v1.aes-sha2',
          }, type: 'm.room.encrypted'),
        ),
        isNull,
      );
    });
  });

  group('in-app hotkeys', () {
    test('Ctrl+K and Ctrl+F by default, and they can be changed', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [prefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      final bindings = container.read(appHotkeysProvider);
      const k = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyK,
        logicalKey: LogicalKeyboardKey.keyK,
        timeStamp: Duration.zero,
      );
      expect(
        appHotkeyFor(k, bindings, {LogicalKeyboardKey.controlLeft}),
        AppHotkey.searchEverywhere,
      );
      expect(appHotkeyFor(k, bindings, {}), isNull);

      container
          .read(appHotkeysProvider.notifier)
          .set(
            AppHotkey.searchEverywhere,
            const Hotkey(modifiers: HotkeyModifier.alt, key: 0x4B),
          );
      final again = ProviderContainer(
        overrides: [prefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(again.dispose);
      final changed = again.read(appHotkeysProvider);
      expect(
        appHotkeyFor(k, changed, {LogicalKeyboardKey.altLeft}),
        AppHotkey.searchEverywhere,
      );
      expect(changed[AppHotkey.searchRoom], AppHotkey.searchRoom.defaultChord);
    });

    test('Ctrl+/ also where the slash is typed with Shift+7', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [prefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);
      AppHotkey? pressed(
        LogicalKeyboardKey key,
        Set<LogicalKeyboardKey> modifiers,
      ) => appHotkeyFor(
        KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.digit7,
          logicalKey: key,
          timeStamp: Duration.zero,
        ),
        container.read(appHotkeysProvider),
        modifiers,
      );
      const ctrl = LogicalKeyboardKey.controlLeft;
      const shift = LogicalKeyboardKey.shiftLeft;

      expect(pressed(LogicalKeyboardKey.slash, {ctrl}), AppHotkey.shortcuts);
      // The desktop, then a browser, on a German keyboard.
      expect(
        pressed(LogicalKeyboardKey.digit7, {ctrl, shift}),
        AppHotkey.shortcuts,
      );
      expect(
        pressed(LogicalKeyboardKey.slash, {ctrl, shift}),
        AppHotkey.shortcuts,
      );
      // Typing a slash or a 7 stays typing.
      expect(pressed(LogicalKeyboardKey.digit7, {shift}), isNull);
      expect(pressed(LogicalKeyboardKey.digit7, {ctrl}), isNull);

      // A chord that was bound to these keys itself comes first.
      container
          .read(appHotkeysProvider.notifier)
          .set(
            AppHotkey.searchRoom,
            const Hotkey(
              modifiers: HotkeyModifier.control | HotkeyModifier.shift,
              key: 0x37,
            ),
          );
      expect(
        pressed(LogicalKeyboardKey.digit7, {ctrl, shift}),
        AppHotkey.searchRoom,
      );
    });
  });

  Future<void> pumpIn(
    WidgetTester tester,
    Widget child, {
    List<Object> overrides = const [],
    required FakeMatrixClient client,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
          ...overrides.cast(),
        ],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(body: SizedBox(width: 300, height: 600, child: child)),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('the search switch is on by default and can be turned off', (
    tester,
  ) async {
    final client = FakeMatrixClient();
    await pumpIn(tester, const SearchSettings(), client: client);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SearchSettings)),
    );
    expect(container.read(searchIndexEnabledProvider), isTrue);
    await tester.tap(find.byKey(const Key('search_index_switch')));
    await tester.pump();
    expect(container.read(searchIndexEnabledProvider), isFalse);
    // No store of ours behind the fake client: nothing to count or delete.
    expect(find.byKey(const Key('search_index_delete')), findsNothing);
  });

  group('the search index switch, coming from the column layout', () {
    Future<ProviderContainer> open(Map<String, Object> stored) async {
      SharedPreferences.setMockInitialValues(stored);
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [prefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('starts off, and stays off after a new layout is picked', () async {
      final container = await open({'app_layout_v1': 'legacy'});
      expect(container.read(searchIndexEnabledProvider), isFalse);
      final prefs = container.read(prefsProvider);
      expect(prefs.getBool('search_index_v1'), isFalse);

      await prefs.setString('app_layout_v1', 'simple');
      container.invalidate(searchIndexEnabledProvider);
      expect(container.read(searchIndexEnabledProvider), isFalse);
    });

    test('a choice made before is kept', () async {
      final container = await open({
        'app_layout_v1': 'legacy',
        'search_index_v1': true,
      });
      expect(container.read(searchIndexEnabledProvider), isTrue);
    });
  });

  testWidgets('the media tab lists the open room by kind', (tester) async {
    final client = FakeMatrixClient()..addRoom(_room, name: 'Room');
    final db = await tester.runAsync(
      () => databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      ),
    );
    addTearDown(() => tester.runAsync(db!.close));
    final index = (await tester.runAsync(() => SearchIndex.open(db!)))!;
    await tester.runAsync(
      () => index.add([
        const IndexedMessage(
          eventId: r'$img',
          roomId: _room,
          senderId: '@kai:example.org',
          timestamp: 1,
          body: 'cat.png',
          kind: IndexedKind.image,
        ),
        const IndexedMessage(
          eventId: r'$doc',
          roomId: _room,
          senderId: '@kai:example.org',
          timestamp: 2,
          body: 'notes.pdf',
          kind: IndexedKind.file,
        ),
        const IndexedMessage(
          eventId: r'$link',
          roomId: _room,
          senderId: '@kai:example.org',
          timestamp: 3,
          body: 'read https://example.org/a please',
          hasLink: true,
        ),
      ]),
    );

    await pumpIn(
      tester,
      const MediaTab(),
      client: client,
      overrides: [searchIndexProvider.overrideWith((ref) async => index)],
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MediaTab)),
    );
    container
        .read(selectedRoomIdsProvider.notifier)
        .select(
          spaceId: container.read(selectedSpaceIdProvider),
          roomId: _room,
        );

    Future<void> settle() async {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }

    await settle();
    expect(find.byKey(const Key(r'media_photo_$img')), findsOneWidget);
    expect(find.byKey(const Key(r'media_row_$doc')), findsNothing);

    await tester.tap(find.byKey(const Key('media_kind_files')));
    await settle();
    expect(find.byKey(const Key(r'media_row_$doc')), findsOneWidget);

    await tester.tap(find.byKey(const Key('media_kind_links')));
    await settle();
    expect(find.text('https://example.org/a'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('media_search')), 'zzz');
    // Asks for older history first (none here: no index of ours).
    for (var i = 0; i < 4; i++) {
      await settle();
    }
    expect(find.byKey(const Key('media_empty')), findsOneWidget);
  });

  group('media tab, older history', () {
    late FakeMatrixClient client;
    late SearchIndex index;

    IndexedMessage photo(String id, int timestamp) => IndexedMessage(
      eventId: id,
      roomId: _room,
      senderId: '@kai:example.org',
      timestamp: timestamp,
      body: '$id.png',
      kind: IndexedKind.image,
    );

    Future<void> open(
      WidgetTester tester,
      Future<bool?> Function(String roomId) loadOlder, {
      List<IndexedMessage> seed = const [],
      ValueNotifier<bool>? shown,
    }) async {
      client = FakeMatrixClient()..addRoom(_room, name: 'Room');
      final db = await tester.runAsync(
        () => databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        ),
      );
      addTearDown(() => tester.runAsync(db!.close));
      index = (await tester.runAsync(() => SearchIndex.open(db!)))!;
      await tester.runAsync(() => index.add(seed));
      await pumpIn(
        tester,
        shown == null
            ? const MediaTab()
            : ValueListenableBuilder<bool>(
                valueListenable: shown,
                builder: (context, show, _) =>
                    show ? const MediaTab() : const SizedBox(),
              ),
        client: client,
        overrides: [
          searchIndexProvider.overrideWith((ref) async => index),
          loadOlderMediaProvider.overrideWithValue(loadOlder),
        ],
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MediaTab)),
      );
      container
          .read(selectedRoomIdsProvider.notifier)
          .select(
            spaceId: container.read(selectedSpaceIdProvider),
            roomId: _room,
          );
    }

    Future<void> settle(WidgetTester tester, {int rounds = 1}) async {
      for (var i = 0; i < rounds; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
      }
    }

    testWidgets('fetches older history until photos turn up', (tester) async {
      var calls = 0;
      await open(tester, (roomId) async {
        calls++;
        // Two pages of text only, then a page with a photo, then the start.
        if (calls == 3) await index.add([photo(r'$old', 1)]);
        return calls < 4;
      });
      await settle(tester, rounds: 12);

      expect(find.byKey(const Key(r'media_photo_$old')), findsOneWidget);
      expect(calls, 4);
      expect(find.byKey(const Key('media_history_loading')), findsNothing);
      expect(find.byKey(const Key('media_history_more')), findsNothing);
    });

    testWidgets('waits while the index is off, goes on once it is on', (
      tester,
    ) async {
      var on = false;
      var calls = 0;
      await open(tester, (roomId) async {
        if (!on) return null;
        calls++;
        await index.add([photo(r'$old', 1)]);
        return false;
      });
      await settle(tester, rounds: 5);
      expect(calls, 0);
      expect(find.byKey(const Key('media_empty')), findsOneWidget);

      on = true;
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MediaTab)),
      );
      container.read(searchIndexEnabledProvider.notifier).set(false);
      await settle(tester, rounds: 5);
      expect(calls, 1);
      expect(find.byKey(const Key(r'media_photo_$old')), findsOneWidget);
    });

    testWidgets('a load for a room left meanwhile changes nothing', (
      tester,
    ) async {
      final pending = <Completer<bool?>>[];
      await open(tester, (roomId) {
        final c = Completer<bool?>();
        pending.add(c);
        return c.future;
      });
      await settle(tester, rounds: 2);
      expect(pending, hasLength(1));

      final container = ProviderScope.containerOf(
        tester.element(find.byType(MediaTab)),
      );
      const other = '!other:example.org';
      client.addRoom(other, name: 'Other');
      container
          .read(selectedRoomIdsProvider.notifier)
          .select(
            spaceId: container.read(selectedSpaceIdProvider),
            roomId: other,
          );
      await settle(tester, rounds: 2);
      expect(pending, hasLength(2));

      // The first room's load fails late; the second keeps loading.
      pending.first.completeError(Exception('offline'));
      await settle(tester, rounds: 2);
      expect(find.byKey(const Key('media_history_more')), findsNothing);
      expect(find.byKey(const Key('media_history_loading')), findsOneWidget);
      pending.last.complete(false);
      await settle(tester, rounds: 2);
    });

    testWidgets('a room with no photos at all says so', (tester) async {
      await open(tester, (roomId) async => false);
      await settle(tester, rounds: 3);
      expect(find.byKey(const Key('media_empty')), findsOneWidget);
    });

    testWidgets('stops on its own after a while and offers a button', (
      tester,
    ) async {
      var calls = 0;
      await open(tester, (roomId) async {
        calls++;
        return true;
      });
      await settle(tester, rounds: kMediaHistoryBurst * 3);
      expect(calls, kMediaHistoryBurst);
      expect(find.byKey(const Key('media_history_more')), findsOneWidget);

      await tester.tap(find.byKey(const Key('media_history_more')));
      await settle(tester, rounds: kMediaHistoryBurst * 3);
      expect(calls, 2 * kMediaHistoryBurst);
    });

    testWidgets('reopening the tab does not refill what it may load', (
      tester,
    ) async {
      var calls = 0;
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      await open(tester, (roomId) async {
        calls++;
        return true;
      }, shown: shown);
      await settle(tester, rounds: kMediaHistoryBurst * 3);
      expect(calls, kMediaHistoryBurst);

      shown.value = false;
      await settle(tester);
      shown.value = true;
      await settle(tester, rounds: 6);
      expect(calls, kMediaHistoryBurst);
      expect(find.byKey(const Key('media_history_more')), findsOneWidget);
    });

    testWidgets('lists more than the first page once scrolled to the end', (
      tester,
    ) async {
      var calls = 0;
      await open(
        tester,
        (roomId) async {
          calls++;
          return false;
        },
        seed: [
          for (var i = 0; i < kMediaTabMax + 5; i++) photo('\$p$i', 1000 + i),
        ],
      );
      await settle(tester, rounds: 8);
      expect(find.byKey(const Key(r'media_photo_$p0')), findsNothing);
      // Nothing past the first page happens without scrolling.
      expect(calls, 0);

      for (var i = 0; i < 10; i++) {
        await tester.drag(
          find.byType(CustomScrollView),
          const Offset(0, -2000),
        );
        await settle(tester);
      }
      expect(find.byKey(const Key(r'media_photo_$p0')), findsOneWidget);
      expect(calls, 1);
    });
  });
}
