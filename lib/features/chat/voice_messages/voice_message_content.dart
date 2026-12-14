// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:matrix/matrix.dart';

/// The shape of a voice message on the wire, per MSC3245.
///
/// A voice message is an ordinary `m.audio` event with two extra keys: the
/// marker `org.matrix.msc3245.voice` (an empty object), and
/// `org.matrix.msc1767.audio` carrying the duration in milliseconds and a
/// waveform of integers from 0 to 1024. Element, Element X and FluffyChat all
/// send exactly this, with the audio as Ogg/Opus, and draw any `m.audio` that
/// has the marker as a voice message rather than as a file.

/// The marker key that says "this audio is a voice message".
const kVoiceMarkerKey = 'org.matrix.msc3245.voice';

/// The extensible-events audio block: duration and waveform.
const kAudioBlockKey = 'org.matrix.msc1767.audio';

/// The largest value of one waveform sample on the wire.
const kWaveformMax = 1024;

/// How many waveform samples a recording is sent with.
///
/// Element sends a few dozen to a hundred; receivers resample to whatever
/// width they draw, so the exact number only bounds the event's size.
const kWaveformSamples = 100;

/// Whether [content] is marked as a voice message.
bool isVoiceMessageContent(Map<String, Object?> content) =>
    content['msgtype'] == MessageTypes.Audio &&
    content.containsKey(kVoiceMarkerKey);

/// Whether this client can play [content] inline.
///
/// The inline player decodes Ogg/Opus only, which is what every Matrix client
/// records voice messages in. Anything else stays a file card.
bool isPlayableVoiceContent(Map<String, Object?> content) {
  if (content['msgtype'] != MessageTypes.Audio) return false;
  final info = content['info'];
  final mime = info is Map ? info['mimetype'] : null;
  if (mime is String) {
    final type = mime.split(';').first.trim().toLowerCase();
    if (type == 'audio/ogg' || type == 'audio/opus') return true;
  }
  final name = content['filename'] ?? content['body'];
  if (name is String) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.ogg') ||
        lower.endsWith('.opus') ||
        lower.endsWith('.oga')) {
      return true;
    }
  }
  // A voice message with no type information at all is still, in practice,
  // Ogg/Opus: no client records them in anything else.
  return isVoiceMessageContent(content) && mime == null;
}

/// The duration of the audio in [content], or null if it does not say.
///
/// Read from the MSC1767 block first and `info.duration` second; both are
/// milliseconds.
Duration? voiceDurationOf(Map<String, Object?> content) {
  final block = content[kAudioBlockKey];
  final fromBlock = block is Map ? block['duration'] : null;
  final info = content['info'];
  final fromInfo = info is Map ? info['duration'] : null;
  final ms = fromBlock is num
      ? fromBlock
      : fromInfo is num
      ? fromInfo
      : null;
  if (ms == null || ms <= 0) return null;
  return Duration(milliseconds: ms.round());
}

/// The waveform in [content], each sample scaled to 0..1, or null if it
/// carries none.
List<double>? voiceWaveformOf(Map<String, Object?> content) {
  final block = content[kAudioBlockKey];
  final raw = block is Map ? block['waveform'] : null;
  if (raw is! List || raw.isEmpty) return null;
  final samples = <double>[];
  for (final value in raw) {
    if (value is! num) return null;
    samples.add((value / kWaveformMax).clamp(0.0, 1.0).toDouble());
  }
  return samples;
}

/// Resamples [samples] to exactly [count] bars, taking the loudest sample in
/// each slice so a short peak is not averaged away.
///
/// With fewer samples than bars, samples repeat; with none, every bar is a
/// low flat line, so the shape still reads as "audio".
List<double> resampleWaveform(List<double>? samples, int count) {
  if (count <= 0) return const [];
  if (samples == null || samples.isEmpty) {
    return List.filled(count, 0.15);
  }
  return List.generate(count, (bar) {
    final start = bar * samples.length ~/ count;
    final end = math.max(start + 1, (bar + 1) * samples.length ~/ count);
    var peak = 0.0;
    for (var i = start; i < end && i < samples.length; i++) {
      peak = math.max(peak, samples[i]);
    }
    return peak;
  });
}

/// Turns a recorder's waveform (bytes, 0..255) into the wire form.
///
/// Normalised to the loudest sample, so a quiet recording still draws a
/// visible shape: the waveform shows the rhythm of speech, not its level.
List<int> waveformForWire(List<int> recorded) {
  if (recorded.isEmpty) return const [];
  final loudest = recorded.reduce(math.max);
  if (loudest <= 0) return List.filled(recorded.length, 0);
  return [
    for (final value in recorded)
      (value.clamp(0, loudest) / loudest * kWaveformMax).round(),
  ];
}

/// The extra content that turns an `m.audio` upload into a voice message.
Map<String, Object?> voiceMessageContent({
  required Duration duration,
  required List<int> waveform,
}) => {
  kAudioBlockKey: {'duration': duration.inMilliseconds, 'waveform': waveform},
  kVoiceMarkerKey: <String, Object?>{},
};

/// "0:07", "1:23", "12:05" — how long a voice message is.
String formatVoiceDuration(Duration duration) {
  final seconds = duration.inSeconds;
  final minutes = seconds ~/ 60;
  final rest = (seconds % 60).toString().padLeft(2, '0');
  return '$minutes:$rest';
}
