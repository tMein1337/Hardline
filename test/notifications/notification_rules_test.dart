// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/notifications/notification_rules.dart';
import 'package:matrix/matrix.dart' hide Visibility;

import '../support/fake_matrix.dart';

const _room = '!room:example.org';

void main() {
  late FakeMatrixClient client;
  late ProviderContainer container;
  late NotificationRules rules;

  setUp(() {
    client = FakeMatrixClient();
    client.addRoom(_room, name: 'Lobby');
    container = ProviderContainer(
      overrides: [clientProvider.overrideWithValue(client)],
    );
    addTearDown(container.dispose);
    rules = container.read(notificationRulesProvider);
  });

  RoomNotifyLevel level() {
    container.invalidate(roomNotifyLevelProvider(_room));
    return container.read(roomNotifyLevelProvider(_room));
  }

  group('room levels', () {
    test('a room with no rule of its own notifies for everything', () {
      expect(level(), RoomNotifyLevel.all);
    });

    test('mentions only is a room rule without actions', () async {
      await rules.setRoomLevel(_room, RoomNotifyLevel.mentions);
      expect(client.calls, ['pushrule set room $_room']);
      expect(level(), RoomNotifyLevel.mentions);
    });

    test('off is an override rule, and replaces mentions only', () async {
      await rules.setRoomLevel(_room, RoomNotifyLevel.mentions);
      client.calls.clear();
      await rules.setRoomLevel(_room, RoomNotifyLevel.off);
      expect(client.calls, [
        'pushrule delete room $_room',
        'pushrule set override $_room',
      ]);
      expect(level(), RoomNotifyLevel.off);
      // And the evaluator the SDK notifies with agrees.
      final override = client.globalPushRules!.override!.single;
      expect(override.conditions!.single.pattern, _room);
    });

    test('back to all removes the rule again', () async {
      await rules.setRoomLevel(_room, RoomNotifyLevel.off);
      client.calls.clear();
      await rules.setRoomLevel(_room, RoomNotifyLevel.all);
      expect(client.calls, ['pushrule delete override $_room']);
      expect(level(), RoomNotifyLevel.all);
    });

    test('choosing the level it already has sends nothing', () async {
      await rules.setRoomLevel(_room, RoomNotifyLevel.all);
      expect(client.calls, isEmpty);
    });

    test('a refusal leaves the level where it was', () async {
      client.refuse['pushrule'] = FakeMatrixClient.forbidden();
      await expectLater(
        rules.setRoomLevel(_room, RoomNotifyLevel.off),
        throwsA(isA<MatrixException>()),
      );
      expect(level(), RoomNotifyLevel.all);
    });
  });

  group('keywords', () {
    test('the server\'s own content rules are not keywords', () {
      client.pushRules({
        'content': [
          {
            'rule_id': '.m.rule.contains_user_name',
            'pattern': 'me',
            'default': true,
            'enabled': true,
            'actions': ['notify'],
          },
        ],
      });
      expect(container.read(notificationKeywordsProvider), isEmpty);
    });

    test('adding one writes a content rule that highlights', () async {
      expect(await rules.addKeyword('  deploy '), isTrue);
      expect(client.calls, ['pushrule set content deploy']);
      final rule = client.globalPushRules!.content!.single;
      expect(rule.pattern, 'deploy');
      expect(rule.actions, kKeywordActions);
      expect(container.read(notificationKeywordsProvider), [
        const NotificationKeyword(word: 'deploy', enabled: true),
      ]);
    });

    test('a keyword twice, or nothing at all, is not sent', () async {
      await rules.addKeyword('deploy');
      client.calls.clear();
      expect(await rules.addKeyword('Deploy'), isFalse);
      expect(await rules.addKeyword(' * '), isFalse);
      expect(client.calls, isEmpty);
    });

    test('wildcards are taken out', () {
      expect(normalizeKeyword('rel*ease?'), 'release');
      expect(normalizeKeyword('[x]'), 'x');
    });

    test('pausing and removing', () async {
      await rules.addKeyword('deploy');
      await rules.setKeywordEnabled('deploy', false);
      expect(
        container.read(notificationKeywordsProvider).single.enabled,
        isFalse,
      );
      await rules.removeKeyword('deploy');
      expect(container.read(notificationKeywordsProvider), isEmpty);
      expect(client.calls, [
        'pushrule set content deploy',
        'pushrule disable content deploy',
        'pushrule delete content deploy',
      ]);
    });
  });
}
