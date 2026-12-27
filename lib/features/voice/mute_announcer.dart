// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

/// Decides when a changed mute is worth another membership event.
///
/// The microphone is switched far more often than anything else on the
/// membership, and every write is a room state event the homeserver keeps and
/// rate-limits. So a change waits a moment first: switching back and forth
/// within it sends nothing. Switching without pause is held to [burst] events
/// per [window]: chat messages and hanging up share the same limit, about one
/// event in five seconds on a default Synapse.
class MuteAnnouncer {
  MuteAnnouncer({
    required this.current,
    required this.publish,
    this.delay = const Duration(seconds: 1),
    this.retryDelay = const Duration(seconds: 10),
    this.burst = 3,
    this.window = const Duration(seconds: 30),
  });

  /// Whether nothing of ours can be heard right now.
  final bool Function() current;

  /// Rewrites the membership. Expected to call [sending], and [failed] if it
  /// did not go through.
  final void Function() publish;

  final Duration delay;

  /// How long after a failed write to try again. Doubles with every further
  /// failure, up to [_maxRetryDelay].
  final Duration retryDelay;

  final int burst;
  final Duration window;

  static const _maxRetryDelay = Duration(minutes: 5);

  Timer? _timer;

  /// Whether [_timer] is waiting to repeat a write rather than to send a
  /// change.
  bool _retrying = false;

  /// The value last sent, whether or not it arrived.
  bool? _sent;
  bool _undelivered = false;
  int _failures = 0;

  /// One per event sent within the last [window].
  final _recent = <Timer>{};

  /// Runs while the server asked for a pause.
  Timer? _pause;

  /// Whether something waits for [_recent] or [_pause] to make room.
  bool _waiting = false;

  /// Call whenever the mute may have changed.
  void check() {
    if (current() == _sent) return;
    // A change does not wait for a retry, which can be minutes away.
    if (_waiting || (_timer != null && !_retrying)) return;
    _schedule(delay);
  }

  /// A membership is going out now; returns the value to put on it.
  bool sending() {
    late final Timer slot;
    slot = Timer(window, () {
      _recent.remove(slot);
      _roomMade();
    });
    _recent.add(slot);
    _undelivered = false;
    return _sent = current();
  }

  /// The membership from the last [sending] arrived.
  void succeeded() {
    _undelivered = false;
    _failures = 0;
    if (_retrying) _cancel();
  }

  /// It did not. The old value would stand until the next change, and "muted"
  /// next to somebody who is talking is worse than nothing, so it is repeated
  /// until it arrives, unless the server refuses it [forGood].
  ///
  /// [pause] is how long the server wants nothing more from us. Unlike a
  /// retry, it also holds for a new change.
  void failed({bool forGood = false, Duration? pause}) {
    if (pause != null) {
      _pause?.cancel();
      _pause = Timer(pause, () {
        _pause = null;
        _roomMade();
      });
    }
    _undelivered = !forGood;
    if (forGood) {
      if (_retrying) _cancel();
      return;
    }
    final wait = retryDelay * (1 << _failures.clamp(0, 10));
    _failures++;
    // A change about to be sent carries this one too.
    if (_timer != null && !_retrying) return;
    _schedule(wait > _maxRetryDelay ? _maxRetryDelay : wait, retry: true);
  }

  /// The call is over.
  void stop() {
    _cancel();
    for (final slot in _recent) {
      slot.cancel();
    }
    _recent.clear();
    _pause?.cancel();
    _pause = null;
    _waiting = false;
    _sent = null;
    _undelivered = false;
    _failures = 0;
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _retrying = false;
  }

  void _schedule(Duration after, {bool retry = false}) {
    _cancel();
    _retrying = retry;
    _timer = Timer(after, () {
      _timer = null;
      _retrying = false;
      _send();
    });
  }

  void _send() {
    if (!_undelivered && current() == _sent) return;
    if (_pause != null || _recent.length >= burst) {
      _waiting = true;
      return;
    }
    publish();
  }

  void _roomMade() {
    if (!_waiting) return;
    _waiting = false;
    _send();
  }
}
