// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/spaces/widgets/space_home.dart';
import 'package:hardline/l10n/l10n.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart' show MatrixException;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _space = '!space:x';
const _room = '!room:x';

void main() {
  late FakeMatrixClient client;

  setUp(() {
    client = FakeMatrixClient();
    client.addRoom(_space, name: 'Space', space: true);
  });

  Future<void> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        clientProvider.overrideWithValue(client),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildThemeData(
            AppPalettes.dark,
            AppMetrics.standard,
            floating: true,
          ),
          home: const Scaffold(body: SpaceRoomsList(spaceId: _space)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // The hierarchy is fetched once and kept, so its joined flag went stale
  // when the room was joined anywhere but on this row.
  testWidgets('a room joined elsewhere stops offering Join', (tester) async {
    client.hierarchyPages[_space] = [
      [FakeMatrixClient.summary(_room, name: 'Room')],
    ];
    await pump(tester);
    expect(find.byKey(const Key('space_join_$_room')), findsOneWidget);

    client.addRoom(_room, name: 'Room');
    client.synced();
    // Past the sync tick's debounce, which is a timer pumpAndSettle does not
    // wait for.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('space_join_$_room')), findsNothing);
    expect(client.calls.where((c) => c.startsWith('hierarchy')), hasLength(1));
  });

  // The provider keeps a failure like a result: without a way to ask again
  // one dropped request lasted until the app restarted.
  testWidgets('a failed read can be asked again', (tester) async {
    client.refuse['hierarchy'] = MatrixException.fromJson({
      'errcode': 'M_UNKNOWN',
      'error': 'down',
    });
    client.hierarchyPages[_space] = [
      [FakeMatrixClient.summary(_room, name: 'Room')],
    ];
    await pump(tester);
    expect(find.text(l10n.couldNotReadWhatSpace), findsOneWidget);

    client.refuse.remove('hierarchy');
    await tester.tap(find.text(l10n.tryAgain));
    await tester.pumpAndSettle();

    expect(find.text(l10n.couldNotReadWhatSpace), findsNothing);
    expect(find.byKey(const Key('space_join_$_room')), findsOneWidget);
  });
}
