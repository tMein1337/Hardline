// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// The desktop side of `browser_web.dart`: nothing to do, since the
// callers only reach these in a browser.

import 'dart:typed_data';

import 'left_session.dart';

Future<bool> tryBrowserLock(String name) async => true;

Future<void> releaseBrowserLock(String name) async {}

Future<void> deleteBrowserDatabase(String name) async {}

Future<List<String>?> browserDatabaseNames() async => null;

Uri browserBaseUri() => Uri.base;

Future<bool> browserLockHeld(String name) async => false;

String? readBrowserValue(String key) => null;

void writeBrowserValue(String key, String? value) {}

void removeBrowserValues(String prefix) {}

String? readTabValue(String key) => null;

void writeTabValue(String key, String? value) {}

void onPageLeave(
  void Function({required bool reload}) leave, {
  required void Function() back,
}) {}

void sendLogout(Uri homeserver, String accessToken) {}

Future<void> claimTabStorage(
  List<String> keys, {
  List<String> prefixes = const [],
}) async {}

bool pageWasReloaded() => false;

bool pageWasDiscarded() => false;

void dropStashedValues(String prefix) {}

Future<void> startSessionWorker(
  List<String>? Function() openDatabases, {
  required void Function(String database, {required bool expired}) gone,
}) async {}

void announceOpenDatabases() {}

bool handSessionsToWorker(List<LeftSession> sessions) => false;

void stashBrowserValues(String prefix) {}

void unstashBrowserValues(String prefix) {}

bool browserHasLocks() => true;

void reloadPage() {}

void downloadBytes(Uint8List bytes, String name) {}

({double top, double right, double bottom, double left}) browserSafeArea() =>
    (top: 0.0, right: 0.0, bottom: 0.0, left: 0.0);

void setBrowserPageColors({
  required String background,
  required String statusBar,
  required bool dark,
}) {}
