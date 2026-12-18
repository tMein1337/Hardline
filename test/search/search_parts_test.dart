// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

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
    await settle();
    expect(find.byKey(const Key('media_empty')), findsOneWidget);
  });
}
