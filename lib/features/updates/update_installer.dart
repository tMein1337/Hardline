// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_info.dart';
import '../chat/attachments/attachment_picker_source.dart';
import 'release_feed.dart';
import '../../l10n/l10n.dart';
import 'release_signature.dart';

/// How this particular installation can be brought up to date.
enum InstallMethod {
  /// Installed by the Inno Setup installer: run the new one silently.
  windowsSetup,

  /// The macOS app: fetch the disk image to a place the user picks, verify
  /// it, and open it.
  ///
  /// The user picks the place on purpose. macOS marks a file a sandboxed app
  /// writes on its own as quarantined "without user consent"; that mark is
  /// carried onto the app copied out of the image, and the kernel then refuses
  /// to run it at all — not even "Open Anyway" gets past it. A file written to
  /// a location chosen in the save panel, with the
  /// `files.user-selected.executable` entitlement, counts as the user's.
  macosImage,

  /// Running out of the Nix store, which is read-only and belongs to the
  /// system configuration. Only the user's own rebuild can update it.
  nix,

  /// Anything else — the portable Windows zip, a local build. Only the
  /// release page is offered.
  manual,
}

/// Works out the [InstallMethod] for the running executable.
InstallMethod detectInstallMethod() {
  final exe = Platform.resolvedExecutable;
  if (Platform.isWindows) {
    // The uninstaller sits beside the executable only in an installed copy.
    // An unpacked zip has none, and running setup there would put a second,
    // installed Hardline next to the one being used.
    final uninstaller = File(p.join(p.dirname(exe), 'unins000.exe'));
    return uninstaller.existsSync()
        ? InstallMethod.windowsSetup
        : InstallMethod.manual;
  }
  if (Platform.isMacOS) return InstallMethod.macosImage;
  if (exe.startsWith('/nix/store/')) return InstallMethod.nix;
  return InstallMethod.manual;
}

/// Something went wrong fetching or verifying an update, phrased for the user.
class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The user closed the save panel. Not an error; nothing happened.
class UpdateCancelled implements Exception {
  const UpdateCancelled();
}

/// Headers for every request the updater sends. GitHub refuses requests
/// without a User-Agent; this one names the app and nothing about the user.
Map<String, String> updateRequestHeaders({bool api = false}) => {
  'User-Agent': '$kAppName/$kAppVersion',
  if (api) 'Accept': 'application/vnd.github+json',
  if (api) 'X-GitHub-Api-Version': '2022-11-28',
};

/// Downloads release files, checks them against the release's checksums, and
/// hands them to the operating system.
class UpdateInstaller {
  UpdateInstaller({
    required this.client,
    required this.method,
    Future<Directory> Function()? downloadDirectory,
    Future<String?> Function(String suggestedName)? chooseSaveLocation,
    this.trustedKeys = kReleaseSigningKeys,
  }) : _downloadDirectory = downloadDirectory ?? _defaultDownloadDirectory,
       _chooseSaveLocation = chooseSaveLocation ?? _defaultChooseSaveLocation;

  final http.Client client;
  final InstallMethod method;

  /// Whose signature on the checksums is accepted. Overridden in tests.
  final List<String> trustedKeys;
  final Future<Directory> Function() _downloadDirectory;
  final Future<String?> Function(String suggestedName) _chooseSaveLocation;

  static Future<String?> _defaultChooseSaveLocation(String suggestedName) =>
      chooseSaveLocation(suggestedName: suggestedName);

  static Future<Directory> _defaultDownloadDirectory() async {
    final temp = await getTemporaryDirectory();
    // Recursive: on macOS the temporary directory is a per-app folder under
    // the sandbox's Caches that does not exist until somebody creates it.
    return Directory(
      p.join(temp.path, 'hardline-update'),
    ).create(recursive: true);
  }

  /// The file this installation needs from [release], or null when it cannot
  /// install one itself.
  String? assetNameFor(ReleaseInfo release) => switch (method) {
    InstallMethod.windowsSetup => release.windowsSetupName,
    InstallMethod.macosImage => release.macosImageName,
    InstallMethod.nix || InstallMethod.manual => null,
  };

  /// True when [release] carries everything [install] needs.
  bool canInstall(ReleaseInfo release) {
    final name = assetNameFor(release);
    return name != null &&
        release.asset(name) != null &&
        release.asset(ReleaseInfo.checksumsAssetName) != null &&
        release.asset(ReleaseInfo.checksumsSignatureAssetName) != null;
  }

  /// Fetches [assetName] from [release] and returns it only if its SHA-256
  /// matches the release's `SHA256SUMS.txt`, and that file carries the
  /// maintainer's signature (`SHA256SUMS.txt.sig`).
  ///
  /// The checksums catch a broken or swapped download. The signature, made
  /// with a key that is not on GitHub, catches a release whose files and
  /// checksums were replaced together by someone with access to the
  /// repository.
  ///
  /// Written to [target] when given, otherwise to the download directory.
  Future<File> downloadVerified(
    ReleaseInfo release,
    String assetName, {
    void Function(double? progress)? onProgress,
    File? target,
  }) async => (await _downloadVerified(
    release,
    assetName,
    onProgress: onProgress,
    target: target,
  )).file;

  /// [downloadVerified], also returning the file's SHA-256 as lowercase hex.
  Future<({File file, String sha256})> _downloadVerified(
    ReleaseInfo release,
    String assetName, {
    void Function(double? progress)? onProgress,
    File? target,
  }) async {
    final asset = release.asset(assetName);
    if (asset == null) {
      throw UpdateException(l10n.releaseTagHasNo(release.tag, assetName));
    }
    final sumsAsset = release.asset(ReleaseInfo.checksumsAssetName);
    if (sumsAsset == null) {
      throw UpdateException(
        l10n.releaseTagHasNoChecksumsAssetName(
          release.tag,
          ReleaseInfo.checksumsAssetName,
        ),
      );
    }

    final sumsResponse = await client.get(
      sumsAsset.url,
      headers: updateRequestHeaders(),
    );
    if (sumsResponse.statusCode != 200) {
      throw UpdateException(
        l10n.couldNotFetchChecksums(sumsResponse.statusCode),
      );
    }
    await _verifySignature(release, sumsResponse.bodyBytes);
    final expected = parseChecksums(
      utf8.decode(sumsResponse.bodyBytes, allowMalformed: true),
    )[assetName];
    if (expected == null) {
      throw UpdateException(
        l10n.checksumsassetnameHasNoEntry(
          ReleaseInfo.checksumsAssetName,
          assetName,
        ),
      );
    }

    final request = http.Request('GET', asset.url)
      ..headers.addAll(updateRequestHeaders());
    final response = await client.send(request);
    if (response.statusCode != 200) {
      await response.stream.drain<void>();
      throw UpdateException(
        l10n.couldNotDownloadAssetName(assetName, response.statusCode),
      );
    }

    final destination =
        target ?? File(p.join((await _downloadDirectory()).path, assetName));
    // A chosen target is written in place: the macOS sandbox grants access
    // to exactly the file picked in the save panel, not to a sibling `.part`.
    final partial = target ?? File('${destination.path}.part');
    final total = response.contentLength ?? asset.size;
    final digest = _DigestSink();
    final hasher = sha256.startChunkedConversion(digest);
    final sink = partial.openWrite();
    var received = 0;
    try {
      await for (final chunk in response.stream) {
        sink.add(chunk);
        hasher.add(chunk);
        received += chunk.length;
        onProgress?.call(
          total == null || total <= 0 ? null : (received / total).clamp(0, 1),
        );
      }
    } finally {
      await sink.close();
      hasher.close();
    }

    if (digest.value.toString() != expected) {
      await partial.delete();
      throw UpdateException(l10n.downloadDoesNotMatch);
    }
    if (partial.path == destination.path) {
      return (file: destination, sha256: expected);
    }
    if (await destination.exists()) await destination.delete();
    return (file: await partial.rename(destination.path), sha256: expected);
  }

  Future<void> _verifySignature(ReleaseInfo release, List<int> sums) async {
    final signatureAsset = release.asset(
      ReleaseInfo.checksumsSignatureAssetName,
    );
    if (signatureAsset == null) {
      throw UpdateException(l10n.releaseNotSigned(release.tag));
    }
    final response = await client.get(
      signatureAsset.url,
      headers: updateRequestHeaders(),
    );
    final valid =
        response.statusCode == 200 &&
        await verifyReleaseSignature(
          message: sums,
          signature: utf8.decode(response.bodyBytes, allowMalformed: true),
          trustedKeys: trustedKeys,
        );
    if (!valid) {
      throw UpdateException(l10n.releaseSignatureInvalid(release.tag));
    }
  }

  /// Downloads, verifies and starts installing [release].
  ///
  /// On Windows this does not return: the running app has to be gone before
  /// setup can replace its files, so it exits and setup starts it again.
  Future<void> install(
    ReleaseInfo release, {
    void Function(double? progress)? onProgress,
  }) async {
    final name = assetNameFor(release);
    if (name == null) {
      throw UpdateException(l10n.installationCannotUpdateItself);
    }
    switch (method) {
      case InstallMethod.windowsSetup:
        final setup = await _downloadVerified(
          release,
          name,
          onProgress: onProgress,
        );
        await _runWindowsSetup(setup.file, setup.sha256);
      case InstallMethod.macosImage:
        // See [InstallMethod.macosImage] for why the user picks the place.
        final path = await _chooseSaveLocation(name);
        if (path == null) throw const UpdateCancelled();
        final file = await downloadVerified(
          release,
          name,
          onProgress: onProgress,
          target: File(path),
        );
        // Through Launch Services: it hands the image to Finder, which mounts
        // it, without the app running anything itself.
        if (!await launchUrl(Uri.file(file.path))) {
          throw UpdateException(l10n.couldNotOpenPath(p.basename(file.path)));
        }
      case InstallMethod.nix || InstallMethod.manual:
        break;
    }
  }

  Future<void> _runWindowsSetup(File setup, String sha256) async {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final programFiles = Platform.environment['ProgramFiles'];
    // A machine-wide install lives under Program Files and needs elevation to
    // replace; setup asks for it itself. Saying which kind keeps setup from
    // putting a per-user copy beside the machine-wide one.
    final allUsers =
        programFiles != null &&
        p.isWithin(programFiles.toLowerCase(), exeDir.toLowerCase());
    final arguments = windowsSetupArguments(allUsers: allUsers);

    // Setup refuses to run while the app's mutex is held, and the app cannot
    // let go of it while it is still waiting for setup to start. A hidden
    // PowerShell bridges the two: it waits for this process to end, then
    // locks the file, checks it once more and starts setup.
    final (executable, launchArguments) = windowsSetupLaunchCommand(
      windowsSetupLauncherScript(
        processId: pid,
        setupPath: setup.path,
        sha256: sha256,
        arguments: arguments,
        appPath: Platform.resolvedExecutable,
      ),
    );
    await Process.start(
      executable,
      launchArguments,
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }
}

/// Inno Setup switches for an unattended upgrade. `/RELAUNCH=1` is read by
/// `tool/hardline.iss` to start the app again when setup has finished.
List<String> windowsSetupArguments({required bool allUsers}) => [
  '/SILENT',
  '/SUPPRESSMSGBOXES',
  '/NORESTART',
  '/RELAUNCH=1',
  allUsers ? '/ALLUSERS' : '/CURRENTUSER',
];

/// The PowerShell command that waits for [processId] to exit and then starts
/// setup. Every value is a single-quoted literal, so nothing in a path is
/// interpreted.
///
/// The setup file sits in the user's temporary folder, which any program the
/// user runs can write to, and for a machine-wide install it is started with
/// elevation. So between the check in the app and the start, another program
/// could put its own file in its place and receive the administrator rights
/// the user grants for the update. The script closes that gap:
///
/// * It opens the file sharing only reading. From then on nobody can change,
///   replace, rename or delete it.
/// * It checks the SHA-256 again, from that same open file, against the value
///   the app verified.
/// * It keeps the file open until setup has exited. Setup restarts itself
///   elevated for a machine-wide install, from the same path, and the
///   unelevated instance waits for the elevated one.
///
/// If the file cannot be opened or does not match, setup is not started and
/// the app at [appPath] is started again instead, so the user is not left
/// without it.
String windowsSetupLauncherScript({
  required int processId,
  required String setupPath,
  required String sha256,
  required List<String> arguments,
  required String appPath,
}) {
  String quote(String value) => "'${value.replaceAll("'", "''")}'";
  final file = quote(setupPath);
  return [
    'Wait-Process -Id $processId -ErrorAction SilentlyContinue',
    r"$ErrorActionPreference = 'Stop'",
    r'$setup = $null',
    'try {',
    "  \$setup = [System.IO.File]::Open($file, 'Open', 'Read', 'Read')",
    r'  $sha = [System.Security.Cryptography.SHA256]::Create()',
    r"  $hash = -join ($sha.ComputeHash($setup) | ForEach-Object { $_.ToString('x2') })",
    '  if (\$hash -ne ${quote(sha256.toLowerCase())}) { throw \'checksum\' }',
    '  \$process = Start-Process -FilePath $file '
        '-ArgumentList ${arguments.map(quote).join(',')} -PassThru',
    r'  $process.WaitForExit()',
    '} catch {',
    '  Start-Process -FilePath ${quote(appPath)}',
    '} finally {',
    r'  if ($setup) { $setup.Dispose() }',
    '}',
  ].join('\n');
}

/// How to start [script] so that it outlives the app.
///
/// A PowerShell started directly as a detached process gets no console and
/// exits before it runs its command. `cmd /c start` gives it a console of its
/// own (minimised, and hidden by PowerShell itself). The script goes in as
/// `-EncodedCommand`, Base64 of UTF-16LE, so cmd never sees quotes or other
/// characters it would interpret.
(String, List<String>) windowsSetupLaunchCommand(String script) {
  final utf16 = <int>[];
  for (final unit in script.codeUnits) {
    utf16
      ..add(unit & 0xff)
      ..add(unit >> 8);
  }
  return (
    'cmd.exe',
    [
      '/d',
      '/c',
      'start',
      '',
      '/min',
      'powershell.exe',
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-EncodedCommand',
      base64.encode(utf16),
    ],
  );
}

class _DigestSink implements Sink<Digest> {
  Digest? _value;

  Digest get value => _value!;

  @override
  void add(Digest data) => _value = data;

  @override
  void close() {}
}

/// The HTTP client the updater uses. Overridden in tests.
final updateHttpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

/// The installer for this machine. Overridden in tests.
final updateInstallerProvider = Provider<UpdateInstaller>(
  (ref) => UpdateInstaller(
    client: ref.watch(updateHttpClientProvider),
    method: detectInstallMethod(),
  ),
);
