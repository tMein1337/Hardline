// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

/// A minimal Ogg/Opus stream: the OpusHead page, the OpusTags page and one
/// audio page ending at [granule] (48 kHz samples, pre-skip included).
///
/// Enough for the page walk; the CRC is left zero, which the reader does not
/// check.
Uint8List oggOpusFixture({required int granule, int preSkip = 312}) {
  final head = BytesBuilder()
    ..add('OpusHead'.codeUnits)
    ..addByte(1) // version
    ..addByte(1) // channels
    ..add(_le16(preSkip))
    ..add(_le32(16000))
    ..add(_le16(0))
    ..addByte(0);
  final tags = BytesBuilder()
    ..add('OpusTags'.codeUnits)
    ..add(_le32(0))
    ..add(_le32(0));
  final out = BytesBuilder()
    ..add(_page(head.toBytes(), granule: 0, sequence: 0, flags: 2))
    ..add(_page(tags.toBytes(), granule: 0, sequence: 1))
    ..add(_page(List.filled(40, 7), granule: granule, sequence: 2, flags: 4));
  return out.toBytes();
}

List<int> _page(
  List<int> body, {
  required int granule,
  required int sequence,
  int flags = 0,
}) {
  final header = ByteData(27)
    ..setUint8(0, 0x4f)
    ..setUint8(1, 0x67)
    ..setUint8(2, 0x67)
    ..setUint8(3, 0x53)
    ..setUint8(5, flags)
    ..setInt64(6, granule, Endian.little)
    ..setUint32(14, 1, Endian.little)
    ..setUint32(18, sequence, Endian.little)
    ..setUint8(26, 1);
  return [...header.buffer.asUint8List(), body.length, ...body];
}

List<int> _le16(int value) => [value & 0xff, value >> 8 & 0xff];
List<int> _le32(int value) => [
  value & 0xff,
  value >> 8 & 0xff,
  value >> 16 & 0xff,
  value >> 24 & 0xff,
];
