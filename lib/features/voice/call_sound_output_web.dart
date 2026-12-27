// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';

import 'call_sounds.dart';

// Stand-ins for the web build, where `playCallSound` plays through the page
// instead and never reaches these.

void playWindowsCallSound(CallSound sound, double volume) {}

void playPulseCallSound(Uint8List pcm) {}

@JS('Audio')
external JSFunction get _audio;

/// Each cue's WAV as a `data:` address (the CSP's media-src allows data:),
/// made once.
final _urls = <CallSound, String>{};

/// Plays [sound] through a fresh `<audio>` element, so cues may overlap.
/// A browser that has not seen the page touched yet refuses to play; that
/// is caught and only logged. An element's volume stops at 1.
void playBrowserCallSound(CallSound sound, double volume) {
  try {
    final url = _urls[sound] ??=
        'data:audio/wav;base64,${base64Encode(callSoundWav(sound))}';
    final element = _audio.callAsConstructor<JSObject>(url.toJS)
      ..setProperty('volume'.toJS, volume.clamp(0.0, 1.0).toJS);
    final playing = element.callMethod<JSPromise<JSAny?>?>('play'.toJS);
    playing?.toDart.catchError((Object error) {
      debugPrint('[voice] call sound refused by the browser: $error');
      return null;
    });
  } catch (error) {
    debugPrint('[voice] call sound failed: $error');
  }
}
