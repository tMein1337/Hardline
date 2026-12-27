#include "default_capture_device.h"

#include <windows.h>

#include <mmdeviceapi.h>
#include <wrl/client.h>

namespace flutter_webrtc_plugin {

// Hardline patch, see the header. Runs on the platform thread, where the
// runner has already initialised COM.
std::string DefaultCaptureDeviceId() {
  Microsoft::WRL::ComPtr<IMMDeviceEnumerator> enumerator;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                              CLSCTX_ALL, IID_PPV_ARGS(&enumerator)))) {
    return "";
  }
  Microsoft::WRL::ComPtr<IMMDevice> device;
  if (FAILED(enumerator->GetDefaultAudioEndpoint(eCapture, eCommunications,
                                                 &device))) {
    return "";
  }
  LPWSTR wide = nullptr;
  if (FAILED(device->GetId(&wide)) || wide == nullptr) return "";

  std::string id;
  // The length includes the terminating zero.
  const int length =
      WideCharToMultiByte(CP_UTF8, 0, wide, -1, nullptr, 0, nullptr, nullptr);
  if (length > 1) {
    id.resize(length);
    WideCharToMultiByte(CP_UTF8, 0, wide, -1, &id[0], length, nullptr,
                        nullptr);
    id.resize(length - 1);
  }
  CoTaskMemFree(wide);
  return id;
}

}  // namespace flutter_webrtc_plugin
