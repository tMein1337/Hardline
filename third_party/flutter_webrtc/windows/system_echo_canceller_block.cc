#include "system_echo_canceller_block.h"

#include <windows.h>

#include <audioclient.h>
#include <mmdeviceapi.h>
#include <mmreg.h>
#include <objbase.h>
#include <unknwn.h>
#include <wrl/client.h>

#include <atomic>
#include <utility>

namespace flutter_webrtc_plugin {

namespace {

// CLSID_CWMAudioAEC from wmcodecdsp.h.
constexpr CLSID kVoiceCaptureDsp = {
    0x745057c7,
    0xf353,
    0x4f2d,
    {0xa7, 0xee, 0x58, 0x43, 0x44, 0x77, 0x73, 0x0e}};

// KSDATAFORMAT_SUBTYPE_PCM from ksmedia.h.
constexpr GUID kPcm = {0x00000001,
                       0x0000,
                       0x0010,
                       {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};

using Microsoft::WRL::ComPtr;

std::atomic<int> g_refusals{0};

// Whether WebRTC can record from this microphone without the canceller. Asks
// for the formats AudioDeviceWindowsCore::InitRecording tries.
bool CanRecord(IMMDevice* device) {
  ComPtr<IAudioClient> client;
  // One that cannot be opened cannot be recorded with the canceller either.
  if (FAILED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                              &client))) {
    return true;
  }
  constexpr DWORD kRates[] = {48000, 44100, 16000, 96000, 32000, 8000};
  constexpr WORD kChannels[] = {2, 1, 4};
  for (const DWORD rate : kRates) {
    for (const WORD channels : kChannels) {
      WAVEFORMATEXTENSIBLE format = {};
      format.Format.wFormatTag = WAVE_FORMAT_EXTENSIBLE;
      format.Format.nChannels = channels;
      format.Format.nSamplesPerSec = rate;
      format.Format.wBitsPerSample = 16;
      format.Format.nBlockAlign = static_cast<WORD>(channels * 2);
      format.Format.nAvgBytesPerSec = rate * format.Format.nBlockAlign;
      format.Format.cbSize = 22;
      format.Samples.wValidBitsPerSample = 16;
      format.SubFormat = kPcm;
      WAVEFORMATEX* closest = nullptr;
      const HRESULT result = client->IsFormatSupported(
          AUDCLNT_SHAREMODE_SHARED, &format.Format, &closest);
      CoTaskMemFree(closest);
      if (result == S_OK) return true;
    }
  }
  return false;
}

// Every connected microphone, because the canceller is refused for all of
// them, and which one a call will use is not known yet.
bool CanRecordEveryMicrophone() {
  ComPtr<IMMDeviceEnumerator> enumerator;
  ComPtr<IMMDeviceCollection> devices;
  UINT count = 0;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                              IID_PPV_ARGS(&enumerator))) ||
      FAILED(enumerator->EnumAudioEndpoints(eCapture, DEVICE_STATE_ACTIVE,
                                            &devices)) ||
      FAILED(devices->GetCount(&count))) {
    return true;
  }
  for (UINT i = 0; i < count; ++i) {
    ComPtr<IMMDevice> device;
    if (SUCCEEDED(devices->Item(i, &device)) && !CanRecord(device.Get())) {
      return false;
    }
  }
  return true;
}

// Lives as long as the process, so its reference count means nothing.
class RefusingFactory : public IClassFactory {
 public:
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** out) override {
    if (out == nullptr) return E_POINTER;
    if (riid == __uuidof(IUnknown) || riid == __uuidof(IClassFactory)) {
      *out = static_cast<IClassFactory*>(this);
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return 2; }
  ULONG STDMETHODCALLTYPE Release() override { return 1; }

  HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown*, REFIID,
                                           void** out) override {
    if (out != nullptr) *out = nullptr;
    ++g_refusals;
    return CLASS_E_CLASSNOTAVAILABLE;
  }
  HRESULT STDMETHODCALLTYPE LockServer(BOOL) override { return S_OK; }
};

RefusingFactory g_factory;

}  // namespace

// On a thread of its own: a class object is only found from the apartment it
// was registered in. WebRTC creates its audio device in the multithreaded one,
// and the platform thread is not in it.
SystemEchoCancellerBlock::SystemEchoCancellerBlock() {
  std::promise<void> registered;
  auto ready = registered.get_future();
  thread_ = std::thread([registered = std::move(registered),
                         done = done_.get_future()]() mutable {
    const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    DWORD cookie = 0;
    HRESULT result = S_FALSE;
    if (CanRecordEveryMicrophone()) {
      result = CoRegisterClassObject(kVoiceCaptureDsp, &g_factory,
                                     CLSCTX_INPROC_SERVER, REGCLS_MULTIPLEUSE,
                                     &cookie);
    }
    registered.set_value();
    done.wait();
    if (result == S_OK) CoRevokeClassObject(cookie);
    if (SUCCEEDED(com)) CoUninitialize();
  });
  ready.wait();
}

SystemEchoCancellerBlock::~SystemEchoCancellerBlock() {
  done_.set_value();
  thread_.join();
}

int SystemEchoCancellerBlock::refusals() { return g_refusals; }

}  // namespace flutter_webrtc_plugin
