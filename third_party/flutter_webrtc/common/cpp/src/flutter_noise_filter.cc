// Hardline patch, see the header.
//
// Copyright 2026 Mein1337. Licensed under the MIT License, like the rest of
// this package (see LICENSE).

#include "flutter_noise_filter.h"

#include <algorithm>
#include <cmath>

extern "C" {
#include "rnnoise.h"
}

namespace flutter_webrtc_plugin {

namespace {
// RNNoise works on 10 ms at 48 kHz, in the range of 16-bit samples, which is
// also how WebRTC hands its float frames over.
constexpr int kFrameSize = 480;

// How far the low-pass of a RateConverter reaches to either side, in periods
// of its cut-off.
constexpr int kLobes = 16;

constexpr double kPi = 3.14159265358979323846;
}  // namespace

RateConverter::RateConverter(int up, int down) : up_(up), down_(down) {
  // In brackets, here and below: <windows.h> has macros of these names.
  const int widest = (std::max)(up, down);
  const int centre = kLobes * widest;
  // A little under half the lower rate, to leave the filter room to fall.
  const double cutoff = 0.92 / widest;
  taps_.resize(2 * centre + 1);
  double sum = 0;
  for (int k = 0; k < static_cast<int>(taps_.size()); ++k) {
    const double x = (k - centre) * cutoff;
    const double sinc = x == 0 ? 1 : std::sin(kPi * x) / (kPi * x);
    // Blackman.
    const double phase = 2 * kPi * k / (taps_.size() - 1);
    const double window =
        0.42 - 0.5 * std::cos(phase) + 0.08 * std::cos(2 * phase);
    taps_[k] = static_cast<float>(sinc * window);
    sum += taps_[k];
  }
  // As loud as it came in: of the `up` places only one holds a sample.
  for (float& tap : taps_) {
    tap = static_cast<float>(tap * up / sum);
  }
  history_ = (taps_.size() - 1) / up + 1;
  window_.assign(history_, 0.0f);
}

void RateConverter::Process(const float* in, int count, float* out) {
  window_.resize(history_ + count);
  std::copy(in, in + count, window_.begin() + history_);
  const float* now = window_.data() + history_;
  const int taps = static_cast<int>(taps_.size());
  const int written = count * up_ / down_;
  for (int j = 0; j < written; ++j) {
    // Where this sample falls among the spread-out input, and the last input
    // sample at or before it.
    const int at = j * down_;
    float sum = 0;
    for (int i = at / up_, k = at - i * up_; k < taps; --i, k += up_) {
      sum += now[i] * taps_[k];
    }
    out[j] = sum;
  }
  std::copy(window_.end() - history_, window_.end(), window_.begin());
  window_.resize(history_);
}

NoiseFilter* NoiseFilter::Install(
    libwebrtc::RTCAudioProcessing* processing) {
  static NoiseFilter* filter = new NoiseFilter();
  // A factory built anew brings new audio processing with it.
  static libwebrtc::RTCAudioProcessing* installed_in = nullptr;
  if (processing != nullptr && processing != installed_in) {
    processing->SetCapturePostProcessing(filter);
    installed_in = processing;
  }
  return filter;
}

void NoiseFilter::Initialize(int sample_rate_hz, int num_channels) {
  num_channels_.store(num_channels);
}

void NoiseFilter::Clear() {
  for (Channel& channel : channels_) {
    if (channel.state != nullptr) {
      rnnoise_destroy(channel.state);
      channel.state = nullptr;
    }
    channel.widen.reset();
    channel.narrow.reset();
  }
  frames_ = 0;
}

void NoiseFilter::Process(int num_bands,
                          int num_frames,
                          int buffer_size,
                          float* buffer) {
  if (!enabled_.load()) {
    // Gone, so that switching it on again does not begin with the tail of
    // whatever was said when it was switched off.
    Clear();
    return;
  }
  // 10 ms at one of the rates WebRTC processes at: 48, 32, 16 and 8 kHz.
  int up = 1;
  int down = 1;
  switch (num_frames) {
    case kFrameSize:
      break;
    case 320:
      up = 3;
      down = 2;
      break;
    case 160:
      up = 3;
      break;
    case 80:
      up = 6;
      break;
    default:
      num_frames = 0;
  }
  if (buffer == nullptr || num_frames == 0) {
    skipped_.fetch_add(1);
    return;
  }
  if (num_frames != frames_) {
    Clear();
    frames_ = num_frames;
  }
  // libwebrtc hands over the first channel only. The others follow it in the
  // same block of memory, each `num_frames` long (webrtc::ChannelBuffer), and
  // `Initialize` was told how many there are.
  const int channels =
      (std::min)((std::max)(num_channels_.load(), 1), kMaxChannels);
  for (int index = 0; index < channels; ++index) {
    Channel& channel = channels_[index];
    float* samples = buffer + index * num_frames;
    if (channel.state == nullptr) {
      channel.state = rnnoise_create(nullptr);
      if (channel.state == nullptr) return;
      if (num_frames != kFrameSize) {
        channel.widen = std::make_unique<RateConverter>(up, down);
        channel.narrow = std::make_unique<RateConverter>(down, up);
      }
    }
    if (num_frames == kFrameSize) {
      rnnoise_process_frame(channel.state, samples, samples);
    } else {
      float wide[kFrameSize];
      channel.widen->Process(samples, num_frames, wide);
      rnnoise_process_frame(channel.state, wide, wide);
      channel.narrow->Process(wide, kFrameSize, samples);
    }
  }
  filtered_.fetch_add(1);
}

void NoiseFilter::Reset(int new_rate) {}

void NoiseFilter::Release() {}

}  // namespace flutter_webrtc_plugin
