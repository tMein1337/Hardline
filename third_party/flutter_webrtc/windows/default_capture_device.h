#ifndef FLUTTER_WEBRTC_WINDOWS_DEFAULT_CAPTURE_DEVICE_H_
#define FLUTTER_WEBRTC_WINDOWS_DEFAULT_CAPTURE_DEVICE_H_

#include <string>

namespace flutter_webrtc_plugin {

// Hardline patch: the endpoint id of the microphone Windows uses for calls
// (its default communications device), in UTF-8 and so comparable with the
// guid WebRTC's audio device module lists for each device. Empty when there is
// none or Windows would not say.
std::string DefaultCaptureDeviceId();

}  // namespace flutter_webrtc_plugin

#endif  // FLUTTER_WEBRTC_WINDOWS_DEFAULT_CAPTURE_DEVICE_H_
