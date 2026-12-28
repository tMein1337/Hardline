<!--
SPDX-FileCopyrightText: 2026 Mein1337
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Patched third-party packages

Copies of two pub packages, in the exact versions `pubspec.lock` would
otherwise resolve, with small changes of Hardline's own (and, inside
flutter_webrtc, one C library: RNNoise, see below). `pubspec.yaml` points
at them through `dependency_overrides`. Each keeps its upstream license
(`LICENSE`, and `NOTICE` for livekit_client); every changed spot is marked
`Hardline patch`.

| Package | Version | License | Upstream |
| --- | --- | --- | --- |
| `flutter_webrtc` | 1.6.3 | MIT | https://pub.dev/packages/flutter_webrtc |
| `livekit_client` | 2.13.2 | Apache-2.0 | https://pub.dev/packages/livekit_client |

Examples, tests and documentation are left out.

## Why: stereo screen share audio

A screen share's audio is music or a game more often than a voice, and neither
package can send it in stereo:

- **flutter_webrtc** captures the Windows system audio (WASAPI loopback) and
  mixes left and right down to one channel before WebRTC sees it
  (`windows/application_loopback_capturer.cc`). The patch keeps both channels.
  The Linux capturer already delivers stereo.
- **livekit_client** has no way to publish a stereo track. The patch adds
  `AudioPublishOptions.stereo`, which announces the track as `TF_STEREO` and
  writes `stereo=1; sprop-stereo=1` into the Opus parameters of its section in
  the publisher's offer and in the server's answer (libwebrtc's encoder sends
  two channels only when the *remote* description asks for them). On the
  receiving side every subscriber answer asks for stereo Opus, so stereo from
  anyone, Element Call included, is played in stereo
  (`lib/src/support/stereo_sdp.dart`).

Upstream had neither as of flutter_webrtc 1.8.0 and livekit_client 2.15.0.

## Why: video in the call overlay

The call overlay is a second Flutter engine in the same process
(`windows/runner/overlay_window.cpp`, `linux/runner/overlay_window.cc`,
`macos/Runner/OverlayBridge.swift`). It cannot register flutter_webrtc
itself, because the plugin keeps one process-wide instance.

- **flutter_webrtc** can create a video renderer whose texture belongs to the
  overlay's engine (`hardlineOverlayRenderer*` methods). The runner hands over
  that engine's registrar when it starts and clears it before it goes:
  `FlutterWebRTCPluginSetOverlayRegistrar` on Windows,
  `flutter_webrtc_plugin_set_overlay_registrar` on Linux, and
  `+[FlutterWebRTCPlugin hardlineSetOverlayTextureRegistry:]` on macOS
  (called by name). The overlay draws it with a plain `Texture` widget.
- **livekit_client** pauses a track that no widget of its engine shows
  (adaptive stream). `VideoTrack.setExternalView` counts a view drawn
  elsewhere, at the size it is drawn.

## Why: muffled microphones on Windows

- **flutter_webrtc**'s prebuilt libwebrtc hands echo cancellation to Windows,
  whose canceller only records at 16 kHz. The patch hides it while WebRTC
  starts, so WebRTC uses its own at 48 kHz, as on Linux
  (`windows/system_echo_canceller_block.cc`). If a connected microphone is set
  to a format only Windows' canceller can record, such as 192 kHz, nothing is
  hidden.
- Sharing a screen with sound turned the microphone's echo cancellation, noise
  suppression and gain control off, because libwebrtc has one set of these
  options for all tracks and applies each track's again on every
  renegotiation. `hardlineStartLoopbackAudio` starts the shared sound apart
  from the picture, with the microphone's options, so that Hardline can start
  it again when they change (`common/cpp/src/flutter_screen_capture.cc`).

## Why: strong noise suppression

- **flutter_webrtc**'s prebuilt libwebrtc has one noise suppressor at one
  strength, and it takes out steady noise only. The patch adds RNNoise, a
  small neural network that tells a voice from everything else, as a filter
  on the microphone after WebRTC's own processing
  (`common/cpp/src/flutter_noise_filter.cc`, switched with
  `hardlineSetNoiseFilter`). Windows and Linux; macOS uses Apple's voice
  processing. libwebrtc hands such a filter only the first channel; the
  second of a stereo microphone is read from the same block of memory, as
  `webrtc::ChannelBuffer` lays it out.
- RNNoise 0.1.1 is in `third_party/flutter_webrtc/third_party/rnnoise`
  (BSD-3-Clause, https://github.com/xiph/rnnoise, tag `v0.1.1`, without
  its build files, examples and training code), built by the plugin's
  `linux/` and `windows/CMakeLists.txt`. Changed in it, for MSVC:
  variable-length arrays are `_alloca` (`RNN_STACK` in `src/common.h`), and
  `M_PI` is defined where it is missing. Its notice is appended to the
  plugin's `LICENSE`, which is how it reaches the licenses shown in the app.

## Why: the default microphone on Windows

- **flutter_webrtc** opens the first microphone in the list when none was
  chosen. On Windows that is not the system default. The patch asks Windows
  for its default communications device
  (`windows/default_capture_device.cc`).

## Why: microphone processing in the browser

- **livekit_client** hands a browser echo cancellation, noise suppression
  and gain control only in the legacy `optional` list, which browsers
  ignore, and drops them entirely once a microphone is chosen by id. The
  patch passes them as plain constraints (`lib/src/track/options.dart`).
- **livekit_client** notices a capture that the browser ends (permission
  taken back, device unplugged) only on a track's first capture; every
  restart, and so every unmute, replaced it unwatched. The patch watches the
  new one too (`lib/src/track/local/local.dart`).

## Why: encrypted calls between the browser and everything else

- **livekit_client**'s encryption worker for browsers derived media keys with
  PBKDF2 whatever it was asked for. MatrixRTC uses HKDF, as do the desktop
  builds and Element Call, so a browser in an encrypted call heard nobody and
  nobody heard it. The patch honours `keyDerivationAlgorithm`
  (`web/e2ee.keyhandler.dart`, `web/e2ee.worker.dart`).

## Why: people who left staying in the call

- **livekit_client** handles participant updates concurrently. An update
  still being applied when the same person disconnects put them back into the
  room afterwards, and their tile stayed until the call ended. The patch
  drops such an update (`lib/src/core/room.dart`).

## Why: the voice when a screen share starts

- **livekit_client** starts sending a screen share at 90% of all its layers'
  bitrates, up to 11.7 Mbit/s at 60 fps. On a slower line the voice on the
  same connection drops out until the estimate has come down. The patch caps
  the start at 2.5 Mbit/s (`lib/src/core/transport.dart`).

## Updating

To move to a newer upstream version: replace the directory with the new
release from pub.dev (without `example/`, `test/`, `doc/`), re-apply the
`Hardline patch` changes, and update the version above. For flutter_webrtc
also re-pin libwebrtc in `nix/source-builders/flutter_webrtc.nix`, and check
that `webrtc::ChannelBuffer` still keeps its channels one after the other
(`common_audio/channel_buffer.h`), which the noise filter relies on. Once
upstream supports stereo itself, drop the copy and the override.
