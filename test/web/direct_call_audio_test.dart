// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages, implementation_imports
import 'package:dart_webrtc/src/media_stream_impl.dart';
import 'package:hardline/features/voice/direct_calls/direct_call_card.dart';
import 'package:hardline/features/voice/direct_calls/direct_calls.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
// ignore: implementation_imports
import 'package:matrix/src/voip/models/call_options.dart';
// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../support/fake_matrix.dart';

/// A connected voice call whose other side sends [remote].
class _VoiceCall extends CallSession {
  _VoiceCall(super.opts, this.remote);

  final WrappedMediaStream remote;

  @override
  CallState get state => CallState.kConnected;

  @override
  WrappedMediaStream? get remoteUserMediaStream => remote;
}

web.HTMLAudioElement? _playing(web.MediaStream stream) {
  final elements = web.document.querySelectorAll('audio');
  for (var i = 0; i < elements.length; i++) {
    final element = elements.item(i)! as web.HTMLAudioElement;
    final source = element.srcObject as web.MediaStream?;
    final track = stream.getAudioTracks().toDart.single;
    if (source?.getTrackById(track.id) != null) return element;
  }
  return null;
}

void main() {
  testWidgets('a voice call plays the other side', (tester) async {
    final stream = web.AudioContext().createMediaStreamDestination().stream;
    final client = FakeMatrixClient()..device = 'ME';
    final room = Room(id: '!dm:example.org', client: client);
    final calls = DirectCalls(client);
    addTearDown(calls.dispose);
    final voip = VoIP(client, calls);
    final call = _VoiceCall(
      CallOptions(
        callId: 'call',
        type: CallType.kVoice,
        dir: CallDirection.kIncoming,
        localPartyId: 'ME',
        voip: voip,
        room: room,
        iceServers: const [],
      ),
      WrappedMediaStream(
        stream: MediaStreamWeb(stream, 'remote'),
        room: room,
        participant: CallParticipant(voip, userId: '@alice:example.org'),
        purpose: SDPStreamMetadataPurpose.Usermedia,
        client: client,
        audioMuted: false,
        videoMuted: true,
        isGroupCall: false,
        voip: voip,
      ),
    )..remoteUserId = '@alice:example.org';

    await tester.pumpWidget(
      MaterialApp(
        theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
        home: Scaffold(
          body: DirectCallCard(calls: calls, call: call),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_playing(stream), isNotNull);
    expect(_playing(stream)!.muted, isFalse);

    await tester.pumpWidget(const SizedBox());
    expect(_playing(stream), isNull);
  });
}
