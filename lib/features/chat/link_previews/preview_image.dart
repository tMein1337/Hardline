// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../common/bounded_image.dart';
import 'link_preview.dart';

/// A picture a preview names on a website. Loaded only from a site the lists
/// allow, the same rule as for the page itself; otherwise [fallback] stands
/// in, and the site never hears from this computer.
class PreviewNetworkImage extends ConsumerWidget {
  const PreviewNetworkImage({
    super.key,
    required this.url,
    required this.fallback,
  });

  final Uri url;
  final Widget fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = ref.watch(previewImageProvider(url)).value;
    if (bytes == null) return fallback;
    return Image(
      image: BoundedImage(MemoryImage(bytes)),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}
