// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/platform/mark_of_the_web.dart';
import 'package:hardline/features/chat/attachments/open_policy.dart';

void main() {
  // Assembled from code points, as in safe_filename.dart, so this file does
  // not reorder itself for whoever reads it.
  final rlo = String.fromCharCode(0x202E);
  final zeroWidth = String.fromCharCode(0x200B);
  final control = String.fromCharCode(0x0001);

  group('never offered for opening', () {
    final names = <String>[
      'invoice.exe',
      'invoice.exe.',
      'invoice.exe ',
      'invoice.exe. . .',
      'invoice.ex${zeroWidth}e',
      'invoice.e${control}xe',
      'photo_${rlo}gnp.lpc',
      'a.hta.',
      'a.pif', 'a.cpl', 'a.msc', 'a.chm', 'a.iso', 'a.vhdx', 'a.rdp', //
      'a.vbe', 'a.wsh', 'a.application', 'a.settingcontent-ms',
      'a.library-ms', 'a.search-ms', 'a.docm', 'a.xll', 'a.doc', 'a.svg',
      'a.html', 'a.zip', 'a.lnk', 'a.desktop', 'a.sh', 'noextension',
      'photo.png.exe', 'photo.png:evil.exe',
    ];
    for (final name in names) {
      test(Uri.encodeComponent(name), () => expect(isSafeToOpen(name), false));
    }
  });

  test('ordinary documents and media can be opened', () {
    for (final name in [
      'photo.PNG',
      'scan.jpeg',
      'report.pdf',
      'notes.txt',
      'sheet.xlsx',
      'song.mp3',
      'clip.mp4',
      'invoice.pdf.',
    ]) {
      expect(isSafeToOpen(name), true, reason: name);
    }
  });

  test('the shown name is the written name, without direction tricks', () {
    expect(attachmentFileName('photo_${rlo}gnp.lpc'), 'photo_gnp.lpc');
    expect(attachmentFileName('invoice.exe.'), 'invoice.exe');
    expect(attachmentFileName(r'..\..\evil.dll'), 'evil.dll');
  });

  test('the zone stream says Internet', () async {
    final dir = Directory.systemTemp.createTempSync('hardline_motw');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}${Platform.pathSeparator}photo.png';
    File(path).writeAsStringSync('x');
    await writeZoneIdentifier(path);
    final stream = File('$path:Zone.Identifier').readAsStringSync();
    expect(stream, contains('[ZoneTransfer]'));
    expect(stream, contains('ZoneId=3'));
    // The file itself is untouched.
    expect(File(path).readAsStringSync(), 'x');
  });
}
