// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/rooms/room_widgets/room_widgets.dart';

void main() {
  test('an emptied state event is no widget', () {
    expect(RoomWidget.fromState('x', const {}), isNull);
    expect(RoomWidget.fromState('x', const {'type': 'm.custom'}), isNull);
  });

  test('a Jitsi widget opens straight on its server', () {
    final widget = RoomWidget.fromState('jitsi_1', {
      'type': 'jitsi',
      'url': r'https://app.element.io/jitsi.html#conferenceDomain=$domain',
      'data': {
        'domain': 'meet.example.org',
        'conferenceId': 'RoomAbc',
        'isAudioOnly': true,
      },
    })!;
    expect(widget.isJitsi, isTrue);
    expect(widget.label, 'Jitsi conference');
    final uri = widget.launchUri(
      userId: '@alice:example.org',
      roomId: '!r:example.org',
      displayName: 'Alice "A" M',
    )!;
    expect(uri.host, 'meet.example.org');
    expect(uri.path, '/RoomAbc');
    expect(uri.fragment, contains('userInfo.displayName='));
    expect(uri.fragment, contains('config.startAudioOnly=true'));
    expect(Uri.decodeComponent(uri.fragment), contains('"Alice A M"'));
  });

  test('a Jitsi domain with a path in it is not trusted', () {
    final widget = RoomWidget.fromState('j', {
      'type': 'm.jitsi',
      'url': 'https://example.org',
      'data': {'domain': 'evil.org/x?', 'conferenceId': 'a'},
    })!;
    expect(widget.jitsiConference, isNull);
  });

  test('placeholders are filled in and escaped', () {
    final widget = RoomWidget.fromState('w', {
      'type': 'm.custom',
      'name': 'Pad',
      'url':
          r'https://pad.example.org/p/$padName?user=$matrix_user_id'
          r'&room=$matrix_room_id&bad=$weird key',
      'data': {'padName': 'a b', 'weird key': 'no', 'number': 3},
    })!;
    final uri = widget.launchUri(userId: '@alice:x.org', roomId: '!r:x.org')!;
    expect(uri.path, '/p/a%20b');
    expect(uri.queryParameters['user'], '@alice:x.org');
    expect(uri.queryParameters['room'], '!r:x.org');
    expect(uri.toString(), contains(r'$weird'));
    expect(widget.label, 'Pad');
  });

  test('a widget that is told who you are says so', () {
    RoomWidget page(String url) =>
        RoomWidget.fromState('w', {'type': 'm.custom', 'url': url})!;
    expect(page(r'https://x.org/?u=$matrix_user_id').sharesIdentity, isTrue);
    expect(
      page(r'https://x.org/?n=$matrix_display_name').sharesIdentity,
      isTrue,
    );
    expect(page(r'https://x.org/?r=$matrix_room_id').sharesIdentity, isFalse);
    expect(page('https://x.org/').sharesIdentity, isFalse);
  });

  test('only web addresses are opened', () {
    final widget = RoomWidget.fromState('w', {
      'type': 'm.custom',
      'url': 'file:///etc/passwd',
    })!;
    expect(widget.launchUri(userId: '@a:b', roomId: '!c:d'), isNull);
  });

  test('a new conference id is long and random', () {
    final id = newConferenceId(Random(1));
    expect(id, startsWith('Hardline'));
    expect(id.length, 28);
    expect(newConferenceId(Random(2)), isNot(id));
  });

  test('new widgets are written the way Element writes them', () {
    final content = widgetContent(
      id: 'jitsi_1',
      type: 'jitsi',
      name: 'Call',
      url: 'https://meet.example.org/X',
      creator: '@alice:x.org',
      data: const {'domain': 'meet.example.org', 'conferenceId': 'X'},
    );
    final back = RoomWidget.fromState('jitsi_1', content)!;
    expect(back.jitsiConference, Uri.parse('https://meet.example.org/X'));
    expect(back.creator, '@alice:x.org');
  });
}
