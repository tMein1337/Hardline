// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/updates/release_feed.dart';
import 'package:hardline/features/updates/update_installer.dart';
import 'package:hardline/l10n/l10n.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'sshsig.dart';

const _base = 'https://github.com/tMein1337/Hardline/releases/download/v0.5.0';
const _setup = 'hardline-0.5.0-windows-setup.exe';

ReleaseInfo _release({bool withSums = true, bool signed = true}) =>
    parseReleases([
      {
        'tag_name': 'v0.5.0',
        'html_url': 'https://github.com/tMein1337/Hardline/releases/tag/v0.5.0',
        'assets': [
          {'name': _setup, 'browser_download_url': '$_base/$_setup'},
          if (withSums)
            {
              'name': 'SHA256SUMS.txt',
              'browser_download_url': '$_base/SHA256SUMS.txt',
            },
          if (withSums && signed)
            {
              'name': 'SHA256SUMS.txt.sig',
              'browser_download_url': '$_base/SHA256SUMS.txt.sig',
            },
        ],
      },
    ]).single;

void main() {
  late Directory dir;
  late TestSigner signer;
  final payload = utf8.encode('pretend this is an installer');

  setUpAll(() async => signer = await TestSigner.create());
  setUp(() => dir = Directory.systemTemp.createTempSync('hardline_update'));
  tearDown(() => dir.deleteSync(recursive: true));

  UpdateInstaller installer(
    String sums, {
    List<int>? body,
    String? signature,
  }) => UpdateInstaller(
    trustedKeys: [signer.publicKey],
    client: MockClient((request) async {
      expect(request.headers['User-Agent'], startsWith('Hardline/'));
      final name = request.url.pathSegments.last;
      if (name == 'SHA256SUMS.txt') return http.Response(sums, 200);
      if (name == 'SHA256SUMS.txt.sig') {
        return http.Response(
          signature ?? await signer.sign(utf8.encode(sums)),
          200,
        );
      }
      if (name == _setup) return http.Response.bytes(body ?? payload, 200);
      return http.Response('', 404);
    }),
    method: InstallMethod.windowsSetup,
    downloadDirectory: () async => dir,
  );

  test('keeps a download whose hash matches', () async {
    final sums = '${sha256.convert(payload)}  $_setup\n';
    final progress = <double?>[];
    final file = await installer(
      sums,
    ).downloadVerified(_release(), _setup, onProgress: progress.add);
    expect(file.readAsBytesSync(), payload);
    expect(progress.last, 1.0);
    expect(
      dir.listSync().map((e) => e.path.split(Platform.pathSeparator).last),
      [_setup],
    );
  });

  test('throws away a download whose hash does not match', () async {
    final sums = '${sha256.convert(payload)}  $_setup\n';
    await expectLater(
      installer(
        sums,
        body: utf8.encode('tampered'),
      ).downloadVerified(_release(), _setup),
      throwsA(isA<UpdateException>()),
    );
    expect(dir.listSync(), isEmpty);
  });

  test('refuses without a checksum for the file', () async {
    await expectLater(
      installer('').downloadVerified(_release(), _setup),
      throwsA(isA<UpdateException>()),
    );
    await expectLater(
      installer('').downloadVerified(_release(withSums: false), _setup),
      throwsA(isA<UpdateException>()),
    );
    expect(dir.listSync(), isEmpty);
  });

  test('refuses checksums without the maintainer signature', () async {
    final sums = '${sha256.convert(payload)}  $_setup\n';
    await expectLater(
      installer(sums).downloadVerified(_release(signed: false), _setup),
      throwsA(isA<UpdateException>()),
    );
    // Checksums and setup swapped together, signed by someone else.
    final stranger = await TestSigner.create();
    await expectLater(
      installer(
        sums,
        signature: await stranger.sign(utf8.encode(sums)),
      ).downloadVerified(_release(), _setup),
      throwsA(isA<UpdateException>()),
    );
    expect(dir.listSync(), isEmpty);
  });

  test('writes to the chosen target instead of the download folder', () async {
    final sums = '${sha256.convert(payload)}  $_setup\n';
    final target = File('${dir.path}/chosen/$_setup')..parent.createSync();
    final file = await installer(
      sums,
    ).downloadVerified(_release(), _setup, target: target);
    expect(file.path, target.path);
    expect(file.readAsBytesSync(), payload);
    // Nothing beside it: the sandbox only allows the chosen file itself.
    expect(target.parent.listSync(), hasLength(1));
  });

  test('a chosen target that fails the check is removed', () async {
    final sums = '${sha256.convert(payload)}  $_setup\n';
    final target = File('${dir.path}/chosen/$_setup')..parent.createSync();
    await expectLater(
      installer(
        sums,
        body: utf8.encode('tampered'),
      ).downloadVerified(_release(), _setup, target: target),
      throwsA(isA<UpdateException>()),
    );
    expect(target.existsSync(), isFalse);
  });

  test('macOS: closing the save panel cancels without downloading', () async {
    var requests = 0;
    final mac = UpdateInstaller(
      client: MockClient((_) async {
        requests++;
        return http.Response('', 404);
      }),
      method: InstallMethod.macosImage,
      chooseSaveLocation: (_) async => null,
    );
    final release = parseReleases([
      {
        'tag_name': 'v0.5.0',
        'html_url': 'https://github.com/tMein1337/Hardline/releases/tag/v0.5.0',
        'assets': [
          for (final name in [
            'hardline-0.5.0-macos.dmg',
            'SHA256SUMS.txt',
            'SHA256SUMS.txt.sig',
          ])
            {'name': name, 'browser_download_url': '$_base/$name'},
        ],
      },
    ]).single;
    expect(mac.canInstall(release), isTrue);
    await expectLater(mac.install(release), throwsA(isA<UpdateCancelled>()));
    expect(requests, 0);
  });

  test('canInstall needs the platform file and the sums', () {
    final windows = installer('');
    expect(windows.canInstall(_release()), isTrue);
    expect(windows.canInstall(_release(withSums: false)), isFalse);
    expect(windows.canInstall(_release(signed: false)), isFalse);
    final nix = UpdateInstaller(
      client: MockClient((_) async => http.Response('', 404)),
      method: InstallMethod.nix,
    );
    expect(nix.canInstall(_release()), isFalse);
  });

  test('the PowerShell launcher quotes every value', () {
    final script = windowsSetupLauncherScript(
      processId: 42,
      setupPath: r"C:\Users\O'Brien\Temp\setup.exe",
      sha256: 'AB12',
      arguments: windowsSetupArguments(allUsers: false),
      appPath: r"C:\Users\O'Brien\Hardline\hardline.exe",
    );
    expect(script, contains("Open('C:\\Users\\O''Brien\\Temp\\setup.exe', "));
    expect(
      script,
      contains(
        r"Start-Process -FilePath 'C:\Users\O''Brien\Temp\setup.exe' "
        "-ArgumentList '/SILENT','/SUPPRESSMSGBOXES','/NORESTART',"
        "'/RELAUNCH=1','/CURRENTUSER' -PassThru",
      ),
    );
    expect(
      script,
      contains(
        r"Start-Process -FilePath 'C:\Users\O''Brien\Hardline\hardline.exe'",
      ),
    );
    expect(windowsSetupArguments(allUsers: true).last, '/ALLUSERS');
  });

  // The setup file waits in %TEMP%, which every program of the user can
  // write to. Between the app's check and the (elevated) start it must be
  // locked and checked again, and stay locked while setup runs.
  test('the launcher locks setup and checks it again before starting it', () {
    final script = windowsSetupLauncherScript(
      processId: 42,
      setupPath: r'C:\Temp\setup.exe',
      sha256: 'AB12',
      arguments: windowsSetupArguments(allUsers: true),
      appPath: r'C:\Hardline\hardline.exe',
    );
    final lines = script.split('\n');
    int line(String part) => lines.indexWhere((l) => l.contains(part));

    final waited = line('Wait-Process -Id 42');
    // Share mode Read: nobody may write, rename or delete it while open.
    final locked = line(r"::Open('C:\Temp\setup.exe', 'Open', 'Read', 'Read')");
    final hashed = line(r'ComputeHash($setup)');
    final compared = line(r"if ($hash -ne 'ab12') { throw");
    final started = line(r"Start-Process -FilePath 'C:\Temp\setup.exe'");
    final waitedForSetup = line(r'$process.WaitForExit()');
    final released = line(r'$setup.Dispose()');
    for (final index in [
      waited,
      locked,
      hashed,
      compared,
      started,
      waitedForSetup,
      released,
    ]) {
      expect(index, isNonNegative, reason: script);
    }
    expect(
      [waited, locked, hashed, compared, started, waitedForSetup, released],
      orderedEquals(
        [waited, locked, hashed, compared, started, waitedForSetup, released]
          ..sort(),
      ),
    );
    // A failed check restarts the app instead of leaving the user without it.
    expect(
      lines[line('} catch {') + 1].trim(),
      r"Start-Process -FilePath 'C:\Hardline\hardline.exe'",
    );
  });

  test('setup is launched through cmd start with an encoded command', () {
    const script = "Start-Process -FilePath 'C:\\Temp\\Ünïcode & \"x\".exe'";
    final (executable, arguments) = windowsSetupLaunchCommand(script);
    expect(executable, 'cmd.exe');
    expect(arguments.sublist(0, 6), [
      '/d',
      '/c',
      'start',
      '',
      '/min',
      'powershell.exe',
    ]);
    expect(arguments[arguments.length - 2], '-EncodedCommand');
    final bytes = base64.decode(arguments.last);
    final units = [
      for (var i = 0; i < bytes.length; i += 2) bytes[i] | (bytes[i + 1] << 8),
    ];
    expect(String.fromCharCodes(units), script);
    expect(arguments.last, matches(RegExp(r'^[A-Za-z0-9+/=]+$')));
  });

  // Protocol values are not text for people: PowerShell knows no
  // `-WindowStyle Ausgeblendet`, and GitHub no `Annehmen` header.
  test('protocol values stay English in every app language', () {
    for (final locale in kSupportedLocales) {
      setL10nLocale(locale);
      final (_, arguments) = windowsSetupLaunchCommand('echo ok');
      final style = arguments.indexOf('-WindowStyle');
      expect(arguments[style + 1], 'Hidden', reason: '$locale');
      expect(
        updateRequestHeaders(api: true)['Accept'],
        'application/vnd.github+json',
        reason: '$locale',
      );
    }
    setL10nLocale(const Locale('en'));
  });
}
