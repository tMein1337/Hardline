// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The store key in the freedesktop Secret Service (GNOME Keyring, KWallet,
/// KeePassXC), spoken to directly over D-Bus.
///
/// See https://specifications.freedesktop.org/secret-service/ for the
/// protocol. Only the parts needed for one secret: find it by its attributes,
/// read it, write it, delete it. The session is `plain`: the value travels
/// over the user's own session bus, which the Secret Service specification
/// counts as private to the user.
library;

import 'dart:async';
import 'dart:convert';

import 'package:dbus/dbus.dart';

import 'system_key.dart';

const _service = 'org.freedesktop.secrets';
const _serviceInterface = 'org.freedesktop.Secret.Service';
const _itemInterface = 'org.freedesktop.Secret.Item';
const _collectionInterface = 'org.freedesktop.Secret.Collection';
const _promptInterface = 'org.freedesktop.Secret.Prompt';

/// Identifies Hardline's key among everything else in the keyring.
const _attributes = {
  'application': 'org.hardline.Hardline',
  'purpose': 'device-key',
};

class SecretServiceKeyStore implements SystemKeyStore {
  @override
  Future<String?> read() => _session((s) async {
    final item = await s.find();
    if (item == null) return null;
    final value = await s.secretOf(item);
    return value == null ? null : utf8.decode(value);
  });

  @override
  Future<void> write(String key) => _session((s) => s.store(utf8.encode(key)));

  @override
  Future<void> delete() => _session((s) async {
    final item = await s.find();
    if (item == null) return;
    final object = DBusRemoteObject(s.client, name: _service, path: item);
    final reply = await object.callMethod(_itemInterface, 'Delete', const []);
    await s.prompt(reply.values.first.asObjectPath());
  });

  Future<T> _session<T>(Future<T> Function(_Session) body) async {
    final client = DBusClient.session();
    try {
      final service = DBusRemoteObject(
        client,
        name: _service,
        path: DBusObjectPath('/org/freedesktop/secrets'),
      );
      final opened = await service.callMethod(
        _serviceInterface,
        'OpenSession',
        [const DBusString('plain'), const DBusVariant(DBusString(''))],
      );
      final session = opened.values[1].asObjectPath();
      try {
        return await body(_Session(client, service, session));
      } finally {
        await DBusRemoteObject(
          client,
          name: _service,
          path: session,
        ).callMethod('org.freedesktop.Secret.Session', 'Close', const []);
      }
    } finally {
      await client.close();
    }
  }
}

class _Session {
  _Session(this.client, this.service, this.session);

  final DBusClient client;
  final DBusRemoteObject service;
  final DBusObjectPath session;

  DBusDict get _attributeDict =>
      DBusDict(DBusSignature('s'), DBusSignature('s'), {
        for (final entry in _attributes.entries)
          DBusString(entry.key): DBusString(entry.value),
      });

  /// The item holding the key, unlocked, or null.
  Future<DBusObjectPath?> find() async {
    final reply = await service.callMethod(_serviceInterface, 'SearchItems', [
      _attributeDict,
    ]);
    final unlocked = reply.values[0].asObjectPathArray().toList();
    if (unlocked.isNotEmpty) return unlocked.first;
    final locked = reply.values[1].asObjectPathArray().toList();
    if (locked.isEmpty) return null;
    return await unlock(locked.first) ? locked.first : null;
  }

  Future<List<int>?> secretOf(DBusObjectPath item) async {
    final reply = await service.callMethod(_serviceInterface, 'GetSecrets', [
      DBusArray.objectPath([item]),
      session,
    ]);
    final secrets = reply.values.first.asDict();
    for (final entry in secrets.entries) {
      if (entry.key.asObjectPath() == item) {
        // (session, parameters, value, content type)
        return entry.value.asStruct()[2].asByteArray().toList();
      }
    }
    return null;
  }

  Future<void> store(List<int> value) async {
    final alias = await service.callMethod(_serviceInterface, 'ReadAlias', [
      const DBusString('default'),
    ]);
    final collection = alias.values.first.asObjectPath();
    if (collection.value == '/') {
      throw StateError('The Secret Service has no default keyring');
    }
    if (!await unlock(collection)) {
      throw StateError('The default keyring stayed locked');
    }
    final created =
        await DBusRemoteObject(
          client,
          name: _service,
          path: collection,
        ).callMethod(_collectionInterface, 'CreateItem', [
          DBusDict.stringVariant({
            '$_itemInterface.Label': const DBusString('Hardline store key'),
            '$_itemInterface.Attributes': _attributeDict,
          }),
          DBusStruct([
            session,
            DBusArray.byte(const []),
            DBusArray.byte(value),
            const DBusString('text/plain'),
          ]),
          const DBusBoolean(true),
        ]);
    final item = created.values[0].asObjectPath();
    final prompt = created.values[1].asObjectPath();
    if (item.value == '/' && !await this.prompt(prompt)) {
      throw StateError('Storing the key was declined');
    }
  }

  /// Unlocks [path], letting the keyring ask for its password if it must.
  Future<bool> unlock(DBusObjectPath path) async {
    final reply = await service.callMethod(_serviceInterface, 'Unlock', [
      DBusArray.objectPath([path]),
    ]);
    if (reply.values[0].asObjectPathArray().isNotEmpty) return true;
    return prompt(reply.values[1].asObjectPath());
  }

  /// Runs a prompt the service asked for and waits for its answer. True when
  /// there was nothing to ask, or the user did not dismiss it.
  Future<bool> prompt(DBusObjectPath path) async {
    if (path.value == '/') return true;
    final object = DBusRemoteObject(client, name: _service, path: path);
    final completed = DBusRemoteObjectSignalStream(
      object: object,
      interface: _promptInterface,
      name: 'Completed',
    ).first;
    await object.callMethod(_promptInterface, 'Prompt', const [DBusString('')]);
    final signal = await completed.timeout(const Duration(minutes: 2));
    return !signal.values.first.asBoolean();
  }
}
