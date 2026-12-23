// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/settings/encryption/sign_out_keys_dialog.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/encryption/cross_signing.dart';
import 'package:matrix/encryption/utils/stored_inbound_group_session.dart';
import 'package:matrix/matrix.dart';

import '../support/fake_matrix.dart';

class _Client extends FakeMatrixClient {
  _Client({
    int waiting = 0,
    this.open = true,
    this.backup = true,
    this.crossSigning = true,
  }) {
    for (var i = 0; i < waiting; i++) {
      queue.add('$i');
    }
  }

  final queue = <String>{};

  /// Whether the server still knows the session.
  bool logged = true;

  @override
  bool isLogged() => logged;

  /// Whether the server takes the keys.
  bool online = false;

  /// Whether this session can open the backup, and whether there is one.
  final bool open;
  final bool backup;
  final bool crossSigning;

  @override
  late final Encryption encryption = _Encryption(_Keys(this));

  @override
  late final DatabaseApi database = _Database(this);
}

class _Encryption extends Fake implements Encryption {
  _Encryption(this.keyManager);

  @override
  final _Keys keyManager;

  @override
  late final CrossSigning crossSigning = _CrossSigning(keyManager.client);
}

class _CrossSigning extends Fake implements CrossSigning {
  _CrossSigning(this._client);

  final _Client _client;

  @override
  bool get enabled => _client.crossSigning;
}

class _Keys extends Fake implements KeyManager {
  _Keys(this.client);

  @override
  final _Client client;

  @override
  bool get enabled => client.backup;

  @override
  Future<bool> isCached() async => client.open;

  @override
  Future<void> uploadInboundGroupSessions({
    bool skipIfInProgress = false,
  }) async {
    if (client.online && client.open || !client.logged) client.queue.clear();
  }
}

class _Database extends Fake implements DatabaseApi {
  _Database(this.client);

  final _Client client;

  @override
  Future<List<StoredInboundGroupSession>>
  getInboundGroupSessionsToUpload() async => [
    for (final id in client.queue)
      StoredInboundGroupSession(
        roomId: '!r:example.org',
        sessionId: id,
        pickle: '',
        content: '{}',
        indexes: '{}',
        allowedAtIndex: '{}',
        senderKey: '',
        senderClaimedKeys: '{}',
      ),
  ];
}

void main() {
  late List<bool> answers;

  setUp(() => answers = []);

  Future<void> ask(
    WidgetTester tester,
    Client client, {
    Future<bool>? gathering,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => answers.add(
                  await confirmKeysFrom(context, gather: (_) => gathering)(
                    client,
                  ),
                ),
                child: const Text('ask'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ask'));
    if (gathering == null) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
    }
  }

  testWidgets('waits for keys from elsewhere, and can be cancelled', (
    tester,
  ) async {
    final gathering = Completer<bool>();
    await ask(tester, _Client(), gathering: gathering.future);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(answers, isEmpty);
    gathering.complete(true);
    await tester.pumpAndSettle();
    expect(answers, [true]);
    expect(find.byType(AlertDialog), findsNothing);

    await ask(tester, _Client(), gathering: Completer<bool>().future);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(answers, [true, false]);
  });

  testWidgets('asks when keys from elsewhere could not be had', (tester) async {
    await ask(tester, _Client(), gathering: Future.value(false));
    await tester.pumpAndSettle();
    expect(find.text('Not all keys are backed up'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sign_out_keys_again')));
    await tester.pumpAndSettle();
    expect(answers, isEmpty);
    expect(find.text('Not all keys are backed up'), findsOneWidget);
    await tester.tap(find.text('Log out anyway'));
    await tester.pumpAndSettle();
    expect(answers, [true]);
  });

  testWidgets('nothing to back up asks nothing', (tester) async {
    await ask(tester, _Client());
    expect(answers, [true]);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('goes on by itself when the keys were sent', (tester) async {
    await ask(tester, _Client(waiting: 3)..online = true);
    expect(answers, [true]);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('warns when the server does not take them, and tries again', (
    tester,
  ) async {
    final client = _Client(waiting: 3);
    await ask(tester, client);
    expect(answers, isEmpty);
    expect(find.text('Not all keys are backed up'), findsOneWidget);

    client.online = true;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(answers, [true]);
  });

  testWidgets('cancel stays signed in, log out anyway does not', (
    tester,
  ) async {
    await ask(tester, _Client(waiting: 3));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(answers, [false]);

    await tester.tap(find.text('ask'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log out anyway'));
    await tester.pumpAndSettle();
    expect(answers, [false, true]);
  });

  testWidgets('asks for the recovery key when the backup is locked', (
    tester,
  ) async {
    await ask(tester, _Client(waiting: 3, open: false));
    expect(find.text('Your keys are not backed up'), findsOneWidget);
    expect(find.text('Recovery key'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('offers only the export without a backup', (tester) async {
    await ask(tester, _Client(waiting: 3, open: false, backup: false));
    expect(find.text('Export keys'), findsOneWidget);
    expect(find.text('Recovery key'), findsNothing);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('asks for no recovery key without cross-signing', (tester) async {
    await ask(tester, _Client(waiting: 3, open: false, crossSigning: false));
    expect(find.text('Export keys'), findsOneWidget);
    expect(find.text('Recovery key'), findsNothing);
  });

  testWidgets('does not take deleted keys for saved ones', (tester) async {
    await ask(tester, _Client(waiting: 3)..logged = false);
    expect(answers, isEmpty);
    expect(find.text('Log out anyway'), findsOneWidget);
    expect(find.text('Export keys'), findsNothing);
  });

  testWidgets('fits a phone', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await ask(tester, _Client(waiting: 3, open: false));
    expect(tester.takeException(), isNull);
    expect(find.text('Log out anyway').hitTestable(), findsOneWidget);
    expect(find.text('Recovery key').hitTestable(), findsOneWidget);
  });
}
