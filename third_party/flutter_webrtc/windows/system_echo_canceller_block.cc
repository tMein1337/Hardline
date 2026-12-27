#include "system_echo_canceller_block.h"

#include <windows.h>

#include <objbase.h>
#include <unknwn.h>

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

std::atomic<int> g_refusals{0};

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
    const HRESULT result =
        CoRegisterClassObject(kVoiceCaptureDsp, &g_factory,
                              CLSCTX_INPROC_SERVER, REGCLS_MULTIPLEUSE, &cookie);
    registered.set_value();
    done.wait();
    if (SUCCEEDED(result)) CoRevokeClassObject(cookie);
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
