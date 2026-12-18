// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../../l10n/l10n.dart';

enum TransferKind { upload, download }

enum TransferState { running, done, failed, cancelled }

/// One upload or download, with as much progress as is known.
class Transfer {
  Transfer._({
    required this.id,
    required this.kind,
    required this.name,
    required this.total,
    this.roomId,
  });

  final int id;
  final TransferKind kind;
  final String name;

  /// Bytes in all; 0 when unknown.
  final int total;
  final String? roomId;

  int done = 0;
  TransferState state = TransferState.running;
  final DateTime started = DateTime.now();

  /// Set by whoever can stop it.
  VoidCallback? onCancel;

  bool get running => state == TransferState.running;

  /// 0–1, or null when the size is unknown.
  double? get fraction =>
      total > 0 ? (done / total).clamp(0.0, 1.0).toDouble() : null;
}

/// The uploads and downloads of this session, for the progress shown on
/// messages and in the Transfers card.
///
/// Uploads are seen at the HTTP level (see [ProgressHttpClient]); the SDK has
/// no byte counter of its own. The composer announces what it is about to
/// upload with [expectUpload], so the transfer gets the file's real name — an
/// encrypted upload is called "crypt" on the wire — and can be found again
/// from the pending message by room, name and size. AES-CTR keeps the length,
/// so the size matches for encrypted uploads too.
class Transfers extends ChangeNotifier {
  Transfers._();

  static final instance = Transfers._();

  final _all = <Transfer>[];
  final _expected = <({String roomId, String name, int size})>[];
  var _nextId = 0;

  /// Newest first; finished ones stay until [clearFinished].
  List<Transfer> get all => List.unmodifiable(_all.reversed);

  bool get hasRunning => _all.any((t) => t.running);

  void expectUpload({
    required String roomId,
    required String name,
    required int size,
  }) => _expected.add((roomId: roomId, name: name, size: size));

  Transfer _start(TransferKind kind, String name, int total, String? roomId) {
    final transfer = Transfer._(
      id: _nextId++,
      kind: kind,
      name: name,
      total: total,
      roomId: roomId,
    );
    _all.add(transfer);
    notifyListeners();
    return transfer;
  }

  /// A request of [length] bytes going to the media repository. Null for
  /// uploads nobody announced — thumbnails, avatars — which are not shown.
  Transfer? uploadStarted(int length) {
    final index = _expected.indexWhere((e) => e.size == length);
    if (index < 0) return null;
    final expected = _expected.removeAt(index);
    return _start(TransferKind.upload, expected.name, length, expected.roomId);
  }

  Transfer downloadStarted({
    required String name,
    required int total,
    String? roomId,
  }) => _start(TransferKind.download, name, total, roomId);

  void progress(Transfer transfer, int done) {
    transfer.done = done;
    notifyListeners();
  }

  void finish(Transfer transfer, TransferState state) {
    if (!transfer.running) return;
    transfer.state = state;
    if (state == TransferState.done && transfer.total > 0) {
      transfer.done = transfer.total;
    }
    notifyListeners();
  }

  void cancel(Transfer transfer) {
    if (!transfer.running) return;
    transfer.onCancel?.call();
    finish(transfer, TransferState.cancelled);
  }

  void clearFinished() {
    _all.removeWhere((t) => !t.running);
    notifyListeners();
  }

  /// The running upload of a pending message, if it can be told apart.
  Transfer? uploadFor({
    required String roomId,
    required String name,
    required int size,
  }) {
    for (final transfer in _all.reversed) {
      if (transfer.kind == TransferKind.upload &&
          transfer.roomId == roomId &&
          transfer.name == name &&
          transfer.total == size) {
        return transfer;
      }
    }
    return null;
  }

  @visibleForTesting
  void reset() {
    _all.clear();
    _expected.clear();
    notifyListeners();
  }
}

/// Wraps the SDK's HTTP client to count the bytes of media uploads as they
/// go out, which the SDK itself does not.
class ProgressHttpClient extends http.BaseClient {
  ProgressHttpClient(this._inner, {Transfers? transfers})
    : _transfers = transfers ?? Transfers.instance;

  final http.Client _inner;
  final Transfers _transfers;

  static const _chunk = 64 * 1024;

  static bool _isUpload(http.BaseRequest request) =>
      request.method == 'POST' &&
      (request.url.path.endsWith('/media/v3/upload') ||
          request.url.path.endsWith('/media/r0/upload'));

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request is! http.Request || !_isUpload(request)) {
      return _inner.send(request);
    }
    final bytes = request.bodyBytes;
    final transfer = _transfers.uploadStarted(bytes.length);
    if (transfer == null) return _inner.send(request);

    var cancelled = false;
    transfer.onCancel = () => cancelled = true;

    // A generator rather than a `StreamedRequest`: a sink has no
    // backpressure, so every chunk would be queued at once, the count would
    // read 100 % before the first byte left, and cancelling would find nothing
    // left to stop. A generator only runs on when the socket asks for more.
    Stream<List<int>> body() async* {
      for (var at = 0; at < bytes.length; at += _chunk) {
        if (cancelled) throw const _UploadCancelled();
        final end = math.min(at + _chunk, bytes.length);
        yield Uint8List.sublistView(bytes, at, end);
        // Past the yield, the consumer has taken the chunk.
        _transfers.progress(transfer, end);
      }
    }

    final streamed = _BodyRequest(request.method, request.url, body())
      ..headers.addAll(request.headers)
      ..contentLength = bytes.length
      ..followRedirects = request.followRedirects
      ..maxRedirects = request.maxRedirects
      ..persistentConnection = request.persistentConnection;

    try {
      final response = await _inner.send(streamed);
      _transfers.finish(
        transfer,
        response.statusCode == 200 ? TransferState.done : TransferState.failed,
      );
      return response;
    } catch (_) {
      _transfers.finish(
        transfer,
        cancelled ? TransferState.cancelled : TransferState.failed,
      );
      rethrow;
    }
  }

  @override
  void close() => _inner.close();
}

/// A request whose body is a stream handed in whole, so the stream's own
/// backpressure reaches the producer — see [ProgressHttpClient.send].
class _BodyRequest extends http.BaseRequest {
  _BodyRequest(super.method, super.url, this._body);

  final Stream<List<int>> _body;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_body);
  }
}

class _UploadCancelled implements Exception {
  const _UploadCancelled();

  @override
  String toString() => l10n.uploadCancelled;
}
