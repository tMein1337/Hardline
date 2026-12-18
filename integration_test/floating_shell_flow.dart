// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/shell/floating/floating_shell.dart';
import 'package:hardline/features/shell/floating/shell_prefs.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/spaces/space_summary.dart';
import 'package:hardline/theme/app_layout.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/fake_matrix.dart';
import 'support/fakes.dart';

// The floating layouts in the real window: the dock coming out under a real
// pointer after its delay, the space name holding it open, the side card and
// its tabs. Against a `FakeMatrixClient`; the widget tests in `test/shell/`
// cover the rules, this covers whether they survive real hover timing and a
// real window size.

const _space = '!space:example.org';
const _room = '!room:example.org';
const _loose = '!loose:example.org';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  requireOwnDesktop();

  final theme = buildThemeData(
    AppPalettes.dark,
    AppMetrics.standard,
    floating: true,
  );
  late FakeMatrixClient client;

  setUp(() {
    client = FakeMatrixClient();
    client.addRoom(_space, name: 'Games', space: true);
    client.addRoom(_room, name: 'Lobby');
    client.child(_space, _room);
    client.addRoom(_loose, name: 'Loose ends');
  });

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    AppLayout layout = AppLayout.simple,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
        ],
        child: MaterialApp(
          theme: theme,
          home: Scaffold(body: FloatingShell(layout: layout)),
        ),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(FloatingShell)),
    );
    // "Other rooms" has no overview, which keeps the base plate quiet.
    container.read(selectedSpaceIdProvider.notifier).select(kOtherRoomsId);
    await tester.pumpAndSettle();
    return container;
  }

  double dockOpacity(WidgetTester tester) => tester
      .widget<Opacity>(
        find
            .ancestor(
              of: find.byKey(const Key('dock_pin')),
              matching: find.byType(Opacity),
            )
            .first,
      )
      .opacity;

  testWidgets('resting on the left edge brings the dock out', (tester) async {
    await pump(tester);
    expect(dockOpacity(tester), 0);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    final shell = tester.getRect(find.byType(FloatingShell));
    await mouse.addPointer(
      location: Offset(shell.left + kDockHoverStripWidth / 2, shell.center.dy),
    );
    await tester.pump();

    // Not at once: passing the edge on the way somewhere else must not throw
    // a card into the way.
    await tester.pump(const Duration(milliseconds: 150));
    expect(dockOpacity(tester), 0);
    await tester.pump(kDockOpenDelay);
    await tester.pumpAndSettle();
    expect(dockOpacity(tester), 1);

    // Into the dock and out over the conversation: it goes away again.
    await mouse.moveTo(tester.getCenter(find.byKey(const Key('dock_pin'))));
    await tester.pump();
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    await mouse.moveTo(Offset(size.width / 2, size.height / 2));
    await tester.pump(kDockCloseDelay);
    await tester.pumpAndSettle();
    expect(dockOpacity(tester), 0);
  });

  testWidgets('the space name opens the dock until clicked again', (
    tester,
  ) async {
    final container = await pump(tester);
    await tester.tap(find.byKey(const Key('room_card_space_name')));
    await tester.pumpAndSettle();
    expect(dockOpacity(tester), 1);

    await tester.tap(find.byKey(const Key('dock_$_space')));
    await tester.pumpAndSettle();
    expect(container.read(selectedSpaceIdProvider), _space);
    expect(find.text('Lobby'), findsOneWidget);
    expect(dockOpacity(tester), 1);

    await tester.tap(find.byKey(const Key('room_card_space_name')));
    await tester.pumpAndSettle();
    expect(dockOpacity(tester), 0);
  });

  testWidgets('Information-rich shows a second side card with the other tab', (
    tester,
  ) async {
    final container = await pump(tester, layout: AppLayout.informationRich);
    await container.read(shellPrefsProvider.notifier).toggleSideCard();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('side_card')), findsOneWidget);
    expect(find.byKey(const Key('side_card_second')), findsOneWidget);

    // Five tabs no longer fit the card's width: the row scrolls.
    await tester.ensureVisible(find.byKey(const Key('side_tab_1_activity')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('side_tab_1_activity')));
    await tester.pumpAndSettle();
    final prefs = container.read(shellPrefsProvider);
    expect(prefs.sideTab, SideTab.activity);
    expect(prefs.secondTab, SideTab.members);
  });
}
