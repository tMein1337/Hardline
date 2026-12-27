#ifndef FLUTTER_WEBRTC_WINDOWS_SYSTEM_ECHO_CANCELLER_BLOCK_H_
#define FLUTTER_WEBRTC_WINDOWS_SYSTEM_ECHO_CANCELLER_BLOCK_H_

#include <future>
#include <thread>

namespace flutter_webrtc_plugin {

// Hardline patch: hides Windows' own echo canceller from WebRTC while this
// exists.
//
// With echo cancellation on, libwebrtc prefers the system's canceller to its
// own, and the Windows one (the "voice capture DSP") only records at 16 kHz:
// everybody on Windows sounded muffled, whatever the bitrate. libwebrtc can be
// told to use its own, which keeps 48 kHz, but the prebuilt library has no way
// to say so. It does fall back to its own when the system has none.
//
// It asks for the system's canceller once, when the peer connection factory is
// initialised. Around that call this registers, for this process only, a class
// object under the canceller's id that refuses to create one.
//
// Without the canceller, WebRTC records from the microphone itself, and only
// in the formats it knows. A microphone set to another one in Windows, such as
// 192 kHz, would be silent. While one is connected nothing is refused: muffled
// is better than mute.
class SystemEchoCancellerBlock {
 public:
  SystemEchoCancellerBlock();
  ~SystemEchoCancellerBlock();

  SystemEchoCancellerBlock(const SystemEchoCancellerBlock&) = delete;
  SystemEchoCancellerBlock& operator=(const SystemEchoCancellerBlock&) = delete;

  // How often a canceller was asked for and refused in this process.
  static int refusals();

 private:
  std::promise<void> done_;
  std::thread thread_;
};

}  // namespace flutter_webrtc_plugin

#endif  // FLUTTER_WEBRTC_WINDOWS_SYSTEM_ECHO_CANCELLER_BLOCK_H_
