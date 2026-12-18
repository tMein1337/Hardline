// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

/// Whether this build can take part in a call.
///
/// Not the web build yet: calls are end-to-end encrypted, and in a browser
/// that runs in a worker script (`e2ee.worker.dart.js`) the web build does not
/// ship. Where calls are missing the controls that start or join one are left
/// out rather than greyed out; who is in a call stays visible.
const bool callsAvailable = !kIsWeb;
