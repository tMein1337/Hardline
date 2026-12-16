// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/widgets/message_list.dart';
import 'package:hardline/l10n/l10n.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart' hide Visibility;
// ignore: implementation_imports
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _roomId = '!dm:example.org';

/// A room whose history is served page by page from [pages], oldest last.
///
/// Stands in for the store and the server: what matters here is only what a
/// page holds and whether there is another one.
class _PagedRoom extends Room {
  _PagedRoom(Client client)
    : super(id: _roomId, client: client, membership: Membership.join);

  /// What each request for history returns, in order.
  List<List<Event>> pages = [];

  /// Whether there is history beyond [pages]; a request past them returns
  /// nothing and there is still more, as a server paging through events this
  /// account may not see does.
  bool endless = false;

  /// Requests that fail, by number (1 is the first).
  Set<int> failing = {};

  int requests = 0;

  @override
  Future<Timeline> getTimeline({
    void Function(int index)? onChange,
    void Function(int index)? onRemove,
    void Function(int insertID)? onInsert,
    void Function()? onNewEvent,
    void Function()? onUpdate,
    String? eventContextId,
    int? limit = Room.defaultHistoryCount,
  }) async => _PagedTimeline(
    this,
    onUpdate: onUpdate,
    onInsert: onInsert,
    onChange: onChange,
    onRemove: onRemove,
    onNewEvent: onNewEvent,
  );
}

class _PagedTimeline extends Timeline {
  _PagedTimeline(
    this.paged, {
    super.onUpdate,
    super.onInsert,
    super.onChange,
    super.onRemove,
    super.onNewEvent,
  }) : super(
         room: paged,
         chunk: TimelineChunk(events: []),
       );

  final _PagedRoom paged;
  int _served = 0;

  @override
  bool get canRequestHistory => paged.endless || _served < paged.pages.length;

  @override
  Future<void> requestHistory({
    int historyCount = Room.defaultHistoryCount,
    StateFilter? filter,
  }) async {
    paged.requests++;
    await Future<void>.delayed(Duration.zero);
    if (paged.failing.contains(paged.requests)) {
      throw MatrixException.fromJson({'errcode': 'M_UNKNOWN', 'error': 'no'});
    }
    if (_served >= paged.pages.length) return;
    events.addAll(paged.pages[_served++]);
    onUpdate?.call();
  }
}

var _ids = 0;

/// Call signalling: an event Hardline draws no row for. (Undecryptable
/// messages used to serve here, but they have a row of their own since #112.)
Event _rowless(Room room) => Event(
  type: EventTypes.CallCandidates,
  content: {'call_id': 'c1', 'version': '1', 'candidates': <Object?>[]},
  eventId: '\$e${++_ids}',
  senderId: '@bob:example.org',
  originServerTs: DateTime(2026, 12, 1),
  room: room,
);

Event _created(Room room) => Event(
  type: EventTypes.RoomCreate,
  content: {'creator': '@bob:example.org'},
  stateKey: '',
  eventId: '\$e${++_ids}',
  senderId: '@bob:example.org',
  originServerTs: DateTime(2026, 11, 1),
  room: room,
);

void main() {
  late _PagedRoom room;

  Future<void> pump(
    WidgetTester tester,
    void Function(_PagedRoom room) setUp,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();
    final client = FakeMatrixClient();
    room = _PagedRoom(client);
    client.rooms.add(room);
    setUp(room);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(sp),
          clientProvider.overrideWithValue(client),
        ],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: const Scaffold(
            body: MessageList(roomId: _roomId, roomName: 'Bob'),
          ),
        ),
      ),
    );
  }

  /// Lets every page that the list asks for land, frame by frame.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  testWidgets('keeps loading while the pages draw nothing', (tester) async {
    await pump(
      tester,
      (room) => room.pages = [
        for (var page = 0; page < 5; page++)
          [for (var i = 0; i < 50; i++) _rowless(room)],
        [_created(room)],
      ],
    );
    await settle(tester);

    expect(room.requests, 6);
    expect(find.text(l10n.beginningConversation), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('stops after many empty pages and offers a button', (
    tester,
  ) async {
    await pump(
      tester,
      (room) => room
        ..pages = [
          for (var page = 0; page < 30; page++)
            [for (var i = 0; i < 50; i++) _rowless(room)],
          [_created(room)],
        ]
        ..endless = true,
    );
    await settle(tester);

    expect(room.requests, 20);
    expect(find.byKey(const Key('history_resume')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    room.endless = false;
    await tester.tap(find.byKey(const Key('history_resume')));
    await settle(tester);

    expect(room.requests, 31);
    expect(find.text(l10n.beginningConversation), findsOneWidget);
  });

  testWidgets('a failed page offers a button instead of a spinner', (
    tester,
  ) async {
    await pump(
      tester,
      (room) => room
        ..pages = [
          [_created(room)],
        ]
        ..failing = {1},
    );
    await settle(tester);

    expect(room.requests, 1);
    expect(find.byKey(const Key('history_resume')), findsOneWidget);

    await tester.tap(find.byKey(const Key('history_resume')));
    await settle(tester);

    expect(room.requests, 2);
    expect(find.text(l10n.beginningConversation), findsOneWidget);
  });
}
