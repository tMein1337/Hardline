// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Drives EncryptionSetup against the SDK's own fake homeserver with real
// cryptography, so the recovery key it hands back is checked by actually
// opening secret storage with it.
//
// That needs vodozemac's native library, which `flutter test` cannot load from
// the plugin. Build it from flutter_vodozemac's `rust/` folder
// (`cargo build --release`) and point HARDLINE_VODOZEMAC_LIB at the folder
// holding `libvodozemac_bindings_dart.so` (or the .dll/.dylib). Without it the
// group is skipped.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/settings/encryption/encryption_setup.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

// The olm account FakeMatrixApi's device keys belong to, from the SDK's tests.
const _pickledOlmAccount =
    'huxcPifHlyiQsX7cZeMMITbka3hLeUT3ss6DLL6dV7knaD4wgAYK6gcWknkixnX8C5KMIyxzyt'
    'xiNqAOhDFRE5NsET8hr2dQ8OvXX7M95eQ7/3dPi7FkPUIbvneTSGgJYNDxJdHsDJ8OBHZ3Boq'
    'UJFDbTzFfVJjEzN4G9XQwPDafZ2p5WyerOK8Twj/rvk5N+ERmkt1XgVLQl66we/BO1ugTeM3Y'
    'pDHm5lTzFUitJGTIuuONsKG9mmzdAmVUJ9YIrSxwmOBdegbGA+LAl5acg5VOol3KxRgZUMJQR'
    'Q58zpBAs72oauHizv1QVoQ7uIUiCUeb9lym+TEjmApvhru/1CPHU90K5jHNZ57wb/4V9VsqBW'
    'uoNibzDWG35YTFLcx0o+1lrCIjm1QjuC0777G+L1HNw5wnppV3z/k0YujjuPS3wvOA30TjHg';

const _signingTypes = {
  EventTypes.CrossSigningMasterKey,
  EventTypes.CrossSigningSelfSigning,
  EventTypes.CrossSigningUserSigning,
};

void main() {
  final libraryPath = Platform.environment['HARDLINE_VODOZEMAC_LIB'];

  group('EncryptionSetup', skip: libraryPath == null, () {
    late Client client;
    late Directory files;
    var recoveryKeyAsked = 0;
    String? currentKeyForPrompt;

    EncryptionSetup setup() => EncryptionSetup(
      client: client,
      askPassword: () async => 'password',
      askRecoveryKey: () async {
        recoveryKeyAsked++;
        return currentKeyForPrompt;
      },
    );

    /// Every secret the default key protects, read with [recoveryKey].
    Future<Map<String, String>> openWith(String recoveryKey) async {
      final ssss = client.encryption!.ssss;
      final key = ssss.open();
      await key.unlock(keyOrPassphrase: recoveryKey);
      return {
        for (final type in {..._signingTypes, EventTypes.MegolmBackup})
          type: await key.getStored(type),
      };
    }

    String? masterPublicKey() =>
        client.userDeviceKeys[client.userID]?.masterKey?.ed25519Key;

    setUpAll(() async {
      Logs().level = Level.error;
      await vod.init(wasmPath: './', libraryPath: libraryPath!);
      sqfliteFfiInit();
      files = await Directory.systemTemp.createTemp('hardline_e2ee_test');

      client = Client(
        'hardline-test',
        httpClient: FakeMatrixApi(),
        database: await MatrixSdkDatabase.init(
          'hardline_encryption_setup_test',
          database: await databaseFactoryFfi.openDatabase(':memory:'),
          sqfliteFactory: databaseFactoryFfi,
          fileStorageLocation: files.uri,
        ),
      );
      FakeMatrixApi.client = client;
      await client.checkHomeserver(
        Uri.parse('https://fakeServer.notExisting'),
        checkWellKnown: false,
      );
      await client.init(
        newToken: 'abcd',
        newUserID: '@test:fakeServer.notExisting',
        newHomeserver: client.homeserver,
        newDeviceName: 'Hardline test',
        newDeviceID: 'GHTYAJCE',
        newOlmAccount: _pickledOlmAccount,
      );
      await client.abortSync();
    });

    tearDownAll(() async {
      await client.dispose(closeDatabase: true);
      await files.delete(recursive: true);
    });

    late String firstKey;
    late Map<String, String> secrets;
    late String identity;

    test(
      'reset creates a fresh identity behind a new key',
      () async {
        final before = masterPublicKey();

        firstKey = await setup().resetEncryption();

        identity = masterPublicKey()!;
        expect(identity, isNot(before));
        secrets = await openWith(firstKey);
        final master = vod.PkSigning.fromSecretKey(
          secrets[EventTypes.CrossSigningMasterKey]!,
        );
        expect(master.publicKey.toBase64(), identity);
        // Kept for a later key change without the old key.
        expect(
          await client.encryption!.ssss.getCached(
            EventTypes.CrossSigningMasterKey,
          ),
          secrets[EventTypes.CrossSigningMasterKey],
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    late String secondKey;

    test(
      'change re-keys from this session without the old key',
      () async {
        recoveryKeyAsked = 0;

        secondKey = await setup().changeRecoveryKey();

        expect(recoveryKeyAsked, 0);
        expect(secondKey, isNot(firstKey));
        expect(masterPublicKey(), identity);
        expect(await openWith(secondKey), secrets);
        // The old key no longer opens anything.
        final ssss = client.encryption!.ssss;
        for (final type in secrets.keys) {
          expect(ssss.keyIdsFromType(type), {ssss.defaultKeyId});
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    late String thirdKey;

    test('change falls back to the current key when the session lacks '
        'the master key', () async {
      await client.database.clearSSSSCache();
      EncryptionSetup.secretRequestTimeout = const Duration(milliseconds: 600);
      recoveryKeyAsked = 0;
      currentKeyForPrompt = secondKey;

      thirdKey = await setup().changeRecoveryKey();

      expect(recoveryKeyAsked, 1);
      expect(thirdKey, isNot(secondKey));
      expect(masterPublicKey(), identity);
      expect(await openWith(thirdKey), secrets);
    }, timeout: const Timeout(Duration(minutes: 2)));

    /// Puts [type] on the account encrypted only under a key id the account
    /// does not describe, as other clients leave behind after a reset.
    void leaveUnreadable(String type) {
      client.accountData[type] = BasicEvent(
        type: type,
        content: {
          'encrypted': {
            'gone': {'iv': 'aXY=', 'ciphertext': 'Y3Q=', 'mac': 'bWFj'},
          },
        },
      );
    }

    test(
      'change goes past secrets no key can open',
      () async {
        leaveUnreadable('org.example.leftover');
        await client.database.clearSSSSCache();
        recoveryKeyAsked = 0;
        currentKeyForPrompt = thirdKey;

        final fourthKey = await setup().changeRecoveryKey();

        expect(recoveryKeyAsked, 1);
        expect(masterPublicKey(), identity);
        expect(await openWith(fourthKey), secrets);
        // Left exactly as it was.
        expect(
          client.accountData['org.example.leftover']?.content['encrypted'],
          {
            'gone': {'iv': 'aXY=', 'ciphertext': 'Y3Q=', 'mac': 'bWFj'},
          },
        );
        expect(
          describeUnreadableSecrets(client, ['org.example.leftover']),
          'org.example.leftover: gone (key not on the account)',
        );
        thirdKey = fourthKey;
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'change without any way to the secrets is a clean cancel',
      () async {
        await client.database.clearSSSSCache();
        currentKeyForPrompt = null;

        await expectLater(
          setup().changeRecoveryKey(),
          throwsA(isA<EncryptionSetupCancelled>()),
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'change stops when the backup key itself cannot be opened',
      () async {
        leaveUnreadable(EventTypes.MegolmBackup);
        await client.database.clearSSSSCache();
        currentKeyForPrompt = thirdKey;

        await expectLater(
          setup().changeRecoveryKey(),
          throwsA(
            isA<EncryptionSetupException>().having(
              (e) => e.message,
              'message',
              contains('the message key backup'),
            ),
          ),
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}
