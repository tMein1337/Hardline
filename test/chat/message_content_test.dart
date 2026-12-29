// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/mentions.dart';
import 'package:hardline/features/chat/message_content.dart';
import 'package:matrix/matrix.dart' hide Visibility;

import '../support/fake_matrix.dart';

const _alice = MentionCandidate(
  userId: '@alice:example.org',
  displayName: 'Alice',
);
const _bob = MentionCandidate(userId: '@bob:example.org', displayName: 'Bob');

void main() {
  group('textMessageContent', () {
    test('an ordinary message carries no mention block', () {
      final content = textMessageContent('hello');

      expect(content['body'], 'hello');
      expect(content['msgtype'], MessageTypes.Text);
      expect(content.containsKey('m.mentions'), isFalse);
    });

    test('a reply mentions whoever it answers, without naming them', () {
      final content = textMessageContent(
        'agreed',
        alsoMention: {'@alice:example.org'},
      );

      expect(content['m.mentions'], {
        'user_ids': ['@alice:example.org'],
      });
      // Nobody is named in the text, so there is no pill to draw.
      expect(content.containsKey('formatted_body'), isFalse);
    });
  });

  group('editContent', () {
    test('has the shape the spec asks for', () {
      final content = editContent(
        textMessageContent('fixed'),
        originalEventId: r'$original',
      );

      expect(content['body'], '* fixed');
      expect(content['m.new_content'], containsPair('body', 'fixed'));
      expect(content['m.relates_to'], {
        'rel_type': RelationshipTypes.edit,
        'event_id': r'$original',
      });
    });

    test('notifies only people the edit newly names', () {
      final content = editContent(
        textMessageContent('@Alice and @Bob', candidates: const [_alice, _bob]),
        originalEventId: r'$original',
        previouslyMentioned: {'@alice:example.org'},
      );

      expect(content['m.mentions'], {
        'user_ids': ['@bob:example.org'],
      });
      // The new content still names both: that is what the message says now.
      final newContent = content['m.new_content']! as Map;
      expect(newContent['m.mentions'], {
        'user_ids': ['@alice:example.org', '@bob:example.org'],
      });
      expect(content['formatted_body'], startsWith('* '));
    });

    test('a typo fix notifies nobody again', () {
      final content = editContent(
        textMessageContent('@Alice hello', candidates: const [_alice]),
        originalEventId: r'$original',
        previouslyMentioned: {'@alice:example.org'},
      );

      expect(content['m.mentions'], isEmpty);
    });
  });

  group('editing a caption', () {
    const picture = {
      'msgtype': MessageTypes.Image,
      'body': 'look at @Alice',
      'format': 'org.matrix.custom.html',
      'formatted_body': 'look at <b>Alice</b>',
      'filename': 'cat.png',
      'file': {'url': 'mxc://x/cat', 'key': 'k'},
      'info': {'w': 10, 'h': 20},
      'm.mentions': {
        'user_ids': ['@alice:example.org'],
      },
      'm.relates_to': {
        'm.in_reply_to': {'event_id': r'$0'},
      },
    };

    test('keeps the attachment and replaces the text', () {
      expect(captionedContent(picture, ' a dog '), {
        'msgtype': MessageTypes.Image,
        'body': 'a dog',
        'filename': 'cat.png',
        'file': {'url': 'mxc://x/cat', 'key': 'k'},
        'info': {'w': 10, 'h': 20},
      });
    });

    test('formats it and mentions people like any message', () {
      final content = captionedContent(
        picture,
        '**hi** @Bob',
        candidates: const [_bob],
      );
      expect(content['formatted_body'], contains('<strong>hi</strong>'));
      expect(content['m.mentions'], {
        'user_ids': ['@bob:example.org'],
      });
    });

    test('an empty one leaves the file name', () {
      final content = captionedContent(picture, '');
      expect(content['body'], 'cat.png');
      expect(content['filename'], 'cat.png');
      expect(content.containsKey('formatted_body'), isFalse);
      // Marked, it would read as a caption.
      expect(editContent(content, originalEventId: r'$1')['body'], 'cat.png');
    });

    test('a picture sent without a file name gets one', () {
      final content = captionedContent({
        'msgtype': MessageTypes.Image,
        'body': 'cat.png',
        'url': 'mxc://x/cat',
      }, 'my cat');
      expect(content['body'], 'my cat');
      expect(content['filename'], 'cat.png');
    });

    test('an edit without the file name does not lose it', () {
      final content = captionedContent(
        {'msgtype': MessageTypes.Image, 'body': 'my cat', 'url': 'mxc://x/cat'},
        'my dog',
        original: picture,
      );
      expect(content['filename'], 'cat.png');
      expect(content['body'], 'my dog');
    });

    test('the fallback still holds the attachment', () {
      final edit = editContent(
        captionedContent(picture, 'a dog'),
        originalEventId: r'$1',
      );
      expect(edit['body'], '* a dog');
      expect(edit['file'], picture['file']);
      expect((edit['m.new_content']! as Map)['file'], picture['file']);
      expect(edit['m.relates_to'], {
        'rel_type': 'm.replace',
        'event_id': r'$1',
      });
    });
  });

  group('isEditableByMe', () {
    late FakeMatrixClient client;
    late Room room;

    setUp(() {
      client = FakeMatrixClient();
      room = client.addRoom('!a:example.org');
    });

    Event message({String? sender, String msgtype = MessageTypes.Text}) =>
        Event(
          content: {'msgtype': msgtype, 'body': 'hi'},
          type: EventTypes.Message,
          eventId: r'$1',
          senderId: sender ?? client.me,
          originServerTs: DateTime(2026),
          room: room,
        );

    test('our own text messages can be edited', () {
      expect(isEditableByMe(message()), isTrue);
      expect(isEditableByMe(message(msgtype: MessageTypes.Emote)), isTrue);
    });

    test("somebody else's cannot", () {
      expect(isEditableByMe(message(sender: '@alice:example.org')), isFalse);
    });

    test('attachments can, for their caption', () {
      expect(isEditableByMe(message(msgtype: MessageTypes.Image)), isTrue);
      expect(isEditableByMe(message(msgtype: MessageTypes.File)), isTrue);
    });

    test('voice messages and stickers cannot', () {
      Event event(String type, Map<String, Object?> content) => Event(
        content: content,
        type: type,
        eventId: r'$1',
        senderId: client.me,
        originServerTs: DateTime(2026),
        room: room,
      );
      expect(
        isEditableByMe(
          event(EventTypes.Message, {
            'msgtype': MessageTypes.Audio,
            'body': 'Voice message',
            'org.matrix.msc3245.voice': <String, Object?>{},
          }),
        ),
        isFalse,
      );
      expect(
        isEditableByMe(event(EventTypes.Sticker, {'body': 'wave'})),
        isFalse,
      );
    });
  });

  group('copyableText', () {
    late FakeMatrixClient client;
    late Room room;

    setUp(() {
      client = FakeMatrixClient();
      room = client.addRoom('!a:example.org');
    });

    Event message(Map<String, Object?> content) => Event(
      content: content,
      type: EventTypes.Message,
      eventId: r'$1',
      senderId: '@alice:example.org',
      originServerTs: DateTime(2026),
      room: room,
    );

    test('a plain message is copied whole, line breaks included', () {
      expect(
        copyableText(
          message({'msgtype': MessageTypes.Text, 'body': 'one\ntwo\nthree'}),
        ),
        'one\ntwo\nthree',
      );
    });

    test('a reply is copied without the quote of what it answers', () {
      final text = copyableText(
        message({
          'msgtype': MessageTypes.Text,
          'body': '> <@bob:example.org> earlier\n\nmy answer',
          'format': 'org.matrix.custom.html',
          'formatted_body':
              '<mx-reply><blockquote>earlier</blockquote></mx-reply>'
              'my <b>answer</b>',
        }),
      );
      expect(text, isNot(contains('earlier')));
      expect(text, contains('answer'));
    });

    test('an edit is copied as it reads now, without the asterisk', () {
      final text = copyableText(
        message({
          'msgtype': MessageTypes.Text,
          'body': '* fixed',
          'm.new_content': {'msgtype': MessageTypes.Text, 'body': 'fixed'},
          'm.relates_to': {
            'rel_type': RelationshipTypes.edit,
            'event_id': r'$0',
          },
        }),
      );
      expect(text, 'fixed');
    });

    test('an attachment copies its caption, and nothing without one', () {
      expect(
        copyableText(
          message({
            'msgtype': MessageTypes.Image,
            'body': 'look at this',
            'filename': 'cat.png',
            'url': 'mxc://x/cat',
          }),
        ),
        'look at this',
      );
      expect(
        copyableText(
          message({
            'msgtype': MessageTypes.Image,
            'body': 'cat.png',
            'filename': 'cat.png',
            'url': 'mxc://x/cat',
          }),
        ),
        isNull,
      );
    });

    test('an empty message has nothing to copy', () {
      expect(
        copyableText(message({'msgtype': MessageTypes.Text, 'body': '  '})),
        isNull,
      );
    });
  });
}
