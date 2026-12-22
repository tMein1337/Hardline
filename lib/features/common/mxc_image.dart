// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/avatar_uri_provider.dart';
import '../../core/providers/injected_providers.dart';
import 'homeserver_image.dart';

@immutable
class _ThumbRequest {
  const _ThumbRequest(this.mxc, this.size);

  final String mxc;
  final int size;

  @override
  bool operator ==(Object other) =>
      other is _ThumbRequest && other.mxc == mxc && other.size == size;

  @override
  int get hashCode => Object.hash(mxc, size);
}

final _thumbnailProvider = FutureProvider.family<Uri?, _ThumbRequest>((
  ref,
  request,
) async {
  final client = ref.watch(clientProvider);
  try {
    return await Uri.parse(request.mxc).getThumbnailUri(
      client,
      width: request.size,
      height: request.size,
      method: ThumbnailMethod.scale,
      animated: true,
    );
  } catch (error) {
    debugPrint('Could not resolve ${request.mxc}: $error');
    return null;
  }
});

/// An image from the homeserver, scaled to fit [size] — stickers, emotes.
class MxcThumbnail extends ConsumerWidget {
  const MxcThumbnail({super.key, required this.mxc, required this.size});

  final String mxc;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).round();
    final resolved = ref.watch(_thumbnailProvider(_ThumbRequest(mxc, pixels)));
    final empty = SizedBox.square(dimension: size);
    return resolved.maybeWhen(
      data: (uri) => uri == null
          ? empty
          : Image(
              image: homeserverImage(
                uri,
                headers: ref.watch(mediaRequestHeaders),
                client: ref.watch(clientProvider).httpClient,
              ),
              width: size,
              height: size,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => empty,
              gaplessPlayback: true,
            ),
      orElse: () => empty,
    );
  }
}
