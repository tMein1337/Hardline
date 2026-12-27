// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/activity/activity_prefs_controller.dart';
import 'package:hardline/features/activity/activity_providers.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _room = '!room:example.org';
const _friend = '@friend:example.org';

void main() {
  test(
    'what was read on another device leaves, one timeline at a time',
    () async {
      final client = FakeMatrixClient()
        ..addRoom(_room, name: 'General', members: [_friend]);
      final room = client.getRoomById(_room)!;
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(c.dispose);
      c.read(activityPrefsProvider.notifier).follow(_friend);
      c.listen(followedMessagesProvider, (_, _) {});

      final now = DateTime.now();
      Event message(String id, int minutesAgo, {String? thread}) => Event(
        content: {
          'msgtype': 'm.text',
          'body': id,
          if (thread != null)
            'm.relates_to': {'rel_type': 'm.thread', 'event_id': thread},
        },
        type: EventTypes.Message,
        eventId: id,
        senderId: _friend,
        originServerTs: now.subtract(Duration(minutes: minutesAgo)),
        room: room,
      );
      final last = message(r'$thread', 3, thread: r'$root');
      room.lastEvent = last;
      client.onTimelineEvent
        ..add(message(r'$main', 5))
        ..add(last);

      Future<List<String>> shown() async {
        client.synced();
        await Future<void>.delayed(const Duration(milliseconds: 700));
        return [
          for (final m in c.read(followedMessagesProvider).items) m.eventId,
        ];
      }

      LatestReceiptStateForTimeline read(String id) =>
          LatestReceiptStateForTimeline.empty()
            ..ownPublic = LatestReceiptStateData(
              id,
              now.millisecondsSinceEpoch,
            );

      expect(await shown(), [r'$thread', r'$main']);

      room.receiptState = LatestReceiptState(
        global: LatestReceiptStateForTimeline.empty(),
        byThread: {r'$root': read(r'$thread')},
      );
      expect(await shown(), [r'$main']);

      room.receiptState.mainThread = read(r'$main');
      expect(await shown(), isEmpty);
    },
  );
}
