// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

/// Whether [uri] is a web page that is safe to hand to the system browser:
/// `https`, or `http` to this machine.
///
/// For addresses a homeserver or identity server supplies (login pages,
/// registration, terms). Handed to the operating system as they are, a
/// `file:`, `ms-settings:` or any other registered scheme would open whatever
/// handles it, chosen by the server.
bool isWebAddress(Uri uri) {
  if (uri.host.isEmpty) return false;
  if (uri.isScheme('https')) return true;
  if (!uri.isScheme('http')) return false;
  final host = uri.host;
  if (host == 'localhost') return true;
  return InternetAddress.tryParse(host)?.isLoopback ?? false;
}
