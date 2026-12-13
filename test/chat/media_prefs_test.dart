// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/attachments/media_prefs.dart';
import 'package:matrix/matrix.dart' hide Visibility;

import '../support/fake_matrix.dart';

Event _image(Room room, Map<String, Object?> info) => Event(
  content: {
    'msgtype': MessageTypes.Image,
    'body': 'shot.png',
    'url': 'mxc://example.org/shot',
    'info': info,
  },
  type: EventTypes.Message,
  eventId: r'$image',
  senderId: '@alice:example.org',
  originServerTs: DateTime(2026),
  room: room,
);

void main() {
  late Room room;

  setUp(() => room = FakeMatrixClient().addRoom('!a:example.org'));

  test('loads on its own up to the limit', () {
    const prefs = MediaPrefs(autoLoadMb: 10);
    expect(prefs.loadsOnItsOwn(_image(room, {'size': 9 << 20})), isTrue);
    expect(prefs.loadsOnItsOwn(_image(room, {'size': 11 << 20})), isFalse);
    // No size given: small, as the timeline always assumed.
    expect(prefs.loadsOnItsOwn(_image(room, {})), isTrue);
  });

  test('a thumbnail is what counts when there is one', () {
    const prefs = MediaPrefs(autoLoadMb: 1);
    final event = _image(room, {
      'size': 40 << 20,
      'thumbnail_url': 'mxc://example.org/thumb',
      'thumbnail_info': {'size': 80 << 10},
    });
    expect(prefs.loadsOnItsOwn(event), isTrue);
  });

  test('0 MB or previews off: nothing loads on its own', () {
    final small = _image(room, {'size': 1024});
    expect(const MediaPrefs(autoLoadMb: 0).loadsOnItsOwn(small), isFalse);
    expect(const MediaPrefs(filePreviews: false).loadsOnItsOwn(small), isFalse);
  });

  test('an unreadable or out-of-range file falls back', () {
    expect(MediaPrefs.fromJson({'autoLoadMb': 900}).autoLoadMb, kMaxAutoLoadMb);
    expect(MediaPrefs.fromJson({'filePreviews': 'yes'}).filePreviews, isTrue);
    expect(MediaPrefs.fromJson({}).autoLoadMb, 10);
  });
}
