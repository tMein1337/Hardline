// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "app_audio.h"

#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace hardline_screencast {

namespace {

// What the WebRTC audio source is fed, as flutter_webrtc's own loopback
// capturers do: 16-bit, 48 kHz, stereo, 10 ms at a time.
constexpr int kSampleRate = 48000;
constexpr int kChannels = 2;
constexpr size_t kFrames = kSampleRate / 100;
constexpr size_t kFrameSamples = kFrames * kChannels;

// An input is mixed once 60 ms are waiting: PipeWire hands audio over in
// blocks of its graph quantum, 21 ms by default and more on Bluetooth or
// when saving power, and the buffer has to bridge the time between two
// blocks. It never holds more than 200 ms: a program whose clock runs a
// little fast loses the surplus in one small skip rather than drifting
// ever further behind its picture.
constexpr size_t kPrimeSamples = 6 * kFrameSamples;
constexpr size_t kMaxSamples = 20 * kFrameSamples;
constexpr size_t kTrimToSamples = 8 * kFrameSamples;
// A primed input that comes up short is padded with silence and stays
// primed; only after this many 10 ms ticks with nothing at all has it
// stopped, and refills before it is heard again.
constexpr int kStarvedTicks = 10;
// An unprimed input with less than that is played anyway once nothing more
// has arrived for this many ticks: a click shorter than 60 ms.
constexpr int kQuietTicks = 3;

// Requests fail with no operation (null) when the connection has just gone;
// unreferencing null would abort the whole app.
void Unref(pa_operation* operation) {
  if (operation != nullptr) pa_operation_unref(operation);
}

std::string OwnBinary() {
  char path[PATH_MAX];
  const ssize_t length = readlink("/proc/self/exe", path, sizeof(path) - 1);
  if (length <= 0) return std::string();
  path[length] = '\0';
  const char* slash = strrchr(path, '/');
  return slash != nullptr ? std::string(slash + 1) : std::string(path);
}

}  // namespace

AppAudioCapture::AppAudioCapture(
    libwebrtc::scoped_refptr<libwebrtc::RTCAudioSource> source)
    : source_(source),
      own_pid_(static_cast<uint32_t>(getpid())),
      own_binary_(OwnBinary()) {}

AppAudioCapture::~AppAudioCapture() {
  running_ = false;
  if (mixer_.joinable()) mixer_.join();
  if (mainloop_ == nullptr) return;

  pa_threaded_mainloop_lock(mainloop_);
  for (auto& entry : inputs_) {
    pa_stream_set_state_callback(entry.second.stream, nullptr, nullptr);
    pa_stream_set_read_callback(entry.second.stream, nullptr, nullptr);
    pa_stream_disconnect(entry.second.stream);
    pa_stream_unref(entry.second.stream);
  }
  inputs_.clear();
  for (const auto& entry : failed_) pa_stream_unref(entry.first);
  failed_.clear();
  if (context_ != nullptr) {
    pa_context_set_state_callback(context_, nullptr, nullptr);
    pa_context_set_subscribe_callback(context_, nullptr, nullptr);
    pa_context_disconnect(context_);
    pa_context_unref(context_);
    context_ = nullptr;
  }
  pa_threaded_mainloop_unlock(mainloop_);
  pa_threaded_mainloop_stop(mainloop_);
  pa_threaded_mainloop_free(mainloop_);
}

bool AppAudioCapture::Start(std::string* error) {
  mainloop_ = pa_threaded_mainloop_new();
  if (mainloop_ == nullptr) {
    *error = "could not create the sound server loop";
    return false;
  }
  context_ = pa_context_new(pa_threaded_mainloop_get_api(mainloop_),
                            "Hardline screen share");
  if (context_ == nullptr) {
    *error = "could not create a sound server context";
    return false;
  }
  pa_context_set_state_callback(context_, OnContextState, this);
  if (pa_context_connect(context_, nullptr, PA_CONTEXT_NOAUTOSPAWN, nullptr) <
          0 ||
      pa_threaded_mainloop_start(mainloop_) < 0) {
    *error = std::string("no sound server: ") +
             pa_strerror(pa_context_errno(context_));
    return false;
  }

  running_ = true;
  mixer_ = std::thread(&AppAudioCapture::MixLoop, this);
  return true;
}

// The connection settles on the pulse thread, not in Start: Start runs on
// the platform thread, and a sound server that is slow to answer must not
// freeze the window. Until it is ready, and if it never is, the share's
// track carries silence.
void AppAudioCapture::OnContextState(pa_context* context, void* data) {
  auto* self = static_cast<AppAudioCapture*>(data);
  switch (pa_context_get_state(context)) {
    case PA_CONTEXT_READY:
      pa_context_set_subscribe_callback(context, OnSubscription, self);
      Unref(pa_context_subscribe(
          context,
          static_cast<pa_subscription_mask_t>(PA_SUBSCRIPTION_MASK_SINK |
                                              PA_SUBSCRIPTION_MASK_SINK_INPUT),
          nullptr, nullptr));
      // Sinks first: every input needs its sink's monitor. Requests are
      // answered in order, so the inputs that follow find them.
      Unref(pa_context_get_sink_info_list(context, OnSinkInfo, self));
      Unref(
          pa_context_get_sink_input_info_list(context, OnSinkInputInfo, self));
      break;
    case PA_CONTEXT_FAILED:
      fprintf(stderr, "[screencast] no sound server for the share: %s\n",
              pa_strerror(pa_context_errno(context)));
      break;
    default:
      break;
  }
}

void AppAudioCapture::OnSubscription(pa_context* context,
                                     pa_subscription_event_type_t type,
                                     uint32_t index, void* data) {
  auto* self = static_cast<AppAudioCapture*>(data);
  const auto facility = type & PA_SUBSCRIPTION_EVENT_FACILITY_MASK;
  const auto kind = type & PA_SUBSCRIPTION_EVENT_TYPE_MASK;

  if (facility == PA_SUBSCRIPTION_EVENT_SINK) {
    if (kind == PA_SUBSCRIPTION_EVENT_REMOVE) {
      self->monitors_.erase(index);
    } else {
      Unref(
          pa_context_get_sink_info_by_index(context, index, OnSinkInfo, self));
    }
  } else if (facility == PA_SUBSCRIPTION_EVENT_SINK_INPUT) {
    if (kind == PA_SUBSCRIPTION_EVENT_REMOVE) {
      self->waiting_for_sink_.erase(index);
      self->RemoveInput(index);
    } else {
      // New, or changed: a stream moved to another sink is recorded from
      // that sink's monitor from then on.
      Unref(pa_context_get_sink_input_info(context, index, OnSinkInputInfo,
                                           self));
    }
  }
}

void AppAudioCapture::OnSinkInfo(pa_context*, const pa_sink_info* info, int eol,
                                 void* data) {
  if (eol != 0 || info == nullptr) return;
  auto* self = static_cast<AppAudioCapture*>(data);
  self->monitors_[info->index] = info->monitor_source;

  // Inputs that turned up before their sink was known.
  for (auto it = self->waiting_for_sink_.begin();
       it != self->waiting_for_sink_.end();) {
    if (it->second == info->index) {
      self->AddInput(it->first, info->index, info->monitor_source);
      it = self->waiting_for_sink_.erase(it);
    } else {
      ++it;
    }
  }
}

void AppAudioCapture::OnSinkInputInfo(pa_context*,
                                      const pa_sink_input_info* info, int eol,
                                      void* data) {
  if (eol != 0 || info == nullptr) return;
  static_cast<AppAudioCapture*>(data)->HandleSinkInput(*info);
}

void AppAudioCapture::HandleSinkInput(const pa_sink_input_info& info) {
  if (IsOwn(info.proplist) || IsRelay(info)) return;
  // Whatever it waited for before, this is where it plays now.
  waiting_for_sink_.erase(info.index);
  if (info.sink == PA_INVALID_INDEX) {
    // Not playing anywhere yet (PipeWire links new streams a moment after
    // announcing them). The change that links it comes as its own event.
    RemoveInput(info.index);
    return;
  }

  auto existing = inputs_.find(info.index);
  if (existing != inputs_.end()) {
    if (existing->second.sink == info.sink) return;
    RemoveInput(info.index);
  }

  auto monitor = monitors_.find(info.sink);
  if (monitor == monitors_.end()) {
    waiting_for_sink_[info.index] = info.sink;
    Unref(pa_context_get_sink_info_by_index(context_, info.sink, OnSinkInfo,
                                            this));
    return;
  }
  AddInput(info.index, info.sink, monitor->second);
}

bool AppAudioCapture::IsOwn(const pa_proplist* properties) const {
  const char* pid =
      pa_proplist_gets(properties, PA_PROP_APPLICATION_PROCESS_ID);
  if (pid != nullptr && strtoul(pid, nullptr, 10) == own_pid_) return true;
  // Another Hardline: a second account runs in a process of its own, and
  // may be in a call of its own whose sound must not go out either.
  const char* binary =
      pa_proplist_gets(properties, PA_PROP_APPLICATION_PROCESS_BINARY);
  return binary != nullptr && !own_binary_.empty() && own_binary_ == binary;
}

bool AppAudioCapture::IsRelay(const pa_sink_input_info& info) {
  // PulseAudio's loopback, combine or tunnel sinks: a stream that no client
  // opened, made by a module, plays what other streams played into it, the
  // call included. (Every client's stream has an owner module too, the
  // protocol's, so that says nothing.)
  if (info.client == PA_INVALID_INDEX) return true;
  // PipeWire's loopbacks and filter chains (and what is built on them, such
  // as EasyEffects) link their capture and playback halves into a group.
  // The playback half is such a relay; the programs behind it are recorded
  // on their own.
  if (pa_proplist_gets(info.proplist, "node.link-group") != nullptr) {
    return true;
  }
  const char* is_virtual = pa_proplist_gets(info.proplist, "node.virtual");
  if (is_virtual != nullptr && strcmp(is_virtual, "true") == 0) return true;
  const char* id = pa_proplist_gets(info.proplist, PA_PROP_APPLICATION_ID);
  return id != nullptr && strcmp(id, "com.github.wwmm.easyeffects") == 0;
}

void AppAudioCapture::AddInput(uint32_t index, uint32_t sink,
                               uint32_t monitor) {
  // Never two recordings of one stream.
  RemoveInput(index);
  if (monitor == PA_INVALID_INDEX) return;

  static const pa_sample_spec spec = {PA_SAMPLE_S16LE, kSampleRate, kChannels};
  pa_stream* stream =
      pa_stream_new(context_, "Hardline screen share", &spec, nullptr);
  if (stream == nullptr) return;
  // Only this program's sound, not all that goes to the sink.
  pa_stream_set_monitor_stream(stream, index);
  pa_stream_set_read_callback(stream, OnRead, this);
  pa_stream_set_state_callback(stream, OnStreamState, this);

  // Small fragments: the mixer takes 10 ms at a time and the share should
  // not lag behind the picture.
  pa_buffer_attr attributes;
  attributes.maxlength = static_cast<uint32_t>(-1);
  attributes.tlength = static_cast<uint32_t>(-1);
  attributes.prebuf = static_cast<uint32_t>(-1);
  attributes.minreq = static_cast<uint32_t>(-1);
  attributes.fragsize = kFrameSamples * sizeof(int16_t);

  const std::string device = std::to_string(monitor);
  if (pa_stream_connect_record(
          stream, device.c_str(), &attributes,
          static_cast<pa_stream_flags_t>(PA_STREAM_DONT_MOVE |
                                         PA_STREAM_ADJUST_LATENCY)) < 0) {
    fprintf(stderr, "[screencast] could not record sink input %u: %s\n", index,
            pa_strerror(pa_context_errno(context_)));
    pa_stream_unref(stream);
    return;
  }
  inputs_[index] = Input{stream, sink};
}

void AppAudioCapture::OnStreamState(pa_stream* stream, void* data) {
  if (pa_stream_get_state(stream) != PA_STREAM_FAILED) return;
  auto* self = static_cast<AppAudioCapture*>(data);
  uint32_t index = PA_INVALID_INDEX;
  for (const auto& entry : self->inputs_) {
    if (entry.second.stream == stream) index = entry.first;
  }
  if (index == PA_INVALID_INDEX) return;
  fprintf(stderr, "[screencast] recording sink input %u failed: %s\n", index,
          pa_strerror(pa_context_errno(self->context_)));
  // Held until then, so the pointer stays valid even if it is replaced.
  pa_stream_ref(stream);
  // Dropped, so that the next change to the program's stream (it moving,
  // say) tries again. Not here: this runs inside the stream's own callback.
  // The index is kept beside it: a failed stream is soon cut off from its
  // context, and then cannot be asked any more.
  self->failed_.push_back({stream, index});
  pa_mainloop_api* api = pa_threaded_mainloop_get_api(self->mainloop_);
  api->defer_new(
      api,
      [](pa_mainloop_api* api, pa_defer_event* event, void* data) {
        api->defer_free(event);
        auto* self = static_cast<AppAudioCapture*>(data);
        for (const auto& [failed, index] : self->failed_) {
          // Only if it is still the recording of its index, not a newer one.
          auto it = self->inputs_.find(index);
          if (it != self->inputs_.end() && it->second.stream == failed) {
            self->RemoveInput(index);
          }
          pa_stream_unref(failed);
        }
        self->failed_.clear();
      },
      self);
}

void AppAudioCapture::RemoveInput(uint32_t index) {
  auto it = inputs_.find(index);
  if (it == inputs_.end()) return;
  pa_stream_set_state_callback(it->second.stream, nullptr, nullptr);
  pa_stream_set_read_callback(it->second.stream, nullptr, nullptr);
  pa_stream_disconnect(it->second.stream);
  pa_stream_unref(it->second.stream);
  inputs_.erase(it);

  // What it already played still goes out: a short sound may be all there
  // was, and the end of a longer one should not be cut off.
  std::lock_guard<std::mutex> lock(mutex_);
  auto pending = pending_.find(index);
  if (pending == pending_.end()) return;
  if (pending->second.samples.empty()) {
    pending_.erase(pending);
  } else {
    pending->second.draining = true;
  }
}

void AppAudioCapture::OnRead(pa_stream* stream, size_t, void* data) {
  auto* self = static_cast<AppAudioCapture*>(data);
  const uint32_t index = pa_stream_get_monitor_stream(stream);

  const void* bytes = nullptr;
  size_t length = 0;
  while (pa_stream_readable_size(stream) > 0) {
    if (pa_stream_peek(stream, &bytes, &length) < 0 || length == 0) return;
    // A hole (no data, only a length) is a gap the server could not fill;
    // it is skipped rather than played as silence, the mixer pads instead.
    if (bytes != nullptr) {
      const auto* samples = static_cast<const int16_t*>(bytes);
      const size_t count = length / sizeof(int16_t);
      std::lock_guard<std::mutex> lock(self->mutex_);
      Pending& input = self->pending_[index];
      input.idle_ticks = 0;
      // A recording of the same stream again (it moved): carry on.
      input.draining = false;
      auto& pending = input.samples;
      pending.insert(pending.end(), samples, samples + count);
      if (pending.size() > kMaxSamples) {
        pending.erase(pending.begin(),
                      pending.end() - static_cast<long>(kTrimToSamples));
      }
    }
    pa_stream_drop(stream);
  }
}

void AppAudioCapture::MixLoop() {
  using Clock = std::chrono::steady_clock;
  constexpr auto kPeriod = std::chrono::milliseconds(10);

  std::vector<int32_t> sum(kFrameSamples);
  std::vector<int16_t> frame(kFrameSamples);
  auto next = Clock::now();

  while (running_) {
    std::fill(sum.begin(), sum.end(), 0);
    {
      std::lock_guard<std::mutex> lock(mutex_);
      for (auto it = pending_.begin(); it != pending_.end();) {
        Pending& input = it->second;
        if (input.draining && input.samples.empty()) {
          it = pending_.erase(it);
          continue;
        }
        ++it;
        if (!input.primed) {
          // Waits for enough to bridge PipeWire's blocks, but not for a
          // sound shorter than that: once nothing more has come for a few
          // ticks, or the stream has ended, what is there is all there is.
          ++input.idle_ticks;
          if (input.samples.size() < kPrimeSamples && !input.draining &&
              (input.samples.empty() || input.idle_ticks < kQuietTicks)) {
            continue;
          }
          input.primed = true;
        }
        const size_t take = std::min(kFrameSamples, input.samples.size());
        for (size_t i = 0; i < take; ++i) sum[i] += input.samples[i];
        input.samples.erase(input.samples.begin(),
                            input.samples.begin() + static_cast<long>(take));
        input.starved = take == 0 ? input.starved + 1 : 0;
        if (input.starved >= kStarvedTicks) {
          input.primed = false;
          input.starved = 0;
        }
      }
    }
    for (size_t i = 0; i < kFrameSamples; ++i) {
      frame[i] = static_cast<int16_t>(
          std::clamp<int32_t>(sum[i], INT16_MIN, INT16_MAX));
    }
    // Silence too, while nothing plays: the track keeps a steady clock and
    // the first sound after a pause is not held back.
    source_->CaptureFrame(frame.data(), 16, kSampleRate, kChannels, kFrames);

    next += kPeriod;
    const auto now = Clock::now();
    if (now - next > 10 * kPeriod) {
      // Fell far behind (the machine was suspended, say): start over
      // instead of catching up in a burst.
      next = now;
    } else {
      std::this_thread::sleep_until(next);
    }
  }
}

}  // namespace hardline_screencast
