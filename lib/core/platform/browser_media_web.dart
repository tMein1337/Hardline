// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// What calls in the web build ask of the browser directly: which media
/// features it has, the volume of a remote voice, the question before the
/// page closes during a call, and which browser it is.
///
/// Answers are read from the page, never from the browser's name, where the
/// page can say: Safari may learn `setSinkId` tomorrow, and a phone's browser
/// has `getDisplayMedia` only once it can share a screen.
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart' show debugPrint;

import 'browser_media.dart' show BrowserKind, MicProblem;

export 'browser_media.dart' show BrowserKind, MicProblem;

@JS('navigator')
external JSObject get _navigator;

@JS('document')
external JSObject get _document;

@JS('window')
external JSObject get _window;

@JS('HTMLMediaElement')
external JSObject? get _mediaElement;

bool browserCanChooseAudioOutput() {
  final element = _mediaElement;
  if (element == null) return false;
  final prototype = element.getProperty<JSObject?>('prototype'.toJS);
  return prototype?.has('setSinkId') ?? false;
}

bool browserCanShareScreen() {
  final devices = _navigator.getProperty<JSObject?>('mediaDevices'.toJS);
  return devices?.has('getDisplayMedia') ?? false;
}

/// livekit_client plays each remote audio track through an `<audio>` element
/// of its own, `livekit_audio_<cid>`. Its volume runs from 0 to 1, so a
/// stored gain above 1 plays at full volume here.
void setBrowserAudioVolume(String trackCid, double volume) {
  final element = _document.callMethod<JSObject?>(
    'getElementById'.toJS,
    'livekit_audio_$trackCid'.toJS,
  );
  if (element == null) return;
  element.setProperty('volume'.toJS, volume.clamp(0.0, 1.0).toJS);
}

/// Starts what flutter_webrtc's renderers should be playing but the browser
/// held back for want of a tap: a one-to-one call answered listen only.
/// Called from a tap.
void resumeRendererAudio() {
  final container = _document.callMethod<JSObject?>(
    'getElementById'.toJS,
    'html_webrtc_audio_manager_list'.toJS,
  );
  final elements = container?.getProperty<JSObject>('children'.toJS);
  if (elements == null) return;
  final count = elements.getProperty<JSNumber>('length'.toJS).toDartInt;
  for (var i = 0; i < count; i++) {
    final element = elements.callMethod<JSObject>('item'.toJS, i.toJS);
    if (!element.getProperty<JSBoolean>('paused'.toJS).toDart ||
        element.getProperty<JSAny?>('srcObject'.toJS) == null) {
      continue;
    }
    final playing = element.callMethod<JSPromise<JSAny?>?>('play'.toJS);
    playing?.toDart.catchError((Object error) {
      debugPrint('[voice] direct call audio refused by the browser: $error');
      return null;
    });
  }
}

/// Whether an audio element's volume can be set at all. iPhone and iPad
/// Safari keep it at 1 whatever is written, so a slider there would lie.
bool browserCanSetVolume() => _canSetVolume ??= () {
  final probe = _document.callMethod<JSObject>(
    'createElement'.toJS,
    'audio'.toJS,
  );
  probe.setProperty('volume'.toJS, 0.5.toJS);
  final read = probe.getProperty<JSNumber?>('volume'.toJS)?.toDartDouble;
  return read != null && (read - 0.5).abs() < 0.01;
}();

bool? _canSetVolume;

JSFunction? _beforeUnload;

void setLeaveWarning({required bool inCall}) {
  final current = _beforeUnload;
  if (inCall && current == null) {
    final handler = ((JSObject event) {
      // Both, because browsers differ in which one they honour.
      event.callMethod<JSAny?>('preventDefault'.toJS);
      event.setProperty('returnValue'.toJS, ''.toJS);
    }).toJS;
    _beforeUnload = handler;
    _window.callMethod<JSAny?>(
      'addEventListener'.toJS,
      'beforeunload'.toJS,
      handler,
    );
  } else if (!inCall && current != null) {
    _beforeUnload = null;
    _window.callMethod<JSAny?>(
      'removeEventListener'.toJS,
      'beforeunload'.toJS,
      current,
    );
  }
}

/// `NotAllowedError` is the refusal, by the person or by a policy;
/// `SecurityError` the same on an insecure page. dart_webrtc rethrows the
/// DOMException as text, so the name is matched in it.
bool isMediaPermissionError(Object error) {
  final text = error.toString();
  return text.contains('NotAllowedError') ||
      text.contains('Permission denied') ||
      text.contains('SecurityError');
}

/// Chrome says "Permission denied by system" when the computer withholds
/// screen recording (macOS privacy settings), and a policy or an insecure
/// page gives `SecurityError`. A cancelled dialog is a plain
/// `NotAllowedError` and says neither.
bool isShareBlockedError(Object error) {
  final text = error.toString();
  return text.contains('by system') || text.contains('SecurityError');
}

/// A refusal, or no microphone to be had: `NotFoundError` (none there),
/// `NotReadableError` (held by another program) and `OverconstrainedError`
/// (the chosen one is gone). Each leaves the call fine to listen to.
bool isMicrophoneUnavailableError(Object error) =>
    microphoneProblemOf(error) != null;

MicProblem? microphoneProblemOf(Object error) {
  if (isMediaPermissionError(error)) return MicProblem.refused;
  final text = error.toString();
  if (text.contains('NotReadableError')) return MicProblem.busy;
  if (text.contains('NotFoundError') || text.contains('OverconstrainedError')) {
    return MicProblem.missing;
  }
  return null;
}

Future<bool> microphonePermissionDenied() async {
  try {
    final permissions = _navigator.getProperty<JSObject?>('permissions'.toJS);
    if (permissions == null) return false;
    final query = JSObject()..setProperty('name'.toJS, 'microphone'.toJS);
    final status = await permissions
        .callMethod<JSPromise<JSObject>>('query'.toJS, query)
        .toDart;
    return status.getProperty<JSString?>('state'.toJS)?.toDart == 'denied';
  } catch (_) {
    // Firefox before 131 does not know the name and rejects.
    return false;
  }
}

BrowserKind browserKind() {
  final agent =
      _navigator.getProperty<JSString?>('userAgent'.toJS)?.toDart ?? '';
  if (agent.contains('Firefox/') || agent.contains('FxiOS/')) {
    return BrowserKind.firefox;
  }
  if (agent.contains('Chrome/') ||
      agent.contains('CriOS/') ||
      agent.contains('Edg/')) {
    return BrowserKind.chrome;
  }
  if (agent.contains('Safari/')) return BrowserKind.safari;
  return BrowserKind.other;
}
