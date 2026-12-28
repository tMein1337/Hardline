// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

#ifndef HARDLINE_SCREENCAST_WEBRTC_BRIDGE_H_
#define HARDLINE_SCREENCAST_WEBRTC_BRIDGE_H_

#include <string>

#include "rtc_audio_source.h"
#include "rtc_types.h"
#include "rtc_video_frame.h"
#include "rtc_video_source.h"

namespace hardline_screencast {

// A local video track that this process feeds frames into itself, registered
// with flutter_webrtc as if its own getDisplayMedia had made it. The Dart side
// then wraps `stream_id`/`track_id` in a MediaStream exactly as flutter_webrtc
// does with a getDisplayMedia answer, and LiveKit publishes it like any other
// screen share.
struct InjectedTrack {
  std::string stream_id;
  std::string track_id;
  libwebrtc::scoped_refptr<libwebrtc::RTCVideoSource> source;

  // Set by AddInjectedAudio: an audio track, in a stream of its own.
  std::string audio_stream_id;
  std::string audio_track_id;
  libwebrtc::scoped_refptr<libwebrtc::RTCAudioSource> audio_source;
};

// Creates the track inside flutter_webrtc's own peer connection factory, so it
// can be added to the call's peer connection. Call on the platform thread.
// Returns false with `error` set when flutter_webrtc has no factory yet (no
// call has been joined) or is not loaded at all.
bool CreateInjectedTrack(InjectedTrack* out, std::string* error);

// Adds an audio track, fed through `audio_source`, to a track made by
// CreateInjectedTrack, in a stream of its own. Its sound goes out as it is:
// kCustom audio goes around WebRTC's echo cancellation, gain control and noise
// suppression.
//
// `microphone` is how the call's microphone is processed. libwebrtc has one
// set of these options for all tracks and takes the one published last, so
// asking for anything else here would change the microphone. Call on the
// platform thread.
bool AddInjectedAudio(InjectedTrack* track,
                      const libwebrtc::RTCAudioOptions& microphone,
                      std::string* error);

// Takes back what AddInjectedAudio added, when its sound never reached Dart
// (which would otherwise be the one to dispose it). Call on the platform
// thread.
void RemoveInjectedAudio(InjectedTrack* track);

}  // namespace hardline_screencast

#endif  // HARDLINE_SCREENCAST_WEBRTC_BRIDGE_H_
