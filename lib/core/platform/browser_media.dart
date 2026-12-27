// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// The desktop side of `browser_media_web.dart`. The desktop app answers
// these questions itself (its own device module, its own source picker), so
// every capability is there and nothing needs the page.

/// Whether audio can be sent to a chosen output device.
bool browserCanChooseAudioOutput() => true;

/// Whether the browser can capture a screen, a window or a tab.
bool browserCanShareScreen() => true;

/// Sets the playback volume of a remote track's audio element.
void setBrowserAudioVolume(String trackCid, double volume) {}

/// Starts one-to-one call audio that the browser held back until a tap.
void resumeRendererAudio() {}

/// Whether a voice's volume can be changed: always on the desktop.
bool browserCanSetVolume() => true;

/// Asks the browser to confirm closing the page while [inCall].
void setLeaveWarning({required bool inCall}) {}

/// Whether [error] is the browser refusing the microphone or camera.
bool isMediaPermissionError(Object error) => false;

/// Whether [error] is the system or a policy refusing a screen share, as
/// opposed to the person cancelling the browser's dialog.
bool isShareBlockedError(Object error) => false;

/// Whether [error] says the browser has no microphone to give: refused, or
/// none there, or held by another program.
bool isMicrophoneUnavailableError(Object error) => false;

/// Why the browser has no microphone to give, or null when [error] is
/// something else.
MicProblem? microphoneProblemOf(Object error) => null;

/// Whether the page's microphone permission is set to block. False where
/// the browser does not say.
Future<bool> microphonePermissionDenied() async => false;

/// Which browser the page runs in, for the text that says where its
/// microphone permission is.
BrowserKind browserKind() => BrowserKind.other;

enum BrowserKind { safari, chrome, firefox, other }

/// Why a call in the browser has no microphone.
enum MicProblem {
  /// The person, or a policy, said no.
  refused,

  /// There is none, or the one chosen is gone.
  missing,

  /// Another program holds it.
  busy,
}
