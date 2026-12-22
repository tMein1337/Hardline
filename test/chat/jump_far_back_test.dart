// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/highlight_provider.dart';
import 'package:hardline/features/chat/message_item.dart';
import 'package:hardline/features/chat/timeline_controller.dart';
import 'package:hardline/features/chat/timeline_provider.dart';
import 'package:hardline/features/chat/widgets/message_list.dart';
import 'package:hardline/l10n/l10n.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart' hide Visibility;
// ignore: implementation_imports
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _roomId = '!dm:example.org';

/// The server's side of one room: messages `$0` (oldest) to `$<count - 1>`.
/// A pagination token is the number of messages before that point.
class _Server {
  _Server(this.count);

  int count;
  bool offline = false;

  /// Relations to serve with a message, by number.
  final Map<int, Map<String, Object?>> bundled = {};

  /// Events that are not plain messages, by number.
  final Map<int, Map<String, Object?>> special = {};

  final List<String> requests = [];

  Map<String, Object?> event(int n) => {
    'type': 'm.room.message',
    'event_id': '\$$n',
    'room_id': _roomId,
    'sender': '@bob:example.org',
    'origin_server_ts':
        DateTime(2026).millisecondsSinceEpoch + n * 10 * 60 * 1000,
    'content': {
      'msgtype': 'm.text',
      // Rows of quite different height, which the list cannot know.
      'body': 'message $n${'\nline' * (n * 7 % 12)}',
    },
    if (bundled[n] case final relations?)
      'unsigned': {'m.relations': relations},
    ...?special[n],
  };

  Future<http.Response> handle(http.Request request) async {
    final path = Uri.decodeComponent(request.url.path);
    if (offline) throw http.ClientException('offline');
    http.Response ok(Object body) => http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json'},
    );
    final query = request.url.queryParameters;
    if (path.contains('/context/')) {
      requests.add('context');
      final n = int.tryParse(path.split(r'/context/$').last);
      if (n == null || n >= count) {
        return http.Response(
          jsonEncode({'errcode': 'M_NOT_FOUND', 'error': 'no'}),
          404,
        );
      }
      final half = int.parse(query['limit']!) ~/ 2;
      final first = (n - half).clamp(0, n);
      final end = (n + 1 + half).clamp(0, count);
      return ok({
        'start': '$first',
        'end': '$end',
        'event': event(n),
        'events_before': [for (var i = n - 1; i >= first; i--) event(i)],
        'events_after': [for (var i = n + 1; i < end; i++) event(i)],
      });
    }
    if (path.endsWith('/messages')) {
      final back = query['dir'] == 'b';
      requests.add(back ? 'older' : 'newer');
      final from = int.parse(query['from']!);
      final limit = int.parse(query['limit']!);
      final to = (back ? from - limit : from + limit).clamp(0, count);
      return ok({
        'start': '$from',
        if (to != from) 'end': '$to',
        'chunk': [
          if (back)
            for (var i = from - 1; i >= to; i--) event(i),
          if (!back)
            for (var i = from; i < to; i++) event(i),
        ],
      });
    }
    return http.Response('{}', 404);
  }
}

/// A room with the newest messages at hand, the rest paged from [server].
class _FarRoom extends Room {
  _FarRoom(Client client, this.server)
    : super(id: _roomId, client: client, membership: Membership.join);

  final _Server server;

  @override
  Future<Timeline> getTimeline({
    void Function(int index)? onChange,
    void Function(int index)? onRemove,
    void Function(int insertID)? onInsert,
    void Function()? onNewEvent,
    void Function()? onUpdate,
    String? eventContextId,
    int? limit = Room.defaultHistoryCount,
  }) async {
    if (eventContextId != null) {
      return Timeline(
        room: this,
        chunk: (await getEventContext(eventContextId))!,
        onUpdate: onUpdate,
        onInsert: onInsert,
        onChange: onChange,
        onRemove: onRemove,
      );
    }
    return _LiveTimeline(
      this,
      onUpdate: onUpdate,
      onInsert: onInsert,
      onChange: onChange,
      onRemove: onRemove,
      onNewEvent: onNewEvent,
    );
  }
}

class _LiveTimeline extends Timeline {
  _LiveTimeline(
    this.far, {
    super.onUpdate,
    super.onInsert,
    super.onChange,
    super.onRemove,
    super.onNewEvent,
  }) : super(
         room: far,
         chunk: TimelineChunk(events: _page(far, far.server.count)),
       );

  final _FarRoom far;
  int pages = 0;
  late int _oldest = far.server.count - 50;

  static List<Event> _page(_FarRoom room, int before) => [
    for (var i = before - 1; i >= before - 50 && i >= 0; i--)
      Event.fromJson(room.server.event(i), room),
  ];

  @override
  bool get canRequestHistory => _oldest > 0;

  @override
  Future<void> requestHistory({
    int historyCount = Room.defaultHistoryCount,
    StateFilter? filter,
  }) async {
    pages++;
    await Future<void>.delayed(Duration.zero);
    events.addAll(_page(far, _oldest));
    _oldest -= 50;
    onUpdate?.call();
  }
}

void main() {
  late _Server server;
  late FakeMatrixClient client;
  late ProviderContainer container;

  setUp(() => server = _Server(5000));

  /// Real time as well as the test's: a response is read through a stream
  /// that does not finish in the test's time alone.
  Future<void> settle(WidgetTester tester, [int frames = 60]) async {
    for (var i = 0; i < frames; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<TimelineController> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();
    client = FakeMatrixClient(httpClient: MockClient(server.handle))
      ..homeserver = Uri.parse('https://example.org')
      ..accessToken = 'token';
    client.rooms.add(_FarRoom(client, server));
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
    await settle(tester);
    container = ProviderScope.containerOf(
      tester.element(find.byType(MessageList)),
    );
    return container.read(timelineControllerProvider(_roomId));
  }

  Future<void> jump(WidgetTester tester, int n) async {
    container
        .read(highlightedEventProvider.notifier)
        .request(roomId: _roomId, eventId: '\$$n');
    await settle(tester);
  }

  Finder message(int n) => find.byKey(ValueKey('\$$n'));

  /// Whether message [n] is on screen, not merely built.
  void expectOnScreen(WidgetTester tester, int n) {
    expect(message(n), findsOneWidget);
    final rect = tester.getRect(message(n));
    expect(rect.bottom, greaterThan(0));
    expect(rect.top, lessThan(600));
  }

  Event sync(Map<String, Object?> json) =>
      Event.fromJson({'room_id': _roomId, ...json}, client.rooms.single);

  /// Message numbers of the rows, newest first.
  List<int> numbers(TimelineController controller) => [
    for (final item in controller.items)
      if (item is MessageItem) int.parse(item.key.substring(1)),
  ];

  void expectUnbroken(TimelineController controller) {
    final all = numbers(controller);
    expect(all, [for (var i = 0; i < all.length; i++) all.first - i]);
  }

  testWidgets('a message thousands back is opened with what is around it', (
    tester,
  ) async {
    final controller = await pump(tester);
    await jump(tester, 700);

    expectOnScreen(tester, 700);
    expect(controller.window, isNotNull);
    expect(controller.reachesNewest, isFalse);
    expect(server.requests.where((r) => r == 'context'), hasLength(1));
    expect(find.byKey(const Key('jump_to_latest')), findsOneWidget);
    expectUnbroken(controller);
  });

  testWidgets('a message close by is paged to, in the ordinary list', (
    tester,
  ) async {
    final controller = await pump(tester);
    await jump(tester, 4850);

    expectOnScreen(tester, 4850);
    expect(controller.window, isNull);
    expect(server.requests, isEmpty);
  });

  testWidgets('newer messages load without moving what is on screen', (
    tester,
  ) async {
    final controller = await pump(tester);
    await jump(tester, 700);
    final newest = numbers(controller).first;
    final before = tester.getRect(message(700));

    await tester.runAsync(controller.loadNewer);
    await tester.pump();

    expect(numbers(controller).first, greaterThan(newest));
    expect(tester.getRect(message(700)), before);
    expectUnbroken(controller);
  });

  testWidgets('scrolling down leads back to the newest messages', (
    tester,
  ) async {
    server.count = 1000;
    final controller = await pump(tester);
    await jump(tester, 600);
    expect(controller.window, isNotNull);

    for (var i = 0; i < 200 && controller.window != null; i++) {
      await tester.drag(find.byType(MessageList), const Offset(0, -550));
      await settle(tester, 5);
      expectUnbroken(controller);
    }
    await settle(tester);

    expect(controller.window, isNull);
    expectOnScreen(tester, 999);
  });

  testWidgets('"Jump to latest" goes back at once', (tester) async {
    final controller = await pump(tester);
    await jump(tester, 700);
    await tester.tap(find.byKey(const Key('jump_to_latest')));
    await settle(tester);

    expect(controller.window, isNull);
    expectOnScreen(tester, 4999);
    expect(find.byKey(const Key('jump_to_latest')), findsNothing);
  });

  testWidgets('one jump after another, far apart, and the first message', (
    tester,
  ) async {
    final controller = await pump(tester);
    for (final n in [700, 3000, 0, 4999]) {
      await jump(tester, n);
      expectOnScreen(tester, n);
      expectUnbroken(controller);
    }
    expect(controller.window, isNull);
  });

  testWidgets('an event without a row leads to the message before it', (
    tester,
  ) async {
    server.special[700] = {
      'type': 'm.reaction',
      'content': {
        'm.relates_to': {
          'rel_type': 'm.annotation',
          'event_id': r'$699',
          'key': '👍',
        },
      },
    };
    final controller = await pump(tester);
    await jump(tester, 700);

    expectOnScreen(tester, 699);
    final item = controller.items.whereType<MessageItem>().firstWhere(
      (item) => item.key == r'$699',
    );
    expect(item.reactions.single.key, '👍');
  });

  testWidgets('edits, reactions and deletions reach an old message', (
    tester,
  ) async {
    server.bundled[700] = {
      'm.replace': {
        ...server.event(700),
        'event_id': r'$edit',
        'origin_server_ts': DateTime(2026, 12).millisecondsSinceEpoch,
        'content': {
          'msgtype': 'm.text',
          'body': '* corrected',
          'm.new_content': {'msgtype': 'm.text', 'body': 'corrected'},
          'm.relates_to': {'rel_type': 'm.replace', 'event_id': r'$700'},
        },
      },
    };
    final controller = await pump(tester);
    await jump(tester, 700);
    MessageItem item() => controller.items.whereType<MessageItem>().firstWhere(
      (item) => item.key == r'$700',
    );
    expect(item().event.body, 'corrected');

    client.onTimelineEvent.add(
      sync({
        'type': 'm.reaction',
        'event_id': r'$reaction',
        'sender': '@me:example.org',
        'origin_server_ts': DateTime(2026, 12, 2).millisecondsSinceEpoch,
        'content': {
          'm.relates_to': {
            'rel_type': 'm.annotation',
            'event_id': r'$700',
            'key': '🎉',
          },
        },
      }),
    );
    await tester.pump();
    expect(item().reactions.single.key, '🎉');

    Map<String, Object?> redaction(String target) => {
      'type': 'm.room.redaction',
      'event_id': '\$gone$target',
      'sender': '@me:example.org',
      'redacts': target,
      'origin_server_ts': DateTime(2026, 12, 3).millisecondsSinceEpoch,
      'content': <String, Object?>{'redacts': target},
    };
    client.onTimelineEvent.add(sync(redaction(r'$reaction')));
    await tester.pump();
    expect(item().reactions, isEmpty);

    client.onTimelineEvent.add(sync(redaction(r'$700')));
    await tester.pump();
    expect(item().original.redacted, isTrue);
  });

  testWidgets('sending goes back to the newest messages', (tester) async {
    final controller = await pump(tester);
    await jump(tester, 700);
    unawaited(controller.send('hello'));
    await settle(tester);

    expect(controller.window, isNull);
    expectOnScreen(tester, 4999);
  });

  testWidgets('a message the server refuses changes nothing', (tester) async {
    final controller = await pump(tester);
    await jump(tester, 9999);

    expect(controller.window, isNull);
    expectOnScreen(tester, 4999);
  });

  testWidgets('without a connection it pages through what is stored', (
    tester,
  ) async {
    final controller = await pump(tester);
    server.offline = true;
    await jump(tester, 4000);

    expect(controller.window, isNull);
    expectOnScreen(tester, 4000);
  });

  testWidgets('a failed page of newer messages offers a button', (
    tester,
  ) async {
    final controller = await pump(tester);
    await jump(tester, 700);
    server.offline = true;
    await tester.runAsync(controller.loadNewer);
    expect(controller.newerStalled, isTrue);
    for (
      var i = 0;
      i < 60 && find.text(l10n.loadNewerMessages).evaluate().isEmpty;
      i++
    ) {
      await tester.drag(find.byType(MessageList), const Offset(0, -500));
      await tester.pump(const Duration(milliseconds: 20));
    }
    server.offline = false;
    final newest = numbers(controller).first;
    await tester.ensureVisible(find.text(l10n.loadNewerMessages));
    await tester.pump();
    await tester.tap(find.text(l10n.loadNewerMessages));
    await settle(tester);
    expect(numbers(controller).first, greaterThan(newest));
  });
}
