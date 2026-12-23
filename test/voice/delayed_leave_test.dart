// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/delayed_leave.dart';
import 'package:http/http.dart' show Request, Response;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';

import '../support/fake_matrix.dart';

void main() {
  test('one still being scheduled is cancelled as well', () async {
    final client = _Client();
    final leave = DelayedLeave(
      client: client,
      roomId: '!a:example.org',
      stateKey: 'key',
      onServerWithdrewMembership: () async {},
    );
    unawaited(leave.arm());
    await pumpEventQueue();

    bool? done;
    unawaited(leave.disarm().then((value) => done = value));
    await pumpEventQueue();
    expect(done, isNull, reason: 'the server may still schedule it');

    client.scheduled.complete('id');
    await pumpEventQueue();
    expect(client.cancelled, ['id']);
    expect(done, isTrue);
  });

  test('one not yet asked for is not asked for any more', () async {
    final client = _Client();
    final leave = DelayedLeave(
      client: client,
      roomId: '!a:example.org',
      stateKey: 'key',
      onServerWithdrewMembership: () async {},
    );
    unawaited(leave.arm());
    // Never answered, so this ends only if it is not asked for.
    expect(await leave.disarm(), isTrue);
  });

  test('says so when cancelling fails', () async {
    final client = _Client(refuses: true)..scheduled.complete('id');
    final leave = DelayedLeave(
      client: client,
      roomId: '!a:example.org',
      stateKey: 'key',
      onServerWithdrewMembership: () async {},
    );
    await leave.arm();
    expect(await leave.disarm(), isFalse);
  });
}

/// A server with delayed events that hands out the id only when told to.
class _Client extends FakeMatrixClient {
  _Client._(this._server, {super.httpClient}) {
    homeserver = Uri.parse('https://example.org');
    accessToken = 'token';
  }

  factory _Client({bool refuses = false}) {
    final server = _Server(refuses);
    return _Client._(server, httpClient: MockClient(server.answer));
  }

  final _Server _server;

  Completer<String> get scheduled => _server.scheduled;
  List<String> get cancelled => _server.cancelled;

  @override
  Future<GetVersionsResponse> getVersions({
    Duration cacheLifetime = Duration.zero,
    bool throwOnUpdateFailure = false,
  }) async => GetVersionsResponse(
    versions: const [],
    unstableFeatures: const {'org.matrix.msc4140': true},
  );
}

class _Server {
  _Server(this.refuses);

  final bool refuses;
  final scheduled = Completer<String>();
  final cancelled = <String>[];

  Future<Response> answer(Request request) async {
    if (request.method == 'PUT') {
      return Response(jsonEncode({'delay_id': await scheduled.future}), 200);
    }
    if (request.method == 'POST') {
      if (refuses) return Response('{"errcode":"M_UNKNOWN"}', 500);
      cancelled.add(request.url.pathSegments.last);
      return Response('{}', 200);
    }
    return Response('{"scheduled":[],"finalised":[],"delayed_events":[]}', 200);
  }
}
