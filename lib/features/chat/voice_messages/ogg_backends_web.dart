// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'voice_backends.dart';

// Voice messages play from and record to a file through ogg_opus_player, which
// has no web implementation. Until the web build has its own, these refuse.

class OggPlayer implements VoicePlayerBackend {
  OggPlayer(String path) {
    throw UnsupportedError('Voice messages are not available on the web yet.');
  }

  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('web');
}

class OggRecorder implements VoiceRecorderBackend {
  OggRecorder(String path) {
    throw UnsupportedError('Voice messages are not available on the web yet.');
  }

  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('web');
}
