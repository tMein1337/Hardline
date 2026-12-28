// Hardline patch: a second noise suppressor for the microphone. Not part of
// upstream flutter_webrtc.
//
// Copyright 2026 Mein1337. Licensed under the MIT License, like the rest of
// this package (see LICENSE).

#ifndef FLUTTER_NOISE_FILTER_HXX
#define FLUTTER_NOISE_FILTER_HXX

#include <atomic>
#include <cstdint>
#include <memory>
#include <vector>

#include "rtc_audio_processing.h"

struct DenoiseState;

namespace flutter_webrtc_plugin {

// Changes the sample rate of 10 ms frames by `up / down`, two small whole
// numbers: a windowed sinc low-pass on the samples spread `up` apart, of
// which every `down`th is kept. Delays by 0.5 ms between 48 and 32 kHz, 1 ms
// between 48 and 16 kHz and 2 ms between 48 and 8 kHz.
class RateConverter {
 public:
  RateConverter(int up, int down);

  // Reads `count` samples and writes `count * up / down`, which must come out
  // whole. `in` and `out` must not overlap.
  void Process(const float* in, int count, float* out);

 private:
  const int up_;
  const int down_;
  std::vector<float> taps_;
  // The samples before the frame that the low-pass still reaches, then the
  // frame.
  std::vector<float> window_;
  size_t history_;
};

// Runs the microphone through RNNoise (third_party/rnnoise), a small
// recurrent network trained to tell a voice from everything else. WebRTC's
// own suppressor estimates a steady noise floor and subtracts it, which
// leaves a keyboard or a click alone; this one takes those out too.
//
// It sits where libwebrtc lets a client put its own processing: after echo
// cancellation and the rest, on the 10 ms frames WebRTC is about to encode.
// RNNoise wants 48 kHz, which is what WebRTC processes most microphones at.
// A microphone of 32 kHz or less (a Bluetooth headset) is processed at its
// own rate; its frames are brought to 48 kHz for the filter and back.
//
// Its overlapping windows delay the microphone by 10 ms while it is on, and
// the change of rate there and back by twice what RateConverter says.
//
// One for the process, never destroyed: libwebrtc keeps the pointer for as
// long as audio runs, and cannot be given a null one in its place.
class NoiseFilter : public libwebrtc::RTCAudioProcessing::CustomProcessing {
 public:
  // The one filter, installed in `processing` unless it is there already.
  // On the platform thread.
  static NoiseFilter* Install(libwebrtc::RTCAudioProcessing* processing);

  // From any thread. A filter switched on starts from silence.
  void SetEnabled(bool enabled) { enabled_.store(enabled); }
  bool enabled() const { return enabled_.load(); }

  // How many frames went through the filter, and how many were passed over
  // while it was on because they were not 10 ms at a rate WebRTC processes
  // at. For tests and the log.
  int64_t filtered() const { return filtered_.load(); }
  int64_t skipped() const { return skipped_.load(); }

  // libwebrtc::RTCAudioProcessing::CustomProcessing, on WebRTC's audio thread.
  void Initialize(int sample_rate_hz, int num_channels) override;
  void Process(int num_bands,
               int num_frames,
               int buffer_size,
               float* buffer) override;
  void Reset(int new_rate) override;
  void Release() override;

 private:
  // A stereo microphone stays stereo through WebRTC's processing while
  // something stereo is sent (a shared screen's sound) and echo cancellation
  // is off. More than two it never is.
  static constexpr int kMaxChannels = 2;

  struct Channel {
    DenoiseState* state = nullptr;
    std::unique_ptr<RateConverter> widen;
    std::unique_ptr<RateConverter> narrow;
  };

  NoiseFilter() = default;
  ~NoiseFilter() = default;

  // Forgets what was heard so far.
  void Clear();

  std::atomic<bool> enabled_{false};
  std::atomic<int> num_channels_{1};
  std::atomic<int64_t> filtered_{0};
  std::atomic<int64_t> skipped_{0};

  // Only on the audio thread.
  Channel channels_[kMaxChannels];
  int frames_ = 0;
};

}  // namespace flutter_webrtc_plugin

#endif  // FLUTTER_NOISE_FILTER_HXX
