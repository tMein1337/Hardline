// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/composer_target.dart';
import 'package:hardline/features/chat/widgets/emoji_picker.dart';
import 'package:hardline/features/chat/widgets/message_actions.dart';
import 'package:hardline/features/chat/widgets/message_tile.dart';
import 'package:hardline/features/common/context_card.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

void main() {
  late FakeMatrixClient client;
  late Room room;
  final copied = <String>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    client = FakeMatrixClient();
    room = client.addRoom('!a:example.org');
    copied.clear();
  });

  Event message({
    String body = 'hello there everybody',
    String? html,
    String sender = '@alice:example.org',
    EventStatus status = EventStatus.synced,
    List<String> mentions = const [],
  }) => Event(
    content: {
      'm.mentions': {
        'user_ids': [for (final name in mentions) '@$name:example.org'],
      },
      'msgtype': MessageTypes.Text,
      'body': body,
      if (html != null) ...{
        'format': 'org.matrix.custom.html',
        'formatted_body': html,
      },
    },
    type: EventTypes.Message,
    eventId: r'$1',
    senderId: sender,
    originServerTs: DateTime(2026),
    room: room,
    status: status,
  );

  late ProviderContainer container;

  Future<void> pump(
    WidgetTester tester,
    Event event, {
    bool edited = false,
  }) async {
    // As in a running app, where a text that loses the focus loses its
    // selection.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    container = ProviderContainer(
      overrides: [
        clientProvider.overrideWithValue(client),
        prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: MessageTile(
                event: event,
                showHeader: true,
                edited: edited,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Held long enough for a recognizer that acts on the press to do so.
  Future<void> rightClick(WidgetTester tester, Offset at) async {
    final gesture = await tester.startGesture(
      at,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.up();
    await tester.pumpAndSettle();
    await gesture.removePointer();
    await tester.pumpAndSettle();
  }

  Offset textAt(WidgetTester tester, String text, {double dx = 12}) =>
      tester.getTopLeft(find.textContaining(text, findRichText: true).first) +
      Offset(dx, 8);

  final menu = find.byKey(const Key('message_menu'));

  List<String> labels(WidgetTester tester) => [
    for (final row in tester.widgetList<ContextMenuRow>(
      find.byType(ContextMenuRow),
    ))
      row.action.label,
  ];

  for (final (name, html) in [
    ('plain', null),
    ('formatted', '<b>hello</b> there everybody'),
  ]) {
    group('$name text', () {
      testWidgets(
        'opens the menu at the mouse, and no other',
        (tester) async {
          await pump(tester, message(html: html));
          final at = textAt(tester, 'hello');
          await rightClick(tester, at);

          expect(menu, findsOneWidget);
          expect(tester.getTopLeft(menu), at);
          expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
          expect(labels(tester), [
            'Add reaction',
            'Reply',
            'Reply in thread',
            'Copy text',
            'Forward',
            'Copy link',
            'View source',
            'Report…',
          ]);
        },
        variant: TargetPlatformVariant.desktop(),
      );

      testWidgets(
        'offers to copy what is selected',
        (tester) async {
          await pump(tester, message(html: html));
          final at = textAt(tester, 'hello');
          await tester.tapAt(at, kind: PointerDeviceKind.mouse);
          await tester.pump(const Duration(milliseconds: 50));
          await tester.tapAt(at, kind: PointerDeviceKind.mouse);
          await tester.pumpAndSettle();
          await rightClick(tester, at);

          expect(labels(tester).first, 'Copy selection');
          await tester.tap(find.text('Copy selection'));
          await tester.pumpAndSettle();
          expect(copied, ['hello']);
          expect(menu, findsNothing);

          // Opening the menu took the selection away.
          await rightClick(tester, at);
          expect(labels(tester).first, 'Add reaction');
        },
        variant: TargetPlatformVariant.desktop(),
      );
    });
  }

  Future<void> selectAll(WidgetTester tester, String text) async {
    await tester.tapAt(textAt(tester, text), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  testWidgets('a mention in the selection is copied by name', (tester) async {
    await pump(tester, message(body: 'ask @bob about it', mentions: ['bob']));
    await selectAll(tester, 'ask');
    // Hovering rebuilds the message, which must not lose the selection.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.moveTo(const Offset(700, 30));
    await tester.pumpAndSettle();
    await mouse.moveTo(const Offset(700, 800));
    await tester.pumpAndSettle();
    await mouse.removePointer();
    // Beside the text, which takes the focus off it.
    await rightClick(tester, const Offset(700, 30));
    await tester.tap(find.text('Copy selection'));
    await tester.pumpAndSettle();

    expect(copied, ['ask @bob about it']);
  });

  testWidgets('blocks are copied on lines of their own', (tester) async {
    await pump(
      tester,
      message(
        html:
            '<p>First <b>line</b></p><p>Second</p>'
            '<ul><li>one</li><li>two</li></ul>'
            '<table><tr><td>a</td><td>b</td></tr>'
            '<tr><td>c</td><td>d</td></tr></table>',
      ),
      edited: true,
    );
    await selectAll(tester, 'First');
    await rightClick(tester, textAt(tester, 'First'));
    await tester.tap(find.text('Copy selection'));
    await tester.pumpAndSettle();

    expect(copied, ['First line\nSecond\n• one\n• two\na b\nc d']);
  });

  for (final (name, html) in [
    ('plain', null),
    ('formatted', '<a href="https://example.org">https://example.org</a>'),
  ]) {
    testWidgets(
      'a link in $name text keeps its own menu',
      (tester) async {
        await pump(tester, message(body: 'https://example.org', html: html));
        await rightClick(tester, textAt(tester, 'https://example.org'));

        expect(menu, findsNothing);
        expect(find.byKey(const Key('link_menu_open')), findsOneWidget);
        expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      },
      variant: TargetPlatformVariant.desktop(),
    );
  }

  testWidgets('the sender keeps their own menu', (tester) async {
    await pump(tester, message());
    await rightClick(tester, textAt(tester, 'Alice'));

    expect(menu, findsNothing);
    expect(find.byType(ContextCardSurface), findsOneWidget);
  });

  testWidgets('beside the text it opens too, and Reply answers', (
    tester,
  ) async {
    final event = message();
    await pump(tester, event);
    await rightClick(tester, const Offset(700, 30));
    await tester.tap(find.byKey(const Key('message_menu_reply')));
    await tester.pumpAndSettle();

    expect(menu, findsNothing);
    expect(
      container.read(composerTargetsProvider)[room.id]?.event.eventId,
      event.eventId,
    );
  });

  testWidgets('the message stays highlighted without its bar', (tester) async {
    await pump(tester, message());
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(700, 30));
    await tester.pump();
    expect(find.byType(MessageActionBar), findsOneWidget);

    await tester.tapAt(
      const Offset(700, 30),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(find.byType(MessageActionBar), findsNothing);

    Color? wash() {
      final row = tester.widget<AnimatedContainer>(
        find
            .descendant(
              of: find.byType(MessageTile),
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      return (row.decoration as ShapeDecoration?)?.color;
    }

    expect(wash(), AppPalettes.dark.messageHover);
  });

  testWidgets('one of our own offers Edit, with Delete at the end', (
    tester,
  ) async {
    await pump(tester, message(sender: client.me));
    await rightClick(tester, textAt(tester, 'hello'));

    expect(labels(tester), contains('Edit'));
    expect(labels(tester).last, 'Delete');
  });

  testWidgets('one still being sent offers only what needs no id', (
    tester,
  ) async {
    await pump(tester, message(status: EventStatus.sending));
    await rightClick(tester, textAt(tester, 'hello'));

    expect(labels(tester), isNot(contains('Reply')));
    expect(labels(tester), isNot(contains('Copy link')));
    expect(labels(tester), contains('Copy text'));
  });

  Future<Rect> pickerFor(WidgetTester tester, Offset at) async {
    await pump(tester, message());
    await rightClick(tester, at);
    await tester.tap(find.byKey(const Key('message_menu_react')));
    await tester.pumpAndSettle();
    return tester.getRect(find.byType(EmojiPicker));
  }

  testWidgets('Add reaction opens the picker where the menu was', (
    tester,
  ) async {
    const at = Offset(500, 30);
    expect((await pickerFor(tester, at)).topLeft, at);
  });

  testWidgets('at the right edge the picker opens to the left, as the menu', (
    tester,
  ) async {
    const at = Offset(1100, 30);
    expect((await pickerFor(tester, at)).topRight, at);
  });
}
