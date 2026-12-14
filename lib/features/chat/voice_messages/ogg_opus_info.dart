// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

/// The length of an Ogg/Opus file, read from its pages.
///
/// The recorder's own duration counter assumes the microphone delivered the
/// rate that was asked for; the file knows better. Opus counts every page's
/// position in 48 kHz samples whatever the input rate was, so the last page's
/// granule position minus the pre-skip from the `OpusHead` header is exactly
/// the audio's length.
///
/// Returns null when [bytes] is not Ogg/Opus or has no audio page.
Duration? oggOpusDuration(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  var offset = 0;
  int? preSkip;
  int? lastGranule;

  while (offset + 27 <= bytes.length) {
    if (bytes[offset] != 0x4f || // O
        bytes[offset + 1] != 0x67 || // g
        bytes[offset + 2] != 0x67 || // g
        bytes[offset + 3] != 0x53) {
      // S
      return null;
    }
    final granule = data.getInt64(offset + 6, Endian.little);
    final segments = bytes[offset + 26];
    final tableEnd = offset + 27 + segments;
    if (tableEnd > bytes.length) break;
    var bodyLength = 0;
    for (var i = offset + 27; i < tableEnd; i++) {
      bodyLength += bytes[i];
    }
    final bodyStart = tableEnd;
    if (bodyStart + bodyLength > bytes.length) break;

    if (preSkip == null) {
      // The first page holds the identification header alone.
      if (bodyLength < 19 || !_startsWith(bytes, bodyStart, 'OpusHead')) {
        return null;
      }
      preSkip = data.getUint16(bodyStart + 10, Endian.little);
    } else if (granule >= 0) {
      // -1 marks a page on which no packet ends.
      lastGranule = granule;
    }
    offset = bodyStart + bodyLength;
  }

  if (preSkip == null || lastGranule == null) return null;
  final samples = lastGranule - preSkip;
  if (samples <= 0) return null;
  return Duration(microseconds: samples * 1000000 ~/ 48000);
}

bool _startsWith(Uint8List bytes, int offset, String magic) {
  if (offset + magic.length > bytes.length) return false;
  for (var i = 0; i < magic.length; i++) {
    if (bytes[offset + i] != magic.codeUnitAt(i)) return false;
  }
  return true;
}
