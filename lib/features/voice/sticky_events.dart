// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

/// The `unstable_features` flag a homeserver advertises for sticky events.
const String kStickyEventsFeature = 'org.matrix.msc4354';

/// The query parameter that turns an ordinary send into a sticky one.
///
/// Spelled as matrix-js-sdk and matrix-rust-sdk send it, checked 2026-12-16.
const String kStickyDurationParam = 'org.matrix.msc4354.sticky_duration_ms';

/// The longest a sticky event may stay sticky (MSC4354). Servers cap it there
/// anyway; asking for more is pointless.
const Duration kMaxStickyDuration = Duration(hours: 1);

/// The transactions that should go out sticky, and for how long.
///
/// Sticky events (MSC4354) are ordinary timeline events sent with one extra
/// query parameter. The server then re-delivers them, for their sticky
/// duration, to devices that missed them: a device coming back after a gappy
/// or initial sync still sees the ring, or the decline that should stop it.
///
/// The SDK's send path has no way to add that parameter, and replacing the
/// path would lose what it does well: encryption in encrypted rooms, the local
/// echo, retries under the same transaction id. So the event still goes
/// through `Room.sendEvent`, and [StickySendHttpClient] adds the parameter to
/// the one request whose transaction id was registered here. The transaction
/// id is the same whether or not the room encrypts, which is what makes this
/// work for `m.room.encrypted` as well.
class StickySends {
  StickySends._();

  /// One per process, like `Transfers.instance`: the HTTP client is built
  /// before any room exists, and transaction ids are unique per client anyway.
  static final StickySends instance = StickySends._();

  final Map<String, Duration> _durations = {};

  /// Marks [txnId] to be sent sticky for [duration].
  void register(String txnId, Duration duration) {
    final capped = duration > kMaxStickyDuration
        ? kMaxStickyDuration
        : duration;
    _durations[txnId] = capped;
  }

  /// Forgets [txnId], once its send has finished either way.
  void unregister(String txnId) => _durations.remove(txnId);

  /// How long [txnId] should stay sticky, or null for an ordinary send.
  Duration? durationFor(String txnId) => _durations[txnId];

  @visibleForTesting
  void clear() => _durations.clear();
}

/// The transaction id of a `PUT /rooms/{roomId}/send/{type}/{txnId}`, or null
/// for any other request.
@visibleForTesting
String? sendTransactionId(http.BaseRequest request) {
  if (request.method != 'PUT') return null;
  final segments = request.url.pathSegments;
  // …/rooms/{roomId}/send/{eventType}/{txnId}
  if (segments.length < 5) return null;
  if (segments[segments.length - 5] != 'rooms') return null;
  if (segments[segments.length - 3] != 'send') return null;
  return segments.last;
}

/// Adds the sticky duration to sends registered in [StickySends].
///
/// Everything else passes through untouched.
class StickySendHttpClient extends http.BaseClient {
  StickySendHttpClient(this._inner, {StickySends? sends})
    : _sends = sends ?? StickySends.instance;

  final http.Client _inner;
  final StickySends _sends;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final txnId = sendTransactionId(request);
    final duration = txnId == null ? null : _sends.durationFor(txnId);
    if (duration == null || request is! http.Request) {
      return _inner.send(request);
    }

    final sticky =
        http.Request(
            request.method,
            request.url.replace(
              queryParameters: {
                ...request.url.queryParameters,
                kStickyDurationParam: '${duration.inMilliseconds}',
              },
            ),
          )
          ..headers.addAll(request.headers)
          ..followRedirects = request.followRedirects
          ..maxRedirects = request.maxRedirects
          ..persistentConnection = request.persistentConnection
          ..bodyBytes = request.bodyBytes;
    return _inner.send(sticky);
  }

  @override
  void close() => _inner.close();
}

/// Whether the homeserver keeps sticky events (MSC4354).
///
/// `getVersions` is cached by the SDK, so this costs a request at most once.
/// A failure counts as "no": the event then goes out as an ordinary one, which
/// is what every client did before sticky events existed.
Future<bool> supportsStickyEvents(Client client) async {
  try {
    final versions = await client.getVersions();
    return versions.unstableFeatures?[kStickyEventsFeature] ?? false;
  } catch (error) {
    debugPrint('[voice] could not ask about sticky events: $error');
    return false;
  }
}

/// Sends an event into [room] through the room's own send path, sticky for
/// [stickyFor] where the homeserver supports it.
///
/// Encrypted in an encrypted room, like any other event the room sends, and
/// with a local echo. On a homeserver without sticky events the same event
/// goes out as an ordinary one, which matrix-js-sdk does as well.
Future<String?> sendMaybeSticky(
  Room room,
  Map<String, Object?> content, {
  required String type,
  required Duration stickyFor,
}) async {
  final txnId = room.client.generateUniqueTransactionId();
  final sticky = await supportsStickyEvents(room.client);
  if (sticky) StickySends.instance.register(txnId, stickyFor);
  try {
    return await room.sendEvent(content, type: type, txid: txnId);
  } finally {
    if (sticky) StickySends.instance.unregister(txnId);
  }
}
