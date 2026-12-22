// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import 'bounded_image.dart';

/// The picture at [uri] on the homeserver, unencrypted, for [Image].
///
/// In a browser it is loaded through [client], the account's own HTTP client,
/// which keeps it in the account's media cache (`media_cache.dart`).
/// [NetworkImage] would leave it in the browser's HTTP cache, where it
/// outlives logging out.
BoundedImage homeserverImage(
  Uri uri, {
  required Map<String, String> headers,
  required http.Client client,
}) => BoundedImage(
  kIsWeb
      ? ClientImage(uri, headers: headers, client: client)
      : NetworkImage(uri.toString(), headers: headers),
);

/// [NetworkImage], loaded through [client].
@immutable
class ClientImage extends ImageProvider<ClientImage> {
  const ClientImage(this.uri, {required this.headers, required this.client});

  final Uri uri;
  final Map<String, String> headers;
  final http.Client client;

  @override
  Future<ClientImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<ClientImage>(this);

  @override
  ImageStreamCompleter loadImage(
    ClientImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _load(decode),
    scale: 1,
    debugLabel: uri.toString(),
  );

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final response = await client.get(uri, headers: headers);
    final bytes = response.bodyBytes;
    if (response.statusCode != 200 || bytes.isEmpty) {
      throw NetworkImageLoadException(
        statusCode: response.statusCode,
        uri: uri,
      );
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is ClientImage &&
      other.uri == uri &&
      identical(other.client, client) &&
      mapEquals(other.headers, headers);

  @override
  int get hashCode =>
      Object.hash(uri, client, Object.hashAllUnordered(headers.values));
}
