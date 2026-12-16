// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// A ceiling on how many bytes a media download may pull in.
///
/// The SDK reads a whole attachment into memory, then decrypts it into a
/// second copy, and stops only when the server stops sending. The size in
/// the event (`info.size`) is the sender's claim and the SDK does not hold
/// the download to it. So a sender could announce a small picture that is
/// shown on its own and serve gigabytes instead, and the app would take them
/// all before the checksum fails.
///
/// [MediaLimitHttpClient] sits in the client's HTTP stack and cuts off every
/// media download at a limit. The limit is [kMaxMediaDownloadBytes] unless
/// the download runs inside [downloadAttachment], which sets one for that
/// attachment from its claimed size.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
import '../util/byte_format.dart';

/// The most any single media download may be, whatever the event claims.
const kMaxMediaDownloadBytes = 512 * 1024 * 1024;

/// Room above the claimed size, for senders that state it loosely. AES-CTR
/// keeps the length, so for an encrypted file the claim is exact.
int claimedSizeAllowance(int claimed) => claimed + claimed ~/ 8 + 64 * 1024;

final _limitKey = Object();

/// The limit for media downloads started from the current zone.
int get currentMediaLimit =>
    (Zone.current[_limitKey] as int?) ?? kMaxMediaDownloadBytes;

/// Runs [body] with media downloads cut off after [maxBytes] (never more
/// than [kMaxMediaDownloadBytes]).
Future<T> withMediaLimit<T>(int maxBytes, Future<T> Function() body) =>
    runZoned(
      body,
      zoneValues: {_limitKey: math.min(maxBytes, kMaxMediaDownloadBytes)},
    );

/// The download limit for [event]'s attachment, or its thumbnail when
/// [getThumbnail] is set and there is one: what the sender claims, with
/// [claimedSizeAllowance], and never more than [atMost].
int attachmentDownloadLimit(
  Event event, {
  bool getThumbnail = false,
  int atMost = kMaxMediaDownloadBytes,
}) {
  // The same choice the SDK makes in `downloadAndDecryptAttachment`.
  final info = getThumbnail && event.hasThumbnail
      ? event.thumbnailInfoMap
      : event.infoMap;
  final claimed = info.tryGet<int>('size');
  final ceiling = math.min(atMost, kMaxMediaDownloadBytes);
  if (claimed == null || claimed < 0) return ceiling;
  return math.min(claimedSizeAllowance(claimed), ceiling);
}

/// [Event.downloadAndDecryptAttachment] with the download held to
/// [attachmentDownloadLimit]. Throws [MediaTooLargeException] when the
/// server sends more.
Future<MatrixFile> downloadAttachment(
  Event event, {
  bool getThumbnail = false,
  int atMost = kMaxMediaDownloadBytes,
  void Function(int bytes)? onDownloadProgress,
}) => withMediaLimit(
  attachmentDownloadLimit(event, getThumbnail: getThumbnail, atMost: atMost),
  () => event.downloadAndDecryptAttachment(
    getThumbnail: getThumbnail,
    onDownloadProgress: onDownloadProgress,
  ),
);

/// A media download went past its limit and was stopped.
class MediaTooLargeException extends http.ClientException {
  MediaTooLargeException(this.limit, Uri url)
    : super(l10n.fileTooLargeToDownload(formatBytes(limit)), url);

  final int limit;
}

/// Wraps the SDK's HTTP client and stops media downloads at
/// [currentMediaLimit]: at once when the server announces more, otherwise as
/// soon as more has arrived.
class MediaLimitHttpClient extends http.BaseClient {
  MediaLimitHttpClient(this._inner);

  final http.Client _inner;

  static final _mediaPath = RegExp(
    r'/_matrix/(?:media/(?:v3|r0)|client/v1/media)/(?:download|thumbnail)/',
  );

  /// Media downloads: the content repository, and the content scanner's
  /// endpoint for encrypted files.
  static bool isMediaDownload(Uri url) =>
      _mediaPath.hasMatch(url.path) || url.path.endsWith('/download_encrypted');

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!isMediaDownload(request.url)) return _inner.send(request);
    final limit = currentMediaLimit;
    final response = await _inner.send(request);
    final announced = response.contentLength;
    if (announced != null && announced > limit) {
      // Cancels the body, which closes the connection.
      unawaited(response.stream.listen(null).cancel());
      throw MediaTooLargeException(limit, request.url);
    }
    return http.StreamedResponse(
      http.ByteStream(_bounded(response.stream, limit, request.url)),
      response.statusCode,
      contentLength: announced,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  static Stream<List<int>> _bounded(
    Stream<List<int>> body,
    int limit,
    Uri url,
  ) async* {
    var received = 0;
    await for (final chunk in body) {
      received += chunk.length;
      // Leaving the loop cancels the subscription and with it the transfer.
      if (received > limit) throw MediaTooLargeException(limit, url);
      yield chunk;
    }
  }

  @override
  void close() => _inner.close();
}
