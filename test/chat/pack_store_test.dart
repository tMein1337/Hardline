// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/packs/pack_store.dart';

void main() {
  final pack = <String, Object?>{
    'pack': {'display_name': 'Cats'},
    'images': {
      'cat': {'url': 'mxc://a/1'},
      'dog': {
        'url': 'mxc://a/2',
        'usage': ['sticker'],
      },
    },
    'org.example.unknown': true,
  };

  test('shortcodes come from file names and stay unique', () {
    expect(shortcodeFor('Happy Cat.PNG', const []), 'happy_cat');
    expect(shortcodeFor('cat.png', const ['cat']), 'cat_2');
    expect(shortcodeFor('cat.png', const ['cat', 'cat_2']), 'cat_3');
    expect(shortcodeFor('???.gif', const []), 'image');
  });

  test('adding, renaming and removing keep the rest of the pack', () {
    final added = withImage(pack, 'fox', {'url': 'mxc://a/3'});
    expect(packImages(added).keys, ['cat', 'dog', 'fox']);
    expect(added['org.example.unknown'], isTrue);
    // The original is not touched.
    expect(packImages(pack).keys, ['cat', 'dog']);

    final renamed = withRenamedImage(added, 'cat', 'kitty');
    expect(packImages(renamed).keys, ['kitty', 'dog', 'fox']);
    expect(withRenamedImage(added, 'cat', 'dog'), same(added));

    expect(packImages(withoutImage(renamed, 'dog')).keys, ['kitty', 'fox']);
  });

  test('usage: none named means both', () {
    final images = packImages(pack);
    expect(usageOf(images['cat']!, pack), PackUsage.values.toSet());
    expect(usageOf(images['dog']!, pack), {PackUsage.sticker});

    final both = withUsage(pack, 'dog', PackUsage.values.toSet());
    expect(packImages(both)['dog']!.containsKey('usage'), isFalse);
    final emoji = withUsage(pack, 'cat', {PackUsage.emoticon});
    expect(packImages(emoji)['cat']!['usage'], ['emoticon']);
  });
}
