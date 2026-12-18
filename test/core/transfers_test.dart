// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/transfers.dart';
import 'package:hardline/features/chat/widgets/transfer_progress.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final transfers = Transfers.instance;
  setUp(transfers.reset);

  http.Request upload(int length) => http.Request(
    'POST',
    Uri.parse('https://example.org/_matrix/media/v3/upload?filename=crypt'),
  )..bodyBytes = Uint8List(length);

  test('counts an announced upload under its real name', () async {
    var received = 0;
    final client = ProgressHttpClient(
      MockClient.streaming((request, body) async {
        await for (final chunk in body) {
          received += chunk.length;
        }
        return http.StreamedResponse(
          Stream.value('{"content_uri":"mxc://x/y"}'.codeUnits),
          200,
        );
      }),
    );
    transfers.expectUpload(roomId: '!r:x', name: 'shot.png', size: 200000);

    final response = await client.send(upload(200000));
    expect(response.statusCode, 200);
    expect(received, 200000);

    final found = transfers.uploadFor(
      roomId: '!r:x',
      name: 'shot.png',
      size: 200000,
    );
    expect(found, isNotNull);
    expect(found!.state, TransferState.done);
    expect(found.fraction, 1);
  });

  test('leaves unannounced uploads and other requests alone', () async {
    final client = ProgressHttpClient(
      MockClient((request) async => http.Response('{}', 200)),
    );
    await client.send(upload(10));
    await client.send(http.Request('GET', Uri.parse('https://example.org/')));
    expect(transfers.all, isEmpty);
  });

  test('a failed upload is marked failed', () async {
    final client = ProgressHttpClient(
      MockClient.streaming((request, body) async {
        await body.drain<void>();
        return http.StreamedResponse(const Stream.empty(), 500);
      }),
    );
    transfers.expectUpload(roomId: '!r:x', name: 'a.txt', size: 5);
    await client.send(upload(5));
    expect(transfers.all.single.state, TransferState.failed);
  });

  // The count must follow what the connection has taken, not what was queued:
  // a sink without backpressure read 100 % before the first byte had left,
  // and cancelling then had nothing left to stop.
  test(
    'progress follows the consumer, and cancelling stops the body',
    () async {
      const size = 1024 * 1024;
      final seenAfterFirstChunk = <int>[];
      final client = ProgressHttpClient(
        MockClient.streaming((request, body) async {
          var chunks = 0;
          await for (final _ in body) {
            if (++chunks == 1) {
              // Long enough for a producer that ignores backpressure to have
              // queued all sixteen chunks.
              await Future<void>.delayed(const Duration(milliseconds: 50));
              final transfer = transfers.all.single;
              seenAfterFirstChunk.add(transfer.done);
              transfers.cancel(transfer);
            }
          }
          return http.StreamedResponse(const Stream.empty(), 200);
        }),
      );
      transfers.expectUpload(roomId: '!r:x', name: 'big.bin', size: size);

      await expectLater(client.send(upload(size)), throwsA(anything));
      expect(seenAfterFirstChunk.single, lessThan(size));
      expect(transfers.all.single.state, TransferState.cancelled);
    },
  );

  testWidgets('the Transfers card lists and clears what is finished', (
    tester,
  ) async {
    final done = transfers.downloadStarted(name: 'report.pdf', total: 1000);
    transfers.finish(done, TransferState.done);
    final running = transfers.downloadStarted(name: 'video.mp4', total: 4000);
    transfers.progress(running, 1000);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildThemeData(
          AppPalettes.dark,
          AppMetrics.standard,
          floating: true,
        ),
        home: const Scaffold(body: Center(child: TransfersCard())),
      ),
    );
    expect(find.text('report.pdf'), findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('video.mp4'), findsOneWidget);

    await tester.tap(find.byKey(const Key('transfers_clear')));
    await tester.pump();
    expect(find.text('report.pdf'), findsNothing);
    expect(find.text('video.mp4'), findsOneWidget);
  });
}
