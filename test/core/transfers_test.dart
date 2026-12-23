// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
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
import 'package:matrix/matrix.dart' show FixedTimeoutHttpClient;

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
        theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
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

  test('a paused upload holds its bytes back until resumed', () async {
    const size = 512 * 1024;
    final seen = <int>[];
    final client = ProgressHttpClient(
      MockClient.streaming((request, body) async {
        var chunks = 0;
        await for (final _ in body) {
          if (++chunks == 1) {
            final transfer = transfers.all.single;
            expect(transfer.pausable, isTrue);
            transfers.pause(transfer);
            // The consumer goes on asking; the producer must not answer.
            unawaited(
              Future<void>.delayed(const Duration(milliseconds: 50), () {
                seen.add(transfer.done);
                transfers.resume(transfer);
              }),
            );
          }
        }
        return http.StreamedResponse(const Stream.empty(), 200);
      }),
    );
    transfers.expectUpload(roomId: '!r:x', name: 'big.bin', size: size);

    final response = await client.send(upload(size));
    expect(response.statusCode, 200);
    // One chunk out, then nothing while paused.
    expect(seen.single, 64 * 1024);
    expect(transfers.all.single.state, TransferState.done);
  });

  test('a paused download stops reading until resumed', () async {
    final transfer = transfers.downloadStarted(name: 'clip.mkv', total: 30);
    final client = ProgressHttpClient(
      MockClient.streaming(
        (request, body) async => http.StreamedResponse(
          Stream.fromIterable([
            List.filled(10, 1),
            List.filled(10, 2),
            List.filled(10, 3),
          ]),
          200,
        ),
      ),
    );
    final url = Uri.parse(
      'https://example.org/_matrix/client/v1/media/download/x/abc',
    );

    final response = await Transfers.downloading(
      transfer,
      () => client.send(http.Request('GET', url)),
    );
    expect(transfer.pausable, isTrue);
    transfers.pause(transfer);
    expect(transfer.paused, isTrue);

    var received = 0;
    final done = response.stream
        .listen((chunk) => received += chunk.length)
        .asFuture<void>();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(received, 0);

    transfers.resume(transfer);
    await done;
    expect(received, 30);
  });

  test('a long pause does not trip the SDK\'s stream timeout', () async {
    final before = ProgressHttpClient.keepAlive;
    ProgressHttpClient.keepAlive = const Duration(milliseconds: 10);
    addTearDown(() => ProgressHttpClient.keepAlive = before);
    final transfer = transfers.downloadStarted(name: 'clip.mkv', total: 20);
    // What the SDK puts around the client it is given.
    final client = FixedTimeoutHttpClient(
      ProgressHttpClient(
        MockClient.streaming(
          (request, body) async => http.StreamedResponse(
            Stream.fromIterable([List.filled(10, 1), List.filled(10, 2)]),
            200,
          ),
        ),
      ),
      const Duration(milliseconds: 40),
    );
    final url = Uri.parse(
      'https://example.org/_matrix/client/v1/media/download/x/abc',
    );

    final response = await Transfers.downloading(
      transfer,
      () => client.send(http.Request('GET', url)),
    );
    transfers.pause(transfer);
    var received = 0;
    final done = response.stream
        .listen((chunk) => received += chunk.length)
        .asFuture<void>();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(received, 0);

    transfers.resume(transfer);
    await done;
    expect(received, 20);
  });

  test('a download outside a transfer is passed straight through', () async {
    final client = ProgressHttpClient(
      MockClient((request) async => http.Response('abc', 200)),
    );
    final response = await client.send(
      http.Request(
        'GET',
        Uri.parse('https://example.org/_matrix/media/v3/thumbnail/x/abc'),
      ),
    );
    expect(await response.stream.bytesToString(), 'abc');
    expect(transfers.all, isEmpty);
  });

  testWidgets('a running transfer pauses and resumes from its row', (
    tester,
  ) async {
    final running = transfers.downloadStarted(name: 'video.mp4', total: 4000)
      ..pausable = true;
    transfers.progress(running, 1000);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
        home: const Scaffold(body: Center(child: TransfersCard())),
      ),
    );
    final button = find.byKey(Key('transfer_pause_${running.id}'));
    await tester.tap(button);
    await tester.pump();
    expect(running.paused, isTrue);
    expect(find.textContaining('paused'), findsOneWidget);

    await tester.tap(button);
    await tester.pump();
    expect(running.paused, isFalse);
  });

  test('files count as uploading from the first to the last', () async {
    final done = Completer<void>();
    final sending = Transfers.instance.sending(() => done.future);
    expect(Transfers.instance.isUploading, isTrue);
    done.completeError(Exception('down'));
    await expectLater(sending, throwsException);
    expect(Transfers.instance.isUploading, isFalse);
  });
}
