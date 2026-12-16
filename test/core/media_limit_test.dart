// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/media_limit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart' hide Visibility;

import '../support/fake_matrix.dart';

final _media = Uri.parse(
  'https://example.org/_matrix/client/v1/media/download/example.org/abc',
);

/// A server that answers every request with [bytes], in 64 KB chunks, with
/// or without saying how many there are.
MockClient _serving(
  int bytes, {
  bool announce = false,
  void Function(int)? onSent,
}) => MockClient.streaming((request, _) async {
  if (request.url.path.endsWith('/versions')) {
    return http.StreamedResponse(
      Stream.value(utf8.encode('{"versions":["v1.11"]}')),
      200,
    );
  }
  Stream<List<int>> body() async* {
    for (var sent = 0; sent < bytes; sent += 65536) {
      final chunk = bytes - sent < 65536 ? bytes - sent : 65536;
      onSent?.call(chunk);
      yield Uint8List(chunk);
    }
  }

  return http.StreamedResponse(
    body(),
    200,
    contentLength: announce ? bytes : null,
  );
});

Future<int> _fetch(http.Client client, Uri url) async {
  final response = await client.send(http.Request('GET', url));
  return (await response.stream.toBytes()).length;
}

void main() {
  test('recognises media downloads and nothing else', () {
    bool media(String path) =>
        MediaLimitHttpClient.isMediaDownload(Uri.parse('https://x$path'));
    expect(media('/_matrix/client/v1/media/download/x/y'), isTrue);
    expect(media('/_matrix/client/v1/media/thumbnail/x/y'), isTrue);
    expect(media('/_matrix/media/v3/download/x/y'), isTrue);
    expect(media('/_matrix/media/r0/thumbnail/x/y'), isTrue);
    expect(media('/_matrix/media_proxy/unstable/download_encrypted'), isTrue);
    expect(media('/_matrix/media/v3/upload'), isFalse);
    expect(media('/_matrix/client/v3/sync'), isFalse);
  });

  test('stops a download that grows past the limit', () async {
    final client = MediaLimitHttpClient(_serving(300000));
    await expectLater(
      withMediaLimit(200000, () => _fetch(client, _media)),
      throwsA(
        isA<MediaTooLargeException>().having((e) => e.limit, 'limit', 200000),
      ),
    );
    expect(await withMediaLimit(300000, () => _fetch(client, _media)), 300000);
  });

  test('refuses at once when the server announces too much', () async {
    final client = MediaLimitHttpClient(_serving(300000, announce: true));
    await expectLater(
      withMediaLimit(200000, () => client.send(http.Request('GET', _media))),
      throwsA(isA<MediaTooLargeException>()),
    );
  });

  test('leaves other requests alone', () async {
    final client = MediaLimitHttpClient(_serving(300000));
    final sync = Uri.parse('https://example.org/_matrix/client/v3/sync');
    expect(await withMediaLimit(1000, () => _fetch(client, sync)), 300000);
  });

  test('never allows more than the overall ceiling', () {
    expect(
      withMediaLimit(kMaxMediaDownloadBytes * 4, () async => currentMediaLimit),
      completion(kMaxMediaDownloadBytes),
    );
    expect(currentMediaLimit, kMaxMediaDownloadBytes);
  });

  group('attachments', () {
    Event attachment(FakeMatrixClient client, Map<String, Object?> info) {
      final room = client.addRoom('!r:example.org');
      return Event(
        type: EventTypes.Message,
        content: {
          'msgtype': MessageTypes.Image,
          'body': 'small.png',
          'url': 'mxc://example.org/abc',
          'info': info,
        },
        eventId: r'$e',
        senderId: '@them:example.org',
        originServerTs: DateTime(2026),
        room: room,
      );
    }

    test('the limit follows the claimed size, within the ceiling', () {
      final client = FakeMatrixClient();
      final claimed = attachment(client, {'size': 100000});
      expect(attachmentDownloadLimit(claimed), claimedSizeAllowance(100000));
      expect(attachmentDownloadLimit(claimed, atMost: 1000), 1000);
      final unclaimed = attachment(client, {});
      expect(attachmentDownloadLimit(unclaimed), kMaxMediaDownloadBytes);
      expect(attachmentDownloadLimit(unclaimed, atMost: 5000), 5000);
      final thumbnail = attachment(client, {
        'size': 50000000,
        'thumbnail_url': 'mxc://example.org/thumb',
        'thumbnail_info': {'size': 2000},
      });
      expect(
        attachmentDownloadLimit(thumbnail, getThumbnail: true),
        claimedSizeAllowance(2000),
      );
    });

    // The whole way through the SDK: a picture that claims 100 KB and is
    // served as 20 MB is cut off near 100 KB, not read to the end.
    test('a file larger than it claims is not read to the end', () async {
      var served = 0;
      final client = FakeMatrixClient(
        httpClient: MediaLimitHttpClient(
          _serving(20 * 1024 * 1024, onSent: (bytes) => served += bytes),
        ),
      )..homeserver = Uri.parse('https://example.org');
      final event = attachment(client, {'size': 100000});

      await expectLater(
        downloadAttachment(event),
        throwsA(isA<MediaTooLargeException>()),
      );
      expect(served, lessThan(claimedSizeAllowance(100000) + 65536 * 2));
    });
  });
}
