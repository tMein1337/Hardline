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
  final Duration retryDelay;

  static const _maxRetries = 3;

  Timer? _timer;
  bool? _sent;
  int _failures = 0;

  /// Call whenever the mute may have changed.
  void check() {
    if (_timer != null || current() == _sent) return;
    // A new change gets its own retries.
    _failures = 0;
    _schedule(delay);
  }

  /// A membership is going out now; returns the value to put on it.
  bool sending() => _sent = current();

  /// The membership from the last [sending] arrived.
  void succeeded() => _failures = 0;

  /// It did not. The old value would stand until the next change, and "muted"
  /// next to somebody who is talking is worse than nothing, so try again. Not
  /// for ever: a room may simply not allow it.
  void failed() {
    if (++_failures > _maxRetries) return;
    _sent = null;
    _timer?.cancel();
    _schedule(retryDelay);
  }

  /// The call is over.
  void stop() {
    _timer?.cancel();
    _timer = null;
    _sent = null;
    _failures = 0;
  }

  void _schedule(Duration after) {
    _timer = Timer(after, () {
      _timer = null;
      if (current() != _sent) publish();
    });
  }
}
