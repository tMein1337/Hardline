#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Mein1337
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Builds web/e2ee.worker.dart.js, the web worker that encrypts and decrypts
# call media in the browser. livekit_client hands every audio and video frame
# to it (through RTCRtpScriptTransform, or insertable streams where a browser
# lacks that), and dart_webrtc loads it by this name from beside index.html.
# Without it, joining an encrypted call in the browser fails.
#
# Compiled from the worker source in the patched livekit_client copy
# (third_party/livekit_client/web/), so it always matches the livekit_client
# the app is built with. Run before `flutter build web`, after
# `flutter pub get`. See docs/web.md.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root"
dart compile js -O4 --no-source-maps \
  third_party/livekit_client/web/e2ee.worker.dart \
  -o web/e2ee.worker.dart.js
# dart compile leaves its dependency list beside the output.
rm -f web/e2ee.worker.dart.js.deps
