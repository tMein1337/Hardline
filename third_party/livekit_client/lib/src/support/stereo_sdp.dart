// Hardline patch: stereo Opus. Not part of upstream livekit_client.
//
// Copyright 2026 Mein1337. Licensed under the Apache License, Version 2.0,
// like the rest of this package (see LICENSE).

import 'package:sdp_transform/sdp_transform.dart' as sdp_transform;

/// Adds `stereo=1` (and `sprop-stereo=1` when [send]) to the Opus `fmtp` of
/// one parsed m-section. Returns whether the section has Opus at all.
///
/// In WebRTC the two parameters mean different things. `stereo=1` in a
/// description says "I want to *receive* stereo", and it is the remote
/// description's `stereo=1` that makes the local encoder send two channels.
/// `sprop-stereo=1` says "I am likely to *send* stereo"; LiveKit clients read
/// it from the server's offer to decide which tracks to ask for in stereo.
bool addOpusStereo(Map<String, dynamic> media, {required bool send}) {
  final payloads = <int>[
    for (final rtp in (media['rtp'] as List? ?? const []))
      if ((rtp['codec'] as String?)?.toLowerCase() == 'opus') rtp['payload'] as int,
  ];
  if (payloads.isEmpty) return false;

  final fmtps = (media['fmtp'] as List? ?? <dynamic>[]).toList();
  for (final payload in payloads) {
    final index = fmtps.indexWhere((f) => f['payload'] == payload);
    final config = index < 0 ? '' : fmtps[index]['config'] as String? ?? '';
    final params = config.isEmpty ? <String>[] : config.split(';');
    void ensure(String key) {
      params.removeWhere((p) => p.trim().startsWith('$key='));
      params.add('$key=1');
    }

    ensure('stereo');
    if (send) ensure('sprop-stereo');
    final entry = <String, dynamic>{'payload': payload, 'config': params.join(';')};
    if (index < 0) {
      fmtps.add(entry);
    } else {
      fmtps[index] = entry;
    }
  }
  media['fmtp'] = fmtps;
  return true;
}

/// Asks for stereo on every Opus section of a subscriber answer.
///
/// Every audio section, not only those the server marked `sprop-stereo`: a
/// stereo=1 answer to a mono stream decodes to two identical channels and
/// costs nothing audible, while a missing one turns a stereo stream into
/// mono at this end. Not every server marks its offer reliably.
String mungeAnswerForStereoReceive(String sdp) {
  final parsed = sdp_transform.parse(sdp);
  var changed = false;
  for (final media in (parsed['media'] as List? ?? const [])) {
    if (media['type'] == 'audio') {
      changed = addOpusStereo(media as Map<String, dynamic>, send: false) || changed;
    }
  }
  return changed ? sdp_transform.write(parsed, null) : sdp;
}

/// Marks the sections carrying one of [cids] as stereo in a publisher
/// description: in our offer so the server learns the track is stereo, and
/// in its answer so libwebrtc's Opus encoder sends two channels whatever the
/// server answered. Returns the mids it touched, and the rewritten SDP.
({String sdp, Set<String> mids}) mungePublisherForStereo(String sdp, Set<String> cids, {Set<String> mids = const {}}) {
  if (cids.isEmpty && mids.isEmpty) return (sdp: sdp, mids: const {});
  final parsed = sdp_transform.parse(sdp);
  final touched = <String>{};
  for (final media in (parsed['media'] as List? ?? const [])) {
    if (media['type'] != 'audio') continue;
    final mid = media['mid']?.toString();
    final msid = media['msid'];
    final ours = (mid != null && mids.contains(mid)) || (msid is String && cids.any(msid.contains));
    if (ours && addOpusStereo(media as Map<String, dynamic>, send: true) && mid != null) {
      touched.add(mid);
    }
  }
  return (sdp: touched.isEmpty ? sdp : sdp_transform.write(parsed, null), mids: touched);
}
