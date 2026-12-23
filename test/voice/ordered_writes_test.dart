// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/ordered_writes.dart';

void main() {
  late OrderedWrites writes;
  late List<String> sent;

  setUp(() {
    writes = OrderedWrites(patience: const Duration(milliseconds: 20));
    sent = [];
  });

  Future<void> write(String what, {String room = 'a', Future<void>? until}) =>
      writes.run(room, () async {
        sent.add(what);
        await until;
      });

  test('a write waits for the one before it', () async {
    final slow = Completer<void>();
    unawaited(write('publish', until: slow.future));
    unawaited(write('withdraw'));
    await pumpEventQueue();
    expect(sent, ['publish']);

    slow.complete();
    await pumpEventQueue();
    expect(sent, ['publish', 'withdraw']);
  });

  test('other rooms do not wait', () async {
    unawaited(write('publish', until: Completer<void>().future));
    await write('elsewhere', room: 'b');
    expect(sent, ['publish', 'elsewhere']);
  });

  test('a stuck one is overtaken, and the last one sent again', () async {
    final stuck = Completer<void>();
    unawaited(write('publish', until: stuck.future));
    await write('withdraw');
    expect(sent, ['publish', 'withdraw']);

    stuck.complete();
    await pumpEventQueue();
    expect(sent, ['publish', 'withdraw', 'withdraw']);
  });

  test('settled once nothing can arrive late', () async {
    final stuck = Completer<void>();
    unawaited(write('publish', until: stuck.future));
    await write('withdraw');
    bool? stands;
    unawaited(writes.settled('a').then((value) => stands = value));
    await pumpEventQueue();
    expect(stands, isNull);

    stuck.complete();
    await pumpEventQueue();
    expect(stands, isTrue);
  });

  test('a repeat that fails leaves it in doubt', () async {
    final stuck = Completer<void>();
    unawaited(write('publish', until: stuck.future));
    var tries = 0;
    await writes.run('a', () async {
      if (++tries == 2) throw 'offline';
    });
    final settled = writes.settled('a');
    stuck.complete();
    expect(await settled, isFalse);
  });

  test('only the last one is sent again', () async {
    final stuck = Completer<void>();
    unawaited(write('publish', until: stuck.future));
    await write('withdraw');
    await write('rejoin');

    stuck.complete();
    await pumpEventQueue();
    expect(sent, ['publish', 'withdraw', 'rejoin', 'rejoin']);
  });

  test('a failure does not hold up the next one', () async {
    await expectLater(
      writes.run('a', () => Future<void>.error('refused')),
      throwsA('refused'),
    );
    await write('withdraw');
    expect(sent, ['withdraw']);
  });
}
