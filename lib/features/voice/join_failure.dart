// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:livekit_client/livekit_client.dart' as lk;
import '../../l10n/l10n.dart';

/// Why a join failed, in terms somebody can act on.
///
/// Two strings because there are two places with very different room. The
/// footer is one clipped line in a narrow sidebar, so [message] has to be short
/// enough to read whole; [detail] is the sentence that says which half of the
/// stack gave up, and hangs off a tooltip.
@immutable
class JoinFailure {
  const JoinFailure(this.message, this.detail);

  /// Short enough for the call bar. A few words.
  final String message;

  /// What actually happened, and what it points at.
  final String detail;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is JoinFailure &&
          message == other.message &&
          detail == other.detail;

  @override
  int get hashCode => Object.hash(message, detail);

  @override
  String toString() => 'JoinFailure($message)';
}

/// Turns whatever `join` threw into something worth showing.
///
/// Joining a call is four systems in a row — the homeserver for an OpenID
/// token, the JWT service for an SFU token, the SFU's signalling socket, and
/// then ICE for the media itself — and every one of them can fail on its own.
/// Reporting all four as "Could not join the call" throws away the only
/// information that says which one, and turns a five-second diagnosis into a
/// bisect. This is that information, kept.
///
/// The distinction that matters most is the last two. A signalling failure
/// means the call server could not be reached at all; a media failure means it
/// *was* reached, answered, and then no audio could get through — which is a
/// firewall or NAT question and nothing to do with Matrix.
///
/// Pure over the error object, so the mapping can be tested without a call.
JoinFailure describeJoinFailure(Object error) {
  // Order matters: MediaConnectException and ConnectException are both
  // LiveKitExceptions, so the general case has to come last.
  if (error is lk.MediaConnectException) {
    return JoinFailure(l10n.noMediaConnection, l10n.callServerAnsweredBut);
  }

  if (error is lk.ConnectException) {
    return JoinFailure(l10n.callServerUnreachable, l10n.callServerDidNot);
  }

  if (error is lk.TimeoutException) {
    return JoinFailure(
      l10n.callServerTimedOut,
      l10n.callServerAcceptedConnection,
    );
  }

  if (error is lk.LiveKitException) {
    return JoinFailure(
      l10n.callServerRefused,
      l10n.callServerRejectedConnection(error.runtimeType),
    );
  }

  // The homeserver or the JWT service, before LiveKit is reached at all. Both
  // arrive as ordinary HTTP failures because both are plain requests.
  if (error is SocketException ||
      error is http.ClientException ||
      error is TimeoutException) {
    return JoinFailure(
      l10n.serverUnreachable,
      l10n.couldNotReachHomeserverCall,
    );
  }

  return JoinFailure(
    l10n.couldNotJoinCall,
    l10n.unexpectedFailureRuntimeTypeLog(error.runtimeType),
  );
}
