// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

/// Decides when a changed mute is worth another membership event.
///
/// The microphone is switched far more often than anything else on the
/// membership, and every write is a room state event the homeserver keeps and
/// rate-limits. So a change waits a moment first: switching back and forth
/// within it sends nothing, and switching without pause sends one event per
/// [delay] at most.
class MuteAnnouncer {
  MuteAnnouncer({
    required this.current,
    required this.publish,
    this.delay = const Duration(seconds: 1),
    this.retryDelay = const Duration(seconds: 10),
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

  static const _maxRetryDelay = Duration(minutes: 5);

  Timer? _timer;

  /// Whether [_timer] is waiting to repeat a write rather than to send a
  /// change.
  bool _retrying = false;

  /// The value last sent, whether or not it arrived.
  bool? _sent;
  bool _undelivered = false;
  int _failures = 0;

  /// Call whenever the mute may have changed.
  void check() {
    if (current() == _sent) return;
    // A change does not wait for a retry, which can be minutes away.
    if (_timer != null && !_retrying) return;
    _schedule(delay);
  }

  /// A membership is going out now; returns the value to put on it.
  bool sending() => _sent = current();

  /// The membership from the last [sending] arrived.
  void succeeded() {
    _undelivered = false;
    _failures = 0;
    if (_retrying) _cancel();
  }

  /// It did not. The old value would stand until the next change, and "muted"
  /// next to somebody who is talking is worse than nothing, so it is repeated
  /// until it arrives, unless the server refuses it [forGood].
  void failed({bool forGood = false}) {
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
      if (_undelivered || current() != _sent) publish();
    });
  }
}
