// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/composer_target.dart';
import 'package:hardline/features/chat/message_grouping.dart';
import 'package:hardline/features/chat/message_item.dart';
import 'package:hardline/features/chat/threads/thread_summary.dart';
import 'package:hardline/features/chat/widgets/message_actions.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
// ignore: implementation_imports
import 'package:matrix/src/models/timeline_chunk.dart';

import '../support/fake_matrix.dart';

void main() {
  late FakeMatrixClient client;
  late Room room;
  final timelines = <Timeline>[];

  setUp(() {
    client = FakeMatrixClient();
    room = client.addRoom('!a:example.org');
  });

  tearDown(() {
    for (final timeline in timelines) {
      timeline.cancelSubscriptions();
    }
    timelines.clear();
  });

  final t0 = DateTime(2026, 12, 13, 12);

  Event message(
    String id,
    int minute, {
    String sender = '@alice:example.org',
    String? thread,
    Map<String, Object?>? unsigned,
  }) => Event(
    content: {
      'msgtype': MessageTypes.Text,
      'body': 'text of $id',
      if (thread != null)
        'm.relates_to': {
          'rel_type': RelationshipTypes.thread,
          'event_id': thread,
          'is_falling_back': true,
          'm.in_reply_to': {'event_id': thread},
        },
    },
    type: EventTypes.Message,
    eventId: id,
    senderId: sender,
    originServerTs: t0.add(Duration(minutes: minute)),
    unsigned: unsigned,
    room: room,
  );

  /// Newest first, as `Timeline.events` is.
  Timeline timelineOf(List<Event> events) {
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: events),
    );
    timelines.add(timeline);
    return timeline;
  }

  group('room list', () {
    test('leaves messages in a thread out and sums them up on the root', () {
      final timeline = timelineOf([
        message(r'$r2', 3, sender: '@me:example.org', thread: r'$root'),
        message(r'$after', 2),
        message(r'$r1', 1, sender: '@bob:example.org', thread: r'$root'),
        message(r'$root', 0),
      ]);

      final items = buildTimelineItems(timeline).whereType<MessageItem>();
      expect(items.map((item) => item.key), [r'$after', r'$root']);

      final root = items.last;
      expect(root.thread?.count, 2);
      expect(root.thread?.latest?.eventId, r'$r2');
      expect(root.thread?.participated, isTrue);
      expect(items.first.thread, isNull);
    });

    test('counts replies seen after the server summed the thread up', () {
      final root = message(
        r'$root',
        0,
        unsigned: {
          'm.relations': {
            'm.thread': {
              'count': 5,
              'current_user_participated': false,
              'latest_event': {
                'type': EventTypes.Message,
                'event_id': r'$r5',
                'sender': '@bob:example.org',
                'origin_server_ts': t0
                    .add(const Duration(minutes: 5))
                    .millisecondsSinceEpoch,
                'content': {'msgtype': MessageTypes.Text, 'body': 'five'},
              },
            },
          },
        },
      );
      final timeline = timelineOf([message(r'$r6', 6, thread: r'$root'), root]);

      final summary = threadSummaryOf(root, timeline);
      expect(summary?.count, 6);
      expect(summary?.latest?.eventId, r'$r6');
    });

    test('a message nobody answered in a thread has no summary', () {
      final root = message(r'$root', 0);
      expect(threadSummaryOf(root, timelineOf([root])), isNull);
    });

    test('a fallback reply is not drawn as a reply', () {
      final reply = message(r'$r1', 1, thread: r'$root');
      expect(reply.inReplyToEventId(includingFallback: false), isNull);
      expect(threadRootIdOf(reply), r'$root');
    });
  });

  group('thread view', () {
    test('lists the root last and the replies newest first', () {
      final root = message(r'$root', 0);
      final timeline = timelineOf([
        message(r'$r2', 2, thread: r'$root'),
        message(r'$other', 1, sender: '@bob:example.org'),
        message(r'$r1', 1, thread: r'$root'),
        root,
      ]);

      final items = buildThreadItems(
        timeline,
        root,
      ).whereType<MessageItem>().toList();
      expect(items.map((item) => item.key), [r'$r2', r'$r1', r'$root']);
      // The first reply comes from the root's sender within the grouping
      // window, and still gets its own header.
      expect(items[1].showHeader, isTrue);
      expect(items.last.showHeader, isTrue);
      expect(items.first.showHeader, isFalse);
    });
  });

  test('a thread keeps its composer apart from the room', () {
    expect(composerScopeKey('!a:x'), '!a:x');
    expect(
      composerScopeKey('!a:x', threadRootId: r'$root'),
      isNot(composerScopeKey('!a:x')),
    );
  });

  group('hover bar', () {
    Future<void> pump(WidgetTester tester, Event event, {String? thread}) {
      final bar = MessageActionBar(original: event, shown: event);
      return tester.pumpWidget(
        ProviderScope(
          // The bar asks the room whether the message is pinned.
          overrides: [clientProvider.overrideWithValue(event.room.client)],
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: Scaffold(
              body: Center(
                child: thread == null
                    ? bar
                    : ComposerScope(threadRootId: thread, child: bar),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('offers a thread on a message in the room', (tester) async {
      await pump(tester, message(r'$1', 0));
      expect(find.byKey(const Key('message_action_thread')), findsOneWidget);
    });

    testWidgets('offers none inside a thread', (tester) async {
      await pump(tester, message(r'$1', 0), thread: r'$root');
      expect(find.byKey(const Key('message_action_thread')), findsNothing);
    });

    testWidgets('replies inside a thread go to its composer', (tester) async {
      final event = message(r'$r1', 1, thread: r'$root');
      await pump(tester, event, thread: r'$root');
      await tester.tap(find.byKey(const Key('message_action_reply')));
      await tester.pump();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(MessageActionBar)),
      );
      final targets = container.read(composerTargetsProvider);
      expect(targets.keys, [
        composerScopeKey('!a:example.org', threadRootId: r'$root'),
      ]);
    });
  });
}
