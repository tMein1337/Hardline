// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;
import 'package:livekit_client/livekit_client.dart' as lk;

/// How often a call's sound is measured.
const kCallQualityInterval = Duration(seconds: 10);

/// Loss, in percent of an interval's packets, from which a reading is worth a
/// line in the log even when nobody asked for one.
const kTroubledLossPercent = 2.0;

/// The jitter buffer's delay from which a reading is worth a line in the log.
const kTroubledBufferMs = 150;

/// How long trouble that lasts stays out of the log once it has been logged.
///
/// The log keeps a few thousand lines, and a report copies less than that. A
/// call on a lossy line would otherwise fill it in an hour and push out the
/// join and the error somebody wanted to report.
const kTroubleRepeat = Duration(minutes: 1);

/// What one stream of sound did between two readings.
@immutable
class AudioStreamQuality {
  const AudioStreamQuality({
    required this.sending,
    required this.name,
    this.codec,
    this.kbps,
    this.lossPercent,
    this.jitterMs,
    this.bufferMs,
    this.concealedPercent,
  });

  /// Whether we send it. Otherwise we receive it.
  final bool sending;

  /// The track, as WebRTC names it.
  final String name;

  /// The codec and its parameters: `opus 48000 Hz 1 ch (useinbandfec=1)`.
  final String? codec;

  /// The data rate since the reading before, in kbit/s. Null on a first
  /// reading, which has nothing to compare with.
  final double? kbps;

  /// Packets lost since the reading before, in percent. For a stream we send
  /// it is what the server reports having missed.
  final double? lossPercent;

  /// The jitter WebRTC measures on arrival, in milliseconds.
  final double? jitterMs;

  /// How long sound waited in the jitter buffer since the reading before, in
  /// milliseconds. Only for a stream we receive.
  final double? bufferMs;

  /// How much of what was played since the reading before was made up
  /// because its packet was missing or late, in percent. Only for a stream we
  /// receive.
  ///
  /// Without the silence WebRTC plays while nothing is being sent at all,
  /// which it counts as concealed too. What is left still includes the fade
  /// into that silence, each time somebody mutes or their noise gate shuts,
  /// so this is a figure to read next to the loss and not one that says
  /// [troubled] by itself.
  final double? concealedPercent;

  /// Whether a listener would notice: packets are being lost, or sound waits
  /// long in the jitter buffer, which is where late packets show.
  bool get troubled =>
      (lossPercent ?? 0) >= kTroubledLossPercent ||
      (bufferMs ?? 0) >= kTroubledBufferMs;

  @override
  String toString() {
    String number(double value, int digits) => value.toStringAsFixed(digits);
    final parts = <String>[
      ?codec,
      if (kbps case final value?) '${number(value, 0)} kbit/s',
      if (lossPercent case final value?)
        sending
            ? '${number(value, 1)}% lost on the way to the server'
            : '${number(value, 1)}% lost',
      if (jitterMs case final value?) 'jitter ${number(value, 0)} ms',
      if (bufferMs case final value?) 'buffered ${number(value, 0)} ms',
      if (concealedPercent case final value?) '${number(value, 1)}% concealed',
    ];
    final direction = sending ? 'sending' : 'receiving';
    return '$direction $name: ${parts.isEmpty ? 'no figures yet' : parts.join(', ')}';
  }
}

/// The route a peer connection's media takes: `host udp -> host, round trip
/// 24 ms`, or null before a candidate pair is chosen.
///
/// `relay` on our side means a TURN server carries the call, and the protocol
/// in brackets is how we reach it: `relay udp (via tcp)` is sound sent over
/// TCP, which waits for every lost packet instead of skipping it.
@visibleForTesting
String? routeOf(List<StatsReport> reports) {
  final byId = {for (final report in reports) report.id: report};
  String? selectedId;
  StatsReport? chosen;
  for (final report in reports) {
    final values = report.values;
    if (report.type == 'transport') {
      selectedId = values['selectedCandidatePairId'] as String? ?? selectedId;
    } else if (report.type == 'candidate-pair') {
      final selected = values['selected'] == true;
      final nominated = values['nominated'] == true;
      if (selected || (nominated && chosen == null)) chosen = report;
    }
  }
  if (selectedId != null) chosen = byId[selectedId] ?? chosen;
  if (chosen == null) return null;

  final local = byId[chosen.values['localCandidateId']]?.values;
  final remote = byId[chosen.values['remoteCandidateId']]?.values;
  final relayProtocol = local?['relayProtocol'];
  final ours = [
    '${local?['candidateType'] ?? '?'} ${local?['protocol'] ?? '?'}',
    if (relayProtocol is String && relayProtocol.isNotEmpty)
      '(via $relayProtocol)',
  ].join(' ');
  final rtt = chosen.values['currentRoundTripTime'];
  return [
    '$ours -> ${remote?['candidateType'] ?? '?'}',
    if (rtt is num) 'round trip ${(rtt * 1000).round()} ms',
  ].join(', ');
}

/// Decides which troubled streams are due a line in the log.
///
/// Each stream by itself: one that stays troubled all call must not keep a
/// second one, which turns bad for a minute in between, out of the log.
@visibleForTesting
class TroubleThrottle {
  final _logged = <String, DateTime>{};

  /// The troubled among the [streams] of the connection [label] that were
  /// not logged within [kTroubleRepeat] before [now], which this counts as
  /// logging them.
  List<AudioStreamQuality> due(
    String label,
    List<AudioStreamQuality> streams,
    DateTime now,
  ) {
    String keyOf(AudioStreamQuality stream) =>
        '$label|${stream.sending}|${stream.name}';
    final present = {for (final stream in streams) keyOf(stream)};
    _logged.removeWhere(
      (key, _) => key.startsWith('$label|') && !present.contains(key),
    );

    final due = <AudioStreamQuality>[];
    for (final stream in streams) {
      if (!stream.troubled) continue;
      final before = _logged[keyOf(stream)];
      if (before != null && now.difference(before) < kTroubleRepeat) continue;
      _logged[keyOf(stream)] = now;
      due.add(stream);
    }
    return due;
  }

  void clear() => _logged.clear();
}

/// Turns the statistics of a call's peer connections into figures per stream
/// of sound.
///
/// Most of what WebRTC counts is counted since the stream began, and an
/// average over a whole call hides the bad minute somebody is asking about.
/// So this keeps the counters of the reading before and reports what happened
/// in between.
class CallQualityMeter {
  /// [microsecondTimestamps] is whether a report's timestamp counts
  /// microseconds, as flutter_webrtc's native plugins pass it on, rather than
  /// the milliseconds of a browser.
  CallQualityMeter({this.microsecondTimestamps = !kIsWeb});

  final bool microsecondTimestamps;

  final _before = <String, Map<String, num>>{};

  /// The sound streams in [reports], compared with the reading before.
  List<AudioStreamQuality> read(List<StatsReport> reports) {
    final byId = {for (final report in reports) report.id: report};
    // What the server says about a stream we send, by that stream's id.
    final atServer = <String, StatsReport>{
      for (final report in reports)
        if (report.type == 'remote-inbound-rtp')
          if (report.values['localId'] case final String id) id: report,
    };

    final streams = <AudioStreamQuality>[];
    final seen = <String>{};
    for (final report in reports) {
      final sending = report.type == 'outbound-rtp';
      if (!sending && report.type != 'inbound-rtp') continue;
      final values = report.values;
      if ((values['kind'] ?? values['mediaType']) != 'audio') continue;

      seen.add(report.id);
      final remote = atServer[report.id]?.values;
      final now = <String, num>{
        'at': report.timestamp,
        for (final key in _counted)
          if (values[key] case final num value) key: value,
        if (remote?['packetsLost'] case final num value) 'lostAtServer': value,
      };
      final before = _before[report.id];
      _before[report.id] = now;

      double? since(String key) {
        final a = before?[key], b = now[key];
        return a == null || b == null ? null : (b - a).toDouble();
      }

      double? percent(double? part, double? whole) =>
          part == null || whole == null || whole <= 0
          ? null
          : (100 * part / whole).clamp(0, 100).toDouble();

      final seconds = switch (since('at')) {
        final ticks? when ticks > 0 =>
          ticks / (microsecondTimestamps ? 1e6 : 1e3),
        _ => null,
      };
      final bytes = since(sending ? 'bytesSent' : 'bytesReceived');
      final jitter = (sending ? remote : values)?['jitter'];
      final lost = since(sending ? 'lostAtServer' : 'packetsLost');
      final arrived = since(sending ? 'packetsSent' : 'packetsReceived');
      final emitted = since('jitterBufferEmittedCount');
      final waited = since('jitterBufferDelay');
      final concealed = since('concealedSamples');
      // Absent from a report means none, not unknown.
      final silent = since('silentConcealedSamples') ?? 0;

      streams.add(
        AudioStreamQuality(
          sending: sending,
          name:
              values['trackIdentifier'] as String? ??
              values['mid']?.toString() ??
              report.id,
          codec: _codecOf(byId[values['codecId']]),
          kbps: bytes == null || seconds == null
              ? null
              : bytes * 8 / 1000 / seconds,
          lossPercent: lost == null || arrived == null
              ? null
              // Of what was sent: what arrived and what did not. A stream we
              // send counts all of it as sent already.
              : percent(lost, sending ? arrived : arrived + lost),
          jitterMs: jitter is num ? jitter * 1000 : null,
          bufferMs: waited == null || emitted == null || emitted <= 0
              ? null
              : 1000 * waited / emitted,
          concealedPercent: percent(
            concealed == null ? null : concealed - silent,
            since('totalSamplesReceived'),
          ),
        ),
      );
    }
    _before.removeWhere((id, _) => !seen.contains(id));
    return streams;
  }

  static const _counted = [
    'bytesSent',
    'bytesReceived',
    'packetsSent',
    'packetsReceived',
    'packetsLost',
    'jitterBufferDelay',
    'jitterBufferEmittedCount',
    'concealedSamples',
    'silentConcealedSamples',
    'totalSamplesReceived',
  ];

  static String? _codecOf(StatsReport? codec) {
    if (codec == null) return null;
    final values = codec.values;
    final mime = values['mimeType'];
    final name = mime is String ? mime.split('/').last : '?';
    final fmtp = values['sdpFmtpLine'];
    return [
      name,
      if (values['clockRate'] case final num rate) '$rate Hz',
      if (values['channels'] case final num channels) '$channels ch',
      if (fmtp is String && fmtp.isNotEmpty) '($fmtp)',
    ].join(' ');
  }
}

/// Writes a call's sound quality into the log while the call runs.
///
/// "It sounds worse than TeamSpeak" has a dozen possible causes, and from the
/// outside they are the same complaint: a detour over TCP, packets lost on the
/// way, a jitter buffer grown large after a stall. Each of them is a number
/// WebRTC already keeps. This prints them: the route of each peer connection
/// and, per stream of sound, data rate, loss, jitter, the time spent in the
/// jitter buffer and how much had to be concealed.
///
/// One reading early in the call is logged in full. After that only streams
/// a listener would notice something on ([AudioStreamQuality.troubled]), each
/// once every [kTroubleRepeat] while that lasts. With [verbose], which is the
/// "log call connection details" setting, every reading is logged in full.
class CallQualityLog {
  CallQualityLog({required this.verbose, this.interval = kCallQualityInterval});

  /// Whether every reading is logged, read anew each time.
  final bool Function() verbose;

  final Duration interval;

  Timer? _timer;
  bool _reading = false;
  var _readings = 0;
  final _throttle = TroubleThrottle();
  final _meters = <String, CallQualityMeter>{};

  /// Starts measuring [room], and stops measuring the one before.
  void start(lk.Room room) {
    stop();
    _timer = Timer.periodic(interval, (_) => unawaited(_read(room)));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _readings = 0;
    _throttle.clear();
    _meters.clear();
  }

  Future<void> _read(lk.Room room) async {
    // A reading that outlasts the interval is not overtaken by the next one:
    // the two would compare with the same reading before.
    if (_reading) return;
    _reading = true;
    final timer = _timer;
    try {
      // `Room.engine` is `@internal` upstream; see `logIceCandidates` for why
      // that is accepted for a diagnostic.
      final transports = [
        // ignore: invalid_use_of_internal_member
        ('publisher', room.engine.publisher),
        // ignore: invalid_use_of_internal_member
        ('subscriber', room.engine.subscriber),
      ];
      final readings = <(String, String?, List<AudioStreamQuality>)>[];
      for (final (label, transport) in transports) {
        if (transport == null) continue;
        // ignore: invalid_use_of_internal_member
        final reports = await transport.pc.getStats();
        final streams = _meters
            .putIfAbsent(label, CallQualityMeter.new)
            .read(reports);
        readings.add((label, routeOf(reports), streams));
      }
      // Stopped, or started for another call, while the statistics were read.
      if (timer != _timer) return;

      // The second reading is the first that can say what happened in an
      // interval, so it is the one logged in full.
      _readings++;
      final all = verbose() || _readings == 2;
      final now = DateTime.now();
      for (final (label, route, streams) in readings) {
        // Asked in every case, so that what is logged in full counts too.
        final due = _throttle.due(label, streams, now);
        final shown = all ? streams : due;
        if (shown.isEmpty && !(all && route != null)) continue;
        if (route != null) debugPrint('[voice] quality: $label route: $route');
        for (final stream in shown) {
          debugPrint('[voice] quality: $label $stream');
        }
      }
    } catch (error) {
      // The connection went down between the tick and the call. Nothing to
      // measure, and the next tick may not come.
      debugPrint('[voice] quality: could not read statistics: $error');
    } finally {
      _reading = false;
    }
  }
}
