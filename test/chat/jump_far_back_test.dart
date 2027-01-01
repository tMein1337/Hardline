// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/core/providers/matrix_tick_provider.dart';
import 'package:hardline/features/activity/activity_navigation.dart';
import 'package:hardline/features/chat/chat_prefs.dart';
import 'package:hardline/features/chat/composer_target.dart';
import 'package:hardline/features/chat/highlight_provider.dart';
import 'package:hardline/features/chat/jump_answer.dart';
import 'package:hardline/features/chat/message_drafts.dart';
import 'package:hardline/features/chat/message_item.dart';
import 'package:hardline/features/chat/threads/open_thread.dart';
import 'package:hardline/features/chat/timeline_controller.dart';
import 'package:hardline/features/chat/timeline_provider.dart';
import 'package:hardline/features/chat/widgets/message_composer.dart';
import 'package:hardline/features/chat/widgets/message_list.dart';
import 'package:hardline/features/shell/split_view.dart';
import 'package:hardline/l10n/l10n.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart' hide Visibility;
// ignore: implementation_imports
import 'package:matrix/src/models/timeline_chunk.dart';
// ignore: implementation_imports
import 'package:matrix/src/utils/cached_stream_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _roomId = '!dm:example.org';

/// The server's side of one room: messages `$0` (oldest) to `$<count - 1>`.
/// A pagination token is the number of messages before that point.
class _Server {
  _Server(this.count);

  int count;
  bool offline = false;

  /// Leaves out where the history before a `/context` answer goes on.
  bool withoutStart = false;

  /// Called once, when the first page that goes beyond message [lastPage] is
  /// on its way; the server says that it is the last.
  void Function()? onLastPage;
  int lastPage = 0;

  /// Relations to serve with a message, by number.
  final Map<int, Map<String, Object?>> bundled = {};

  /// Events that are not plain messages, by number.
  final Map<int, Map<String, Object?>> special = {};

  /// Reactions that `/relations` answers with, by message number.
  final Map<int, List<Map<String, Object?>>> reactions = {};

  /// What `/relations` answers with for any poll.
  final List<Map<String, Object?>> votes = [];

  /// The message `/context` no longer gives out, or -1 for all.
  int? gone;

  /// Holds back the answer to `/context` until it completes.
  Completer<void>? contextGate;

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
      await contextGate?.future;
      final n = int.tryParse(path.split(r'/context/$').last);
      if (n == null || n >= count || gone == -1 || gone == n) {
        return http.Response(
          jsonEncode({'errcode': 'M_NOT_FOUND', 'error': 'no'}),
          404,
        );
      }
      final half = int.parse(query['limit']!) ~/ 2;
      final first = (n - half).clamp(0, n);
      final end = (n + 1 + half).clamp(0, count);
      return ok({
        if (!withoutStart) 'start': '$first',
        'end': '$end',
        'event': event(n),
        'events_before': [for (var i = n - 1; i >= first; i--) event(i)],
        'events_after': [for (var i = n + 1; i < end; i++) event(i)],
      });
    }
    if (path.contains('/state/m.room.member/')) {
      return ok({'membership': 'join', 'displayname': 'Bobby'});
    }
    if (path.contains('/relations/') && path.contains('m.annotation')) {
      final target = path.split(r'/relations/$').last.split('/').first;
      return ok({'chunk': reactions[int.parse(target)] ?? const []});
    }
    if (path.contains('/relations/') && path.contains('m.reference')) {
      return ok({'chunk': votes});
    }
    if (path.endsWith('/messages')) {
      final back = query['dir'] == 'b';
      requests.add(back ? 'older' : 'newer');
      final from = int.parse(query['from']!);
      final limit = int.parse(query['limit']!);
      final to = (back ? from - limit : from + limit).clamp(0, count);
      final onLast = !back && to > lastPage ? onLastPage : null;
      final answer = ok({
        'start': '$from',
        if (to != from && onLast == null) 'end': '$to',
        'chunk': [
          if (back)
            for (var i = from - 1; i >= to; i--) event(i),
          if (!back)
            for (var i = from; i < to; i++) event(i),
        ],
      });
      if (onLast != null) {
        onLastPage = null;
        onLast();
      }
      return answer;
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

/// Reads a message once the key of its session is in [keys].
class _Keys extends Fake implements Encryption {
  final Set<String> keys = {};

  @override
  final SSSS ssss = _Secrets();

  @override
  bool get enabled => true;

  @override
  Future<Event> decryptRoomEvent(
    Event event, {
    bool store = false,
    EventUpdateType updateType = EventUpdateType.timeline,
  }) async {
    if (store) fail('history far back must not be stored');
    if (!keys.contains(event.content['session_id'])) return event;
    return Event.fromJson({
      ...event.toJson(),
      'type': 'm.room.message',
      'content': event.content['plain'],
    }, event.room);
  }
}

class _Secrets extends Fake implements SSSS {
  @override
  final CachedStreamController<String> onSecretStored =
      CachedStreamController();
}

class _EncryptedClient extends FakeMatrixClient {
  _EncryptedClient({super.httpClient, this.fakeKeys});

  final _Keys? fakeKeys;

  @override
  Encryption? get encryption => fakeKeys;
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

  Future<TimelineController> pump(
    WidgetTester tester, {
    _Keys? keys,
    Widget body = const MessageList(roomId: _roomId, roomName: 'Bob'),
  }) async {
    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();
    client =
        _EncryptedClient(httpClient: MockClient(server.handle), fakeKeys: keys)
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
          home: Scaffold(body: body),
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

  /// A sync that brings only the newest of [count] messages, or those from
  /// [first] on.
  void syncWithGap(int count, {int? first}) {
    server.count = count;
    final arrived = [
      for (var n = first ?? count - 1; n < count; n++) server.event(n),
    ];
    for (final event in arrived) {
      client.onTimelineEvent.add(sync(event));
    }
    client.onSync.add(
      SyncUpdate(
        nextBatch: 'x',
        rooms: RoomsUpdate(
          join: {
            _roomId: JoinedRoomUpdate(
              timeline: TimelineUpdate(
                limited: true,
                events: [
                  for (final event in arrived) MatrixEvent.fromJson(event),
                ],
              ),
            ),
          },
        ),
      ),
    );
  }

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
    // As far as any jump pages before it asks the server, and no further.
    expect(controller.liveTimeline!.events.length, lessThan(1000));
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

  Map<String, Object?> reaction(int n, {String sender = '@bob:example.org'}) =>
      {
        'type': 'm.reaction',
        'event_id': '\$reaction$n',
        'room_id': _roomId,
        'sender': sender,
        'origin_server_ts': DateTime(2026, 6).millisecondsSinceEpoch,
        'content': {
          'm.relates_to': {
            'rel_type': 'm.annotation',
            'event_id': '\$$n',
            'key': '👍',
          },
        },
      };

  MessageItem itemOf(TimelineController controller, int n) => controller.items
      .whereType<MessageItem>()
      .firstWhere((item) => item.key == '\$$n');

  testWidgets('"Jump to latest" ends a jump that is still loading', (
    tester,
  ) async {
    server.contextGate = Completer();
    final controller = await pump(tester);
    await jump(tester, 700);
    expect(server.requests, contains('context'));
    // Away from the newest message, where the button is.
    for (var i = 0; i < 5; i++) {
      await tester.drag(find.byType(MessageList), const Offset(0, 500));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.tap(find.byKey(const Key('jump_to_latest')));
    await settle(tester);
    server.contextGate!.complete();
    await settle(tester);

    expect(controller.window, isNull);
    expectOnScreen(tester, 4999);
    expect(container.read(highlightedEventProvider), isNull);
  });

  testWidgets('a reaction from long after shows on the message', (
    tester,
  ) async {
    server.reactions[700] = [reaction(700, sender: '@me:example.org')];
    final controller = await pump(tester);
    await jump(tester, 700);
    expect(itemOf(controller, 700).reactions.single.mine, isTrue);
  });

  testWidgets('a message deleted while it loads is not shown', (tester) async {
    server.contextGate = Completer();
    final controller = await pump(tester);
    await jump(tester, 700);
    client.onTimelineEvent.add(
      sync({
        'type': 'm.room.redaction',
        'event_id': r'$gone',
        'sender': '@bob:example.org',
        'redacts': r'$700',
        'origin_server_ts': DateTime(2026, 12).millisecondsSinceEpoch,
        'content': <String, Object?>{'redacts': r'$700'},
      }),
    );
    await settle(tester, 2);
    server.contextGate!.complete();
    await settle(tester);

    expect(controller.window, isNotNull);
    expect(itemOf(controller, 700).original.redacted, isTrue);
  });

  testWidgets('a thread opened in history outlives it', (tester) async {
    server.reactions[700] = [reaction(700)];
    final controller = await pump(tester);
    await jump(tester, 700);
    await tester.runAsync(() => controller.loadThread(r'$700'));
    expect(controller.threadItems(r'$700'), isNotEmpty);
    controller.showNewest();
    await tester.pump();
    final root = controller.threadItems(r'$700').whereType<MessageItem>().last;
    expect(root.reactions.single.key, '👍');

    client.onTimelineEvent.add(
      sync({
        'type': 'm.room.redaction',
        'event_id': r'$gone',
        'sender': '@bob:example.org',
        'redacts': r'$reaction700',
        'origin_server_ts': DateTime(2026, 12).millisecondsSinceEpoch,
        'content': <String, Object?>{'redacts': r'$reaction700'},
      }),
    );
    await tester.pump();
    expect(
      controller.threadItems(r'$700').whereType<MessageItem>().last.reactions,
      isEmpty,
    );
  });

  testWidgets('the beginning of the room is not taken for its end', (
    tester,
  ) async {
    final controller = await pump(tester);
    await jump(tester, 20);
    // The last page is empty: it starts where it ends.
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(controller.loadMore);
    }
    await tester.pump();
    expect(numbers(controller).last, 0);
    expect(controller.canLoadMore, isFalse);
    expect(controller.reachesNewest, isFalse);
    final newest = numbers(controller).first;
    await tester.runAsync(controller.loadNewer);
    expect(numbers(controller).first, greaterThan(newest));
    expectUnbroken(controller);
  });

  testWidgets('an edit given up on leaves the old message', (tester) async {
    final controller = await pump(tester);
    await jump(tester, 700);
    client.onTimelineEvent.add(
      sync({
        'type': 'm.room.message',
        'event_id': 'echo',
        'sender': '@bob:example.org',
        'origin_server_ts': DateTime(2026, 12).millisecondsSinceEpoch,
        'status': EventStatus.error.intValue,
        'content': {
          'msgtype': 'm.text',
          'body': '* never sent',
          'm.new_content': {'msgtype': 'm.text', 'body': 'never sent'},
          'm.relates_to': {'rel_type': 'm.replace', 'event_id': r'$700'},
        },
      }),
    );
    await tester.pump();
    expect(itemOf(controller, 700).event.body, 'never sent');
    client.onCancelSendEvent.add('echo');
    await tester.pump();
    expect(itemOf(controller, 700).event.body, startsWith('message 700'));
  });

  group('a jump that ends in an answer', () {
    final other = FocusNode();
    final link = JumpAnswerLink();

    Future<TimelineController> pumpChat(WidgetTester tester) => pump(
      tester,
      body: Column(
        children: [
          TextField(key: const Key('other'), focusNode: other),
          Expanded(
            child: MessageList(
              roomId: _roomId,
              roomName: 'Bob',
              jumpAnswers: link,
            ),
          ),
          MessageComposer(roomId: _roomId, roomName: 'Bob', jumpAnswers: link),
        ],
      ),
    );

    void ask(int n) => container
        .read(highlightedEventProvider.notifier)
        .request(roomId: _roomId, eventId: '\$$n', answer: true);

    String? target([String scope = _roomId]) =>
        container.read(composerTargetsProvider)[scope]?.event.eventId;

    final field = find.descendant(
      of: find.byType(MessageComposer),
      matching: find.byType(EditableText),
    );
    bool focused(WidgetTester tester) =>
        tester.widget<EditableText>(field).focusNode.hasPrimaryFocus;

    testWidgets('sets up the reply and the caret', (tester) async {
      await pumpChat(tester);
      ask(4990);
      await settle(tester);
      expect(target(), r'$4990');
      expect(focused(tester), isTrue);
    });

    testWidgets('reaches far back, and the newest jump counts', (tester) async {
      await pumpChat(tester);
      ask(4990);
      await tester.pump();
      ask(700);
      await settle(tester);
      expect(target(), r'$700');
      expect(focused(tester), isTrue);
    });

    testWidgets('an ordinary jump sets up nothing', (tester) async {
      await pumpChat(tester);
      ask(700);
      await tester.pump();
      await jump(tester, 4990);
      expect(target(), isNull);
      expect(focused(tester), isFalse);
    });

    testWidgets('leaves what is half-written as it is', (tester) async {
      await pumpChat(tester);
      await tester.enterText(field, 'half');
      ask(4990);
      await settle(tester);
      expect(target(), isNull);
      expect(focused(tester), isTrue);
    });

    testWidgets('leaves an edit as it is', (tester) async {
      final controller = await pumpChat(tester);
      container
          .read(composerTargetsProvider.notifier)
          .edit(controller.knownOriginal(r'$4999')!, text: 'edited');
      await tester.pump();
      ask(4990);
      await settle(tester);
      expect(target(), r'$4999');
    });

    testWidgets('leaves the caret with whoever types elsewhere by then', (
      tester,
    ) async {
      await pumpChat(tester);
      server.contextGate = Completer();
      ask(700);
      await settle(tester);
      other.requestFocus();
      await tester.pump();
      server.contextGate!.complete();
      await settle(tester);
      expectOnScreen(tester, 700);
      expect(target(), isNull);
      expect(other.hasPrimaryFocus, isTrue);
    });

    testWidgets('also when they had been there before', (tester) async {
      await pumpChat(tester);
      server.contextGate = Completer();
      other.requestFocus();
      await tester.pump();
      ask(700);
      await settle(tester);
      await tester.enterText(find.byKey(const Key('other')), 'typing');
      server.contextGate!.complete();
      await settle(tester);
      expect(target(), isNull);
      expect(other.hasPrimaryFocus, isTrue);
    });

    testWidgets('does not touch the message after one sent meanwhile', (
      tester,
    ) async {
      await pumpChat(tester);
      server.contextGate = Completer();
      ask(700);
      await settle(tester);
      await tester.enterText(field, 'yes');
      await tester.enterText(field, '');
      server.contextGate!.complete();
      await settle(tester);
      expect(target(), isNull);
    });

    testWidgets('a click into the composer meanwhile changes nothing', (
      tester,
    ) async {
      await pumpChat(tester);
      server.contextGate = Completer();
      ask(700);
      await settle(tester);
      await tester.tap(field);
      server.contextGate!.complete();
      await settle(tester);
      expect(target(), r'$700');
      expect(focused(tester), isTrue);
    });

    testWidgets('without the message, no older reply stays', (tester) async {
      await pumpChat(tester);
      ask(4990);
      await settle(tester);
      expect(target(), r'$4990');
      ask(9999);
      await settle(tester);
      expect(target(), isNull);
      expect(focused(tester), isTrue);
    });

    testWidgets('text typed in another composer of the room shows and counts', (
      tester,
    ) async {
      await pumpChat(tester);
      final drafts = container.read(messageDraftsProvider.notifier)
        ..set(_roomId, 'half');
      await tester.pump();
      String text() => tester.widget<EditableText>(field).controller.text;
      expect(text(), 'half');
      ask(4990);
      await settle(tester);
      expect(target(), isNull);
      drafts.clear(_roomId);
      await tester.pump();
      expect(text(), isEmpty);
    });

    testWidgets('a suggested reply ends with the next ordinary jump', (
      tester,
    ) async {
      await pumpChat(tester);
      ask(4990);
      await settle(tester);
      expect(target(), r'$4990');
      await jump(tester, 4985);
      expect(target(), isNull);
    });

    testWidgets('opening a thread to write in it drops a suggested reply', (
      tester,
    ) async {
      final controller = await pumpChat(tester);
      final scope = composerScopeKey(_roomId, threadRootId: r'$4980');
      container
          .read(composerTargetsProvider.notifier)
          .replyTo(
            controller.knownOriginal(r'$4990')!,
            scope: scope,
            automatic: true,
          );
      final ref = tester.element(find.byType(MessageList)) as WidgetRef;
      unawaited(
        openThread(
          tester.element(find.byType(MessageList)),
          ref,
          roomId: _roomId,
          rootId: r'$4980',
          focusComposer: true,
        ),
      );
      await tester.pump();
      expect(target(scope), isNull);
    });

    testWidgets('a jump not answered ends the suggestion before it', (
      tester,
    ) async {
      await pumpChat(tester);
      ask(4990);
      await settle(tester);
      expect(target(), r'$4990');
      server.contextGate = Completer();
      ask(700);
      await settle(tester);
      other.requestFocus();
      await tester.pump();
      server.contextGate!.complete();
      await settle(tester);
      expect(target(), isNull);
      expect(other.hasPrimaryFocus, isTrue);
    });

    testWidgets('text under a dialog keeps its reply, drafts off', (
      tester,
    ) async {
      await pumpChat(tester);
      await container.read(chatPrefsProvider.notifier).setKeepDrafts(false);
      ask(4990);
      await settle(tester);
      await tester.enterText(field, 'half');
      unawaited(
        showDialog<void>(
          context: tester.element(field),
          builder: (_) => const Dialog(child: Text('dialog')),
        ),
      );
      await settle(tester, 10);
      await jump(tester, 4985);
      expect(target(), r'$4990');
    });

    testWidgets('leaves a reply picked meanwhile alone', (tester) async {
      final controller = await pumpChat(tester);
      server.contextGate = Completer();
      ask(700);
      await settle(tester);
      container
          .read(composerTargetsProvider.notifier)
          .replyTo(controller.knownOriginal(r'$4999')!);
      server.contextGate!.complete();
      await settle(tester);
      expect(target(), r'$4999');
    });

    testWidgets('a jump broken off leaves no earlier suggestion', (
      tester,
    ) async {
      await pumpChat(tester);
      ask(4960);
      await settle(tester);
      expect(target(), r'$4960');
      server.contextGate = Completer();
      ask(700);
      await settle(tester);
      await tester.tap(find.text('Jump to latest'));
      server.contextGate!.complete();
      await settle(tester);
      expect(target(), isNull);
    });

    testWidgets('an ordinary jump into the room ends a suggestion', (
      tester,
    ) async {
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      await pump(
        tester,
        body: ValueListenableBuilder(
          valueListenable: shown,
          builder: (_, open, _) => open
              ? const MessageList(roomId: _roomId, roomName: 'Bob')
              : const SizedBox(),
        ),
      );
      final event = container
          .read(timelineControllerProvider(_roomId))
          .knownOriginal(r'$4990')!;
      shown.value = false;
      await tester.pump();
      container
          .read(composerTargetsProvider.notifier)
          .replyTo(event, automatic: true);
      // As from another room: the list is built with the jump waiting.
      container
          .read(highlightedEventProvider.notifier)
          .request(roomId: _roomId, eventId: r'$4985');
      shown.value = true;
      await settle(tester);
      expect(target(), isNull);
    });

    testWidgets('ends what was suggested in a thread, not what was chosen', (
      tester,
    ) async {
      final controller = await pumpChat(tester);
      final event = controller.knownOriginal(r'$4995')!;
      final suggested = composerScopeKey(_roomId, threadRootId: r'$a');
      final chosen = composerScopeKey(_roomId, threadRootId: r'$b');
      container.read(composerTargetsProvider.notifier)
        ..replyTo(event, scope: suggested, automatic: true)
        ..replyTo(event, scope: chosen);
      ask(4990);
      await settle(tester);
      expect(target(), r'$4990');
      expect(target(suggested), isNull);
      expect(target(chosen), r'$4995');
    });

    testWidgets('a reply chosen for the message stays a chosen one', (
      tester,
    ) async {
      final controller = await pumpChat(tester);
      container
          .read(composerTargetsProvider.notifier)
          .replyTo(controller.knownOriginal(r'$4990')!);
      ask(4990);
      await settle(tester);
      await jump(tester, 4985);
      expect(target(), r'$4990');
    });

    testWidgets('keeps a chosen reply when it cannot be answered', (
      tester,
    ) async {
      final controller = await pumpChat(tester);
      container
          .read(composerTargetsProvider.notifier)
          .replyTo(controller.knownOriginal(r'$4999')!);
      ask(9999);
      await settle(tester);
      expect(target(), r'$4999');
    });

    testWidgets('leaves whoever goes to the other side of a split view', (
      tester,
    ) async {
      await pumpChat(tester);
      openRoomIn(container, _roomId);
      final split = container.read(splitViewProvider.notifier)
        ..openBeside('!other:x')
        ..focus(second: false);
      server.contextGate = Completer();
      ask(700);
      await settle(tester);
      split.focus(second: true);
      server.contextGate!.complete();
      await settle(tester);
      expect(target(), isNull);
      expect(container.read(activeRoomIdProvider), '!other:x');
    });

    testWidgets('gives its side of a split view the focus', (tester) async {
      await pumpChat(tester);
      openRoomIn(container, _roomId);
      container.read(splitViewProvider.notifier).openBeside('!other:x');
      await tester.pump();
      ask(4990);
      await settle(tester);
      expect(container.read(activeRoomIdProvider), _roomId);
    });

    testWidgets('leaves a dialog opened meanwhile alone', (tester) async {
      await pumpChat(tester);
      server.contextGate = Completer();
      ask(700);
      await settle(tester);
      unawaited(
        showDialog<void>(
          context: tester.element(field),
          builder: (_) => const Dialog(child: Text('dialog')),
        ),
      );
      await settle(tester, 10);
      server.contextGate!.complete();
      await settle(tester);
      expect(target(), isNull);
      expect(focused(tester), isFalse);
    });

    testWidgets('a message in a thread is answered there', (tester) async {
      server.special[4990] = {
        'content': {
          'msgtype': 'm.text',
          'body': 'in a thread',
          'm.relates_to': {'rel_type': 'm.thread', 'event_id': r'$4980'},
        },
      };
      await pumpChat(tester);
      ask(4985);
      await settle(tester);
      expect(target(), r'$4985');
      openRoomIn(container, _roomId);
      container.read(splitViewProvider.notifier).openBeside('!other:x');
      await tester.pump();
      ask(4990);
      await settle(tester);
      expect(target(), isNull);
      expect(
        target(composerScopeKey(_roomId, threadRootId: r'$4980')),
        r'$4990',
      );
      expect(container.read(openThreadsProvider)[_roomId]!.focus, isTrue);
      expect(container.read(activeRoomIdProvider), _roomId);
    });
  });

  group('a message in a thread', () {
    setUp(
      () => server.special[700] = {
        'content': {
          'msgtype': 'm.text',
          'body': 'in a thread',
          'm.relates_to': {'rel_type': 'm.thread', 'event_id': r'$650'},
        },
      },
    );

    testWidgets('opens the thread and leaves the room alone', (tester) async {
      final controller = await pump(tester);
      client.roomEvents[r'$700'] = MatrixEvent.fromJson(server.event(700));
      await jump(tester, 2000);
      final window = controller.window;
      await jump(tester, 700);

      expect(container.read(openThreadsProvider)[_roomId], isNotNull);
      expect(controller.window, same(window));
      expectOnScreen(tester, 2000);
    });

    testWidgets('leads to its place in the room when that is asked for', (
      tester,
    ) async {
      final controller = await pump(tester);
      for (final (target, nearest) in [
        (JumpTarget.lastRead, 699),
        (JumpTarget.dayStart, 701),
      ]) {
        container
            .read(highlightedEventProvider.notifier)
            .request(roomId: _roomId, eventId: r'$700', target: target);
        await settle(tester);
        expect(container.read(openThreadsProvider), isEmpty);
        expect(controller.window, isNotNull);
        expect(
          tester.getCenter(message(nearest)).dy,
          moreOrLessEquals(300, epsilon: 1),
        );
      }
    });

    testWidgets('leaves no row when it is deleted', (tester) async {
      final controller = await pump(tester);
      container
          .read(highlightedEventProvider.notifier)
          .request(
            roomId: _roomId,
            eventId: r'$700',
            target: JumpTarget.lastRead,
          );
      await settle(tester);
      client.onTimelineEvent.add(
        sync({
          'type': 'm.room.redaction',
          'event_id': r'$gone',
          'sender': '@bob:example.org',
          'redacts': r'$700',
          'origin_server_ts': DateTime(2026, 12).millisecondsSinceEpoch,
          'content': <String, Object?>{'redacts': r'$700'},
        }),
      );
      await tester.pump();
      expect(numbers(controller), isNot(contains(700)));
      // A quote of it does not show the text either.
      expect(controller.knownEvent(r'$700'), isNull);
      expect(controller.knownOriginal(r'$700'), isNull);
    });
  });

  testWidgets('a late key also reads the edit, and stores nothing', (
    tester,
  ) async {
    Map<String, Object?> locked(String session, Map<String, Object?> plain) => {
      'algorithm': 'm.megolm.v1.aes-sha2',
      'session_id': session,
      'ciphertext': 'x',
      'plain': plain,
      'm.relates_to': ?plain['m.relates_to'],
    };
    server.special[700] = {
      'type': 'm.room.encrypted',
      'content': locked('one', {'msgtype': 'm.text', 'body': 'before'}),
    };
    server.bundled[700] = {
      'm.replace': {
        'type': 'm.room.encrypted',
        'event_id': r'$edit',
        'room_id': _roomId,
        'sender': '@bob:example.org',
        'origin_server_ts': DateTime(2026, 12).millisecondsSinceEpoch,
        'content': locked('two', {
          'msgtype': 'm.text',
          'body': '* after',
          'm.new_content': {'msgtype': 'm.text', 'body': 'after'},
          'm.relates_to': {'rel_type': 'm.replace', 'event_id': r'$700'},
        }),
      },
    };
    final keys = _Keys();
    final controller = await pump(tester, keys: keys);
    // One key comes while the message loads, the other once it is shown.
    server.contextGate = Completer();
    await jump(tester, 700);
    keys.keys.add('one');
    client.rooms.single.onSessionKeyReceived.add('one');
    await settle(tester, 2);
    server.contextGate!.complete();
    await settle(tester);
    expect(itemOf(controller, 700).event.body, 'before');

    keys.keys.add('two');
    client.rooms.single.onSessionKeyReceived.add('two');
    await settle(tester);
    expect(itemOf(controller, 700).event.body, 'after');
  });

  testWidgets('a message sent ends a jump that is still paging', (
    tester,
  ) async {
    final controller = await pump(tester);
    container
        .read(highlightedEventProvider.notifier)
        .request(roomId: _roomId, eventId: r'$700');
    await tester.pump();
    unawaited(controller.send('hello'));
    await settle(tester);

    expect(controller.window, isNull);
    expectOnScreen(tester, 4999);
    expect(container.read(highlightedEventProvider), isNull);
  });

  testWidgets('a jump that fails leaves the open history alone', (
    tester,
  ) async {
    final controller = await pump(tester);
    await jump(tester, 700);
    final window = controller.window;
    server.offline = true;
    await jump(tester, 2000);
    expect(controller.window, same(window));
    expectOnScreen(tester, 700);
  });

  for (final n in [4900, 700]) {
    testWidgets('goes on at message $n once the rooms were loaded anew', (
      tester,
    ) async {
      final before = await pump(tester);
      await jump(tester, n);
      await tester.pump(const Duration(seconds: 3));
      client.rooms.single.notificationCount = 5;
      client.calls.clear();

      container.read(roomsLoadedAnewProvider.notifier).state++;
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));

      final controller = container.read(timelineControllerProvider(_roomId));
      expect(controller, isNot(same(before)));
      expectOnScreen(tester, n);
      expect(find.byKey(const Key('jump_to_latest')), findsOneWidget);
      expect(client.calls.where((c) => c.startsWith('read')), isEmpty);
    });
  }

  testWidgets('goes on at the lower end of a stretch of history', (
    tester,
  ) async {
    final before = await pump(tester);
    await jump(tester, 700);
    server.offline = true;
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    for (var i = 0; i < 5; i++) {
      position.jumpTo(position.minScrollExtent);
      await settle(tester, 5);
    }
    expect(before.reachesNewest, isFalse);
    server.offline = false;
    container.read(roomsLoadedAnewProvider.notifier).state++;
    await settle(tester);

    final after = container.read(timelineControllerProvider(_roomId));
    expect(after.reachesNewest, isFalse);
  });

  testWidgets('does not go on at a message of somebody ignored', (
    tester,
  ) async {
    server.special[700] = {'sender': '@eve:example.org'};
    await pump(tester);
    await jump(tester, 700);
    server.gone = 700;
    client.accountData['m.ignored_user_list'] = BasicEvent(
      type: 'm.ignored_user_list',
      content: {
        'ignored_users': {'@eve:example.org': <String, Object?>{}},
      },
    );
    container.read(roomsLoadedAnewProvider.notifier).state++;
    await settle(tester);

    final near = find.byKey(const ValueKey(r'$701')).evaluate().isNotEmpty;
    expect(near || message(699).evaluate().isNotEmpty, isTrue);
  });

  testWidgets('reads nothing when the place to go on at is gone', (
    tester,
  ) async {
    await pump(tester);
    await jump(tester, 700);
    client.rooms.single.notificationCount = 5;
    client.calls.clear();
    // All of it was written by the one ignored.
    server.gone = -1;
    client.accountData['m.ignored_user_list'] = BasicEvent(
      type: 'm.ignored_user_list',
      content: {
        'ignored_users': {'@bob:example.org': <String, Object?>{}},
      },
    );
    container.read(roomsLoadedAnewProvider.notifier).state++;
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(client.calls.where((c) => c.startsWith('read')), isEmpty);

    // Nor when another one is ignored after that.
    container.read(roomsLoadedAnewProvider.notifier).state++;
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(client.calls.where((c) => c.startsWith('read')), isEmpty);

    // Whoever clicks there looks at them.
    await tester.tapAt(const Offset(5, 300));
    await tester.pump(const Duration(seconds: 1));
    expect(client.calls.where((c) => c.startsWith('read')), hasLength(1));
  });

  testWidgets('passing the newest messages does not mark them read', (
    tester,
  ) async {
    final controller = await pump(tester);
    await jump(tester, 700);
    client.calls.clear();
    // In the newest messages, but far above the last one.
    await jump(tester, 4960);
    expect(controller.window, isNull);
    expectOnScreen(tester, 4960);
    await tester.pump(const Duration(seconds: 5));
    expect(client.calls.where((c) => c.startsWith('read')), isEmpty);
  });

  testWidgets('a deletion in a page applies to what is open', (tester) async {
    final controller = await pump(tester);
    server.special[730] = {
      'type': 'm.room.redaction',
      'redacts': r'$700',
      'content': {'redacts': r'$700'},
    };
    await jump(tester, 700);
    while (controller.items.whereType<MessageItem>().every(
      (item) => item.key != r'$740',
    )) {
      await tester.runAsync(controller.loadNewer);
    }
    expect(itemOf(controller, 700).original.redacted, isTrue);
  });

  testWidgets('people come with the history they wrote in', (tester) async {
    final controller = await pump(tester);
    await jump(tester, 700);
    expect(
      itemOf(controller, 700).event.senderFromMemoryOrFallback.displayName,
      'Bobby',
    );
  });

  testWidgets('two lists asking for one message share the request', (
    tester,
  ) async {
    final controller = await pump(tester);
    final results = await tester.runAsync(
      () => Future.wait([
        controller.openAround(r'$700'),
        controller.openAround(r'$700'),
      ]),
    );
    expect(results, [AroundResult.opened, AroundResult.opened]);
    expect(server.requests.where((r) => r == 'context'), hasLength(1));
  });

  testWidgets('a day that starts with hidden events is found all the same', (
    tester,
  ) async {
    for (var n = 700; n < 780; n++) {
      server.special[n] = {
        'type': 'm.reaction',
        'content': <String, Object?>{},
      };
    }
    await pump(tester);
    container
        .read(highlightedEventProvider.notifier)
        .request(
          roomId: _roomId,
          eventId: r'$700',
          target: JumpTarget.dayStart,
        );
    await settle(tester);
    expectOnScreen(tester, 780);
  });

  testWidgets('a sync with a gap leaves the reader in place', (tester) async {
    server.count = 1000;
    final controller = await pump(tester);
    await jump(tester, 600);
    while (!controller.reachesNewest) {
      await tester.runAsync(controller.loadNewer);
      await tester.pump();
    }
    final window = controller.window;
    syncWithGap(1200);
    await settle(tester, 3);

    expect(controller.window, same(window));
    expectOnScreen(tester, 600);
    expect(controller.reachesNewest, isFalse);
    for (var i = 0; i < 10 && !controller.reachesNewest; i++) {
      await tester.runAsync(controller.loadNewer);
      await tester.pump();
    }
    expect(numbers(controller).first, 1199);
    expectUnbroken(controller);
  });

  testWidgets('a gap while the last page loads is closed', (tester) async {
    server.count = 1000;
    final controller = await pump(tester);
    await jump(tester, 600);
    final window = controller.window;
    var gap = false;
    server.lastPage = int.parse(
      controller.liveTimeline!.events.last.eventId.substring(1),
    );
    server.onLastPage = () {
      gap = true;
      syncWithGap(1020);
    };
    for (var i = 0; i < 20 && !gap; i++) {
      await tester.runAsync(controller.loadNewer);
      await tester.pump();
    }
    expect(gap, isTrue);
    await settle(tester, 3);
    expect(controller.window, same(window));

    for (var i = 0; i < 10 && !controller.reachesNewest; i++) {
      await tester.runAsync(controller.loadNewer);
      await tester.pump();
    }
    expect(controller.window, same(window));
    expect(numbers(controller).first, 1019);
    expectUnbroken(controller);
  });

  testWidgets('a gap keeps what history had already', (tester) async {
    server.count = 1000;
    final controller = await pump(tester);
    server.count = 1025;
    await jump(tester, 1010);
    final window = controller.window;
    expect(window, isNotNull);
    expect(controller.reachesNewest, isTrue);
    controller.setReading(Object(), reading: true);
    syncWithGap(1030, first: 1020);
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(controller.loadNewer);
      await settle(tester, 2);
    }

    expect(controller.window, same(window));
    expect(controller.reachesNewest, isTrue);
    expect(numbers(controller).first, 1029);
    expectUnbroken(controller);
  });

  testWidgets('a gap just before history is left keeps it open', (
    tester,
  ) async {
    server.count = 1000;
    final controller = await pump(tester);
    await jump(tester, 600);
    final other = Object();
    controller.setReading(other, reading: true);
    while (!controller.reachesNewest) {
      await tester.runAsync(controller.loadNewer);
      await tester.pump();
    }
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    for (var i = 0; i < 40; i++) {
      position.jumpTo(position.minScrollExtent);
      await tester.pump();
    }
    final window = controller.window;
    controller.setReading(other, reading: false);
    position.jumpTo(position.minScrollExtent + 1);
    syncWithGap(1200);
    await tester.pump();

    expect(window, isNotNull);
    expect(controller.window, same(window));
  });

  testWidgets('going back in one list ends the jump in all', (tester) async {
    final controller = await pump(tester);
    container
        .read(highlightedEventProvider.notifier)
        .request(roomId: _roomId, eventId: r'$600');
    await tester.pump();
    // The other list.
    controller.returnToNewest();
    await settle(tester);

    expect(controller.window, isNull);
    expect(container.read(highlightedEventProvider), isNull);
  });

  testWidgets('a list with newer messages below it counts as reading', (
    tester,
  ) async {
    final controller = await pump(tester);
    await jump(tester, 600);
    final other = Object();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    position.jumpTo(position.minScrollExtent);
    expect(controller.othersReading(other), isFalse);
    // Newer ones are loaded, without a scroll.
    await settle(tester);
    expect(controller.othersReading(other), isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(controller.othersReading(other), isFalse);
  });

  testWidgets('an edit from another day starts no new day', (tester) async {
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
    final months = {
      for (final item in controller.items)
        if (item is DateSeparatorItem) item.date.month,
    };
    expect(months, {1});
  });

  testWidgets('an answer without a way back is not taken for the beginning', (
    tester,
  ) async {
    server.withoutStart = true;
    final controller = await pump(tester);
    await jump(tester, 1500);
    expect(controller.window, isNull);
  });

  testWidgets('the votes of a poll with an open thread outlive the history', (
    tester,
  ) async {
    server.special[700] = {
      'type': PollEventContent.startType,
      'content': <String, Object?>{},
    };
    server.votes.add({
      'type': PollEventContent.responseType,
      'event_id': r'$vote',
      'room_id': _roomId,
      'sender': '@bob:example.org',
      'origin_server_ts': DateTime(2026, 6).millisecondsSinceEpoch,
      'content': {
        'm.relates_to': {'rel_type': 'm.reference', 'event_id': r'$700'},
      },
    });
    final controller = await pump(tester);
    await tester.runAsync(() => controller.openAround(r'$700'));
    await tester.runAsync(() => controller.loadThread(r'$700'));
    controller.showNewest();
    expect(
      controller.liveTimeline!.aggregatedEvents[r'$700']?['m.reference'],
      hasLength(1),
    );
    await settle(tester, 2);
  });

  testWidgets('leaving history at the end does not move the list', (
    tester,
  ) async {
    server.count = 1000;
    final controller = await pump(tester);
    await jump(tester, 600);
    while (!controller.reachesNewest) {
      await tester.runAsync(controller.loadNewer);
      await tester.pump();
    }
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    for (var i = 0; i < 40; i++) {
      position.jumpTo(position.minScrollExtent + 130);
      await tester.pump();
    }
    expect(controller.window, isNotNull);
    final before = tester.getRect(message(998));
    position.jumpTo(position.minScrollExtent + 100);
    await tester.pump();
    await tester.pump();

    expect(controller.window, isNull);
    expect(tester.getRect(message(998)).top, closeTo(before.top - 30, 1));
  });

  testWidgets('history stays open while another list reads in it', (
    tester,
  ) async {
    server.count = 1000;
    final controller = await pump(tester);
    await jump(tester, 600);
    final other = Object();
    controller.setReading(other, reading: true);
    while (!controller.reachesNewest) {
      await tester.runAsync(controller.loadNewer);
      await tester.pump();
    }
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    for (var i = 0; i < 40; i++) {
      position.jumpTo(position.minScrollExtent);
      await tester.pump();
    }
    expect(controller.window, isNotNull);

    // New messages push this list up all the same.
    for (var n = 1000; n < 1010; n++) {
      client.onTimelineEvent.add(sync(server.event(n)));
      await settle(tester, 3);
    }
    expect(controller.window, isNotNull);
    expectOnScreen(tester, 1009);

    controller.setReading(other, reading: false);
    position.jumpTo(position.minScrollExtent + 1);
    await settle(tester, 3);
    expect(controller.window, isNull);
  });

  testWidgets('many reactions are one redraw', (tester) async {
    server.reactions[700] = [
      for (var i = 0; i < 50; i++)
        {...reaction(700, sender: '@u$i:example.org'), 'event_id': '\$r$i'},
    ];
    final controller = await pump(tester);
    var redraws = 0;
    controller.addListener(() => redraws++);
    await jump(tester, 700);
    expect(itemOf(controller, 700).reactions.single.count, 50);
    expect(redraws, lessThan(40));
  });

  testWidgets('an edit is known after the history is closed', (tester) async {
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
    final original = itemOf(controller, 700).original;
    controller.showNewest();
    await tester.pump();
    final timeline = controller.timelineOf(r'$700')!;
    expect(original.getDisplayEvent(timeline).body, 'corrected');
  });
}
