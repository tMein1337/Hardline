// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

#ifndef HARDLINE_SCREENCAST_APP_AUDIO_H_
#define HARDLINE_SCREENCAST_APP_AUDIO_H_

#include <pulse/pulseaudio.h>

#include <atomic>
#include <cstdint>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "rtc_audio_source.h"

namespace hardline_screencast {

// The sound of every other program, for a Wayland screen share.
//
// The portal shares pictures only, and does not say what was picked, so
// there is no window to take the sound of. This takes what Windows takes
// when a whole screen is shared: everything that plays, except Hardline
// itself. Leaving Hardline out matters: its playback is the call, and
// sending that back would give everybody an echo of themselves.
//
// The default sink's monitor cannot leave one program out. So each playing
// stream (a "sink input") is recorded on its own, through the PulseAudio
// API, which PipeWire also serves, as pavucontrol does for its level
// meters, and the streams are mixed here into 10 ms stereo frames for the
// WebRTC audio source. Streams that start later are picked up as they
// appear; Hardline's own, and those of another Hardline window, never are.
class AppAudioCapture {
 public:
  explicit AppAudioCapture(
      libwebrtc::scoped_refptr<libwebrtc::RTCAudioSource> source);
  ~AppAudioCapture();

  AppAudioCapture(const AppAudioCapture&) = delete;
  AppAudioCapture& operator=(const AppAudioCapture&) = delete;

  // Starts connecting to the sound server, without waiting for it, and
  // starts mixing. False with `error` set when there is no sound server to
  // talk to at all.
  bool Start(std::string* error);

 private:
  // One recorded program stream.
  struct Input {
    pa_stream* stream = nullptr;
    uint32_t sink = PA_INVALID_INDEX;
  };

  // Samples of one input waiting to be mixed. Only touched under `mutex_`.
  struct Pending {
    std::vector<int16_t> samples;
    // Set once enough has arrived to mix without running dry at once;
    // cleared once it has stopped, so it refills before it is heard again
    // instead of crackling.
    bool primed = false;
    // 10 ms ticks in a row with nothing to mix.
    int starved = 0;
    // 10 ms ticks since samples last arrived.
    int idle_ticks = 0;
    // Its program's stream has ended: played to the end, then dropped.
    bool draining = false;
  };

  // pulse callbacks, all on the pulse mainloop thread.
  static void OnContextState(pa_context* context, void* data);
  static void OnSubscription(pa_context* context,
                             pa_subscription_event_type_t type, uint32_t index,
                             void* data);
  static void OnSinkInfo(pa_context* context, const pa_sink_info* info, int eol,
                         void* data);
  static void OnSinkInputInfo(pa_context* context,
                              const pa_sink_input_info* info, int eol,
                              void* data);
  static void OnRead(pa_stream* stream, size_t bytes, void* data);
  static void OnStreamState(pa_stream* stream, void* data);

  void HandleSinkInput(const pa_sink_input_info& info);
  void AddInput(uint32_t index, uint32_t sink, uint32_t monitor);
  void RemoveInput(uint32_t index);
  bool IsOwn(const pa_proplist* properties) const;
  // Whether a stream only passes on what others played (a loopback, a
  // filter), which would send them, and the call, a second time.
  static bool IsRelay(const pa_sink_input_info& info);

  void MixLoop();

  libwebrtc::scoped_refptr<libwebrtc::RTCAudioSource> source_;

  pa_threaded_mainloop* mainloop_ = nullptr;
  pa_context* context_ = nullptr;

  // Mainloop thread only.
  std::map<uint32_t, Input> inputs_;
  // Sink index to the index of its monitor source.
  std::map<uint32_t, uint32_t> monitors_;
  // Sink inputs waiting for their sink's info.
  std::map<uint32_t, uint32_t> waiting_for_sink_;
  // Sink inputs whose recording failed, to drop outside its callback.
  std::vector<std::pair<pa_stream*, uint32_t>> failed_;

  std::mutex mutex_;
  std::map<uint32_t, Pending> pending_;

  std::atomic<bool> running_{false};
  std::thread mixer_;

  const uint32_t own_pid_;
  std::string own_binary_;
};

}  // namespace hardline_screencast

#endif  // HARDLINE_SCREENCAST_APP_AUDIO_H_
