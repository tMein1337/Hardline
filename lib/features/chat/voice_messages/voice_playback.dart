// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'voice_backends.dart';
import '../../../l10n/l10n.dart';
import '../../../core/matrix/media_limit.dart';

/// Where one voice message stands in the player.
enum VoicePlaybackPhase { idle, loading, playing, paused, failed }

/// Plays voice messages, one at a time across the whole app.
///
/// Starting a second message stops the first, as in every chat client. The
/// audio is decrypted into a file of its own under the temporary directory,
/// because the native player reads from a path, and that file is deleted as
/// soon as the message stops being the current one or the app closes this
/// controller: a decrypted copy of a message from an encrypted room should not
/// outlive the moment it is listened to.
class VoicePlayback extends ChangeNotifier {
  VoicePlayback({
    required this._createPlayer,
    Future<Uint8List> Function(Event event)? download,
    Future<Directory> Function()? directory,
  }) : _download = download ?? _downloadEvent,
       _directory = directory ?? _voiceDirectory;

  final VoicePlayerFactory _createPlayer;
  final Future<Uint8List> Function(Event event) _download;
  final Future<Directory> Function() _directory;

  String? _eventId;
  VoicePlaybackPhase _phase = VoicePlaybackPhase.idle;
  VoicePlayerBackend? _player;
  File? _file;
  Timer? _ticker;
  double _rate = 1;
  String? _error;

  /// Bumped whenever the current message changes, so a download that
  /// finishes after the user moved on does not start playing.
  int _generation = 0;

  /// The event being played, loaded or paused, or null.
  String? get eventId => _eventId;

  /// Playback speed for every message, kept between messages.
  double get rate => _rate;

  /// The phase of [eventId]; every other message is idle.
  VoicePlaybackPhase phaseOf(String eventId) =>
      eventId == _eventId ? _phase : VoicePlaybackPhase.idle;

  /// Why [eventId] could not be played, if it could not.
  String? errorOf(String eventId) => eventId == _eventId ? _error : null;

  /// How far into [eventId] playback is.
  Duration positionOf(String eventId) {
    if (eventId != _eventId) return Duration.zero;
    final seconds = _player?.position ?? 0;
    return Duration(microseconds: (seconds * 1000000).round());
  }

  /// Plays [event], or pauses it if it is already playing.
  Future<void> toggle(Event event) async {
    final id = event.eventId;
    if (id == _eventId) {
      switch (_phase) {
        case VoicePlaybackPhase.playing:
          _player?.pause();
          _setPhase(VoicePlaybackPhase.paused);
          return;
        case VoicePlaybackPhase.paused:
          _player?.play();
          _setPhase(VoicePlaybackPhase.playing);
          return;
        case VoicePlaybackPhase.loading:
          return;
        case VoicePlaybackPhase.idle:
        case VoicePlaybackPhase.failed:
          break;
      }
    }
    await _start(event);
  }

  /// Pauses whatever is playing, for example when a recording starts.
  void pauseAll() {
    if (_phase != VoicePlaybackPhase.playing) return;
    _player?.pause();
    _setPhase(VoicePlaybackPhase.paused);
  }

  /// Steps through 1×, 1.5× and 2×.
  void cycleRate() {
    _rate = switch (_rate) {
      1 => 1.5,
      1.5 => 2,
      _ => 1,
    };
    _player?.setRate(_rate);
    notifyListeners();
  }

  Future<void> _start(Event event) async {
    final generation = ++_generation;
    await _release();
    _eventId = event.eventId;
    _error = null;
    _setPhase(VoicePlaybackPhase.loading);

    try {
      final bytes = await _download(event);
      if (generation != _generation) return;
      final dir = await _directory();
      await dir.create(recursive: true);
      final file = File(
        p.join(dir.path, 'play-${DateTime.now().microsecondsSinceEpoch}.ogg'),
      );
      await file.writeAsBytes(bytes, flush: true);
      if (generation != _generation) {
        await _delete(file);
        return;
      }
      _file = file;
      final player = _player = _createPlayer(file.path);
      player.status.addListener(_onStatus);
      player.setRate(_rate);
      player.play();
      _setPhase(VoicePlaybackPhase.playing);
    } catch (error) {
      debugPrint('Could not play voice message ${event.eventId}: $error');
      if (generation != _generation) return;
      _error = l10n.couldNotPlayVoice;
      _setPhase(VoicePlaybackPhase.failed);
    }
  }

  void _onStatus() {
    final status = _player?.status.value;
    if (status == VoicePlayerStatus.ended) {
      // Played to the end: back to the start, ready to play again. The
      // native player cannot seek, so playing again means a new player.
      unawaited(_release().then((_) => _setPhase(VoicePlaybackPhase.idle)));
    } else if (status == VoicePlayerStatus.error) {
      _error = l10n.couldNotPlayVoice;
      unawaited(_release().then((_) => _setPhase(VoicePlaybackPhase.failed)));
    }
  }

  void _setPhase(VoicePlaybackPhase phase) {
    _phase = phase;
    _ticker?.cancel();
    _ticker = phase == VoicePlaybackPhase.playing
        ? Timer.periodic(const Duration(milliseconds: 100), (_) {
            notifyListeners();
          })
        : null;
    notifyListeners();
  }

  Future<void> _release() async {
    _ticker?.cancel();
    _ticker = null;
    final player = _player;
    _player = null;
    if (player != null) {
      player.status.removeListener(_onStatus);
      player.dispose();
    }
    final file = _file;
    _file = null;
    if (file != null) await _delete(file);
  }

  static Future<void> _delete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (error) {
      debugPrint('Could not delete ${file.path}: $error');
    }
  }

  @override
  void dispose() {
    _generation++;
    unawaited(_release());
    super.dispose();
  }
}

Future<Uint8List> _downloadEvent(Event event) async {
  final file = await downloadAttachment(event);
  return file.bytes;
}

/// The folder for decrypted and freshly recorded voice messages.
Future<Directory> _voiceDirectory() async =>
    Directory(p.join((await getTemporaryDirectory()).path, 'hardline-voice'));

/// Where voice messages are recorded to and decrypted into; a test puts
/// them somewhere of its own.
final voiceTempDirectoryProvider = Provider<Future<Directory> Function()>(
  (ref) => _voiceDirectory,
);

final voicePlaybackProvider = Provider<VoicePlayback>((ref) {
  final playback = VoicePlayback(
    createPlayer: ref.watch(voicePlayerFactoryProvider),
    directory: ref.watch(voiceTempDirectoryProvider),
  );
  ref.onDispose(playback.dispose);
  unawaited(_purgeLeftovers(ref.read(voiceTempDirectoryProvider)));
  return playback;
});

/// Deletes decrypted copies and recordings a crash or a kill left behind.
Future<void> _purgeLeftovers(Future<Directory> Function() directory) async {
  try {
    final dir = await directory();
    if (!await dir.exists()) return;
    // A recording may be running right now; one older than the longest
    // possible recording is not.
    final staleBefore = DateTime.now().subtract(const Duration(minutes: 20));
    await for (final entry in dir.list()) {
      if (entry is! File) continue;
      final name = p.basename(entry.path);
      if (name.startsWith('play-') ||
          (name.startsWith('rec-') &&
              (await entry.lastModified()).isBefore(staleBefore))) {
        await VoicePlayback._delete(entry);
      }
    }
  } catch (error) {
    debugPrint('Could not clean up voice messages: $error');
  }
}
