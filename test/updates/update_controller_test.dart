// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/app_info.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/updates/patch_notes.dart';
import 'package:hardline/features/updates/release_feed.dart';
import 'package:hardline/features/updates/release_version.dart';
import 'package:hardline/features/updates/update_controller.dart';
import 'package:hardline/features/updates/update_installer.dart';
import 'package:hardline/features/updates/update_prefs.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final current = ReleaseVersion.tryParse(kAppVersion)!;
  final newer = ReleaseVersion(current.major, current.minor + 1, 0);
  final beta = ReleaseVersion(current.major, current.minor + 2, 0, ['beta']);

  Map<String, Object?> release(ReleaseVersion version, {bool pre = false}) => {
    'tag_name': 'v$version',
    'html_url': 'https://github.com/tMein1337/Hardline/releases/tag/v$version',
    'prerelease': pre,
    'assets': <Object>[],
    'body': '### Quick patch notes\n\n- New in $version',
  };

  late int requests;

  Future<ProviderContainer> container({
    int status = 200,
    Map<String, Object> prefs = const {},
  }) async {
    requests = 0;
    SharedPreferences.setMockInitialValues(prefs);
    final c = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
        updateHttpClientProvider.overrideWithValue(
          MockClient((request) async {
            requests++;
            expect(request.url, kReleasesApiUrl);
            return http.Response(
              jsonEncode([release(beta, pre: true), release(newer)]),
              status,
            );
          }),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('finds the newest stable release', () async {
    final c = await container();
    await c.read(updateControllerProvider.notifier).check();
    final status = c.read(updateControllerProvider);
    expect(status.phase, UpdatePhase.available);
    expect(status.release?.version, newer);
    expect(c.read(updateBannerReleaseProvider)?.version, newer);
  });

  test('a check keeps the patch notes for the version it leads to', () async {
    final c = await container();
    await c.read(updateControllerProvider.notifier).check();
    final prefs = c.read(prefsProvider);
    expect(savedPatchNotes(prefs)['$newer'], ['New in $newer']);

    // Neither an empty answer nor one without that release takes it away.
    await savePatchNotes(prefs, const []);
    expect(savedPatchNotes(prefs)['$newer'], ['New in $newer']);

    await prefs.setString('patch_notes_v1', '{"$newer":7}');
    expect(savedPatchNotes(prefs), isEmpty);
  });

  test('the pre-release channel offers the beta', () async {
    final c = await container(
      prefs: {'update_prefs_v1': '{"channel":"preRelease"}'},
    );
    expect(c.read(updatePrefsProvider).channel, UpdateChannel.preRelease);
    await c.read(updateControllerProvider.notifier).check();
    expect(c.read(updateControllerProvider).release?.version, beta);
  });

  test('a skipped version hides the banner, not the release', () async {
    final c = await container();
    await c.read(updatePrefsProvider.notifier).skip(newer.toString());
    await c.read(updateControllerProvider.notifier).check();
    expect(c.read(updateControllerProvider).release?.version, newer);
    expect(c.read(updateBannerReleaseProvider), isNull);
  });

  test('a failed manual check reports, an automatic one stays quiet', () async {
    final c = await container(status: 403);
    final controller = c.read(updateControllerProvider.notifier);
    await controller.check(automatic: true);
    expect(c.read(updateControllerProvider).phase, UpdatePhase.idle);
    await controller.check();
    expect(c.read(updateControllerProvider).phase, UpdatePhase.failed);
    expect(c.read(updateControllerProvider).error, contains('403'));
    expect(requests, 2);
  });

  test('a failed check after a found release is marked as a check', () async {
    SharedPreferences.setMockInitialValues({});
    var status = 200;
    final c = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
        updateHttpClientProvider.overrideWithValue(
          MockClient(
            (_) async => http.Response(jsonEncode([release(newer)]), status),
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    final controller = c.read(updateControllerProvider.notifier);

    await controller.check();
    expect(c.read(updateControllerProvider).checkFailed, isFalse);

    status = 500;
    await controller.check();
    final failed = c.read(updateControllerProvider);
    expect(failed.phase, UpdatePhase.failed);
    // The release stays for the settings pane, but a retry has to check.
    expect(failed.release?.version, newer);
    expect(failed.checkFailed, isTrue);

    status = 200;
    await controller.check();
    expect(c.read(updateControllerProvider).checkFailed, isFalse);
  });

  test('a failed check names the actual reason', () {
    expect(
      updateCheckErrorMessage(
        const SocketException(
          "Failed host lookup: 'api.github.com'",
          osError: OSError('No such host is known.', 11001),
        ),
      ),
      contains('DNS'),
    );
    final refused = updateCheckErrorMessage(
      const SocketException(
        'Connection refused',
        osError: OSError('Connection refused', 111),
      ),
    );
    expect(refused, contains('Connection refused.'));
    expect(refused, contains('firewall'));
    final handshake = updateCheckErrorMessage(
      const HandshakeException(
        'Handshake error in client',
        OSError('CERTIFICATE_VERIFY_FAILED: unable to get local issuer'),
      ),
    );
    expect(handshake, contains('CERTIFICATE_VERIFY_FAILED'));
    expect(handshake, contains('HTTPS'));
    expect(
      updateCheckErrorMessage(TimeoutException('slow')),
      contains('30 seconds'),
    );
    expect(
      updateCheckErrorMessage(const FormatException('bad json')),
      contains('could not be read'),
    );
    expect(
      updateCheckErrorMessage(http.ClientException('Connection reset')),
      contains('Connection reset'),
    );
    expect(updateCheckErrorMessage(StateError('odd')), contains('odd'));
  });

  test('a manual check that cannot connect says why', () async {
    SharedPreferences.setMockInitialValues({});
    final c = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
        updateHttpClientProvider.overrideWithValue(
          MockClient(
            (_) => throw const SocketException(
              "Failed host lookup: 'api.github.com'",
            ),
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    await c.read(updateControllerProvider.notifier).check();
    final status = c.read(updateControllerProvider);
    expect(status.phase, UpdatePhase.failed);
    expect(status.error, contains('DNS'));
  });

  test('prefs survive a round trip and default sensibly', () async {
    const state = UpdatePrefsState(
      checkAutomatically: false,
      channel: UpdateChannel.preRelease,
      skippedVersion: '0.5.0',
    );
    expect(UpdatePrefsState.fromJson(state.toJson()), state);
    expect(
      UpdatePrefsState.fromJson({
        'channel': 'nonsense',
        'checkAutomatically': 1,
      }),
      const UpdatePrefsState(),
    );
  });

  test('the driver checks after the delay only while enabled', () async {
    final c = await container(
      prefs: {'update_prefs_v1': '{"checkAutomatically":false}'},
    );
    c.listen(updateDriverProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    expect(requests, 0);
  });
}
