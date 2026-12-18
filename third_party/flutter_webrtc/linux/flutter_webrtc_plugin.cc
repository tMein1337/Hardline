#include "flutter_webrtc/flutter_web_r_t_c_plugin.h"

#include "flutter_common.h"
#include "flutter_webrtc.h"
#include "task_runner_linux.h"

#include <memory>

const char* kChannelName = "FlutterWebRTC.Method";
static flutter_webrtc_plugin::FlutterWebRTC* g_shared_instance = nullptr;

// Hardline patch: the overlay engine's registrar and the wrapper whose
// texture registrar overlay renderers use. See
// flutter_webrtc_plugin_set_overlay_registrar.
static FlPluginRegistrar* g_overlay_registrar = nullptr;
static std::unique_ptr<flutter::PluginRegistrar> g_overlay_wrapper;
//#if defined(_WINDOWS)

namespace flutter_webrtc_plugin {

// A webrtc plugin for windows/linux.
class FlutterWebRTCPluginImpl : public FlutterWebRTCPlugin {
 public:
  static void RegisterWithRegistrar(PluginRegistrar* registrar) {
    auto channel = std::make_unique<MethodChannel>(
        registrar->messenger(), kChannelName,
        &flutter::StandardMethodCodec::GetInstance());

    auto* channel_pointer = channel.get();

    // Uses new instead of make_unique due to private constructor.
    std::unique_ptr<FlutterWebRTCPluginImpl> plugin(
        new FlutterWebRTCPluginImpl(registrar, std::move(channel)));

    channel_pointer->SetMethodCallHandler(
        [plugin_pointer = plugin.get()](const auto& call, auto result) {
          plugin_pointer->HandleMethodCall(call, std::move(result));
        });

    registrar->AddPlugin(std::move(plugin));
  }

  virtual ~FlutterWebRTCPluginImpl() {
    // Hardline patch: flutter_webrtc_plugin_set_overlay_registrar may be
    // called after this engine is gone, and must not find a dangling instance.
    if (g_shared_instance == webrtc_.get()) g_shared_instance = nullptr;
    // Members are destroyed in reverse order, which would free task_runner_
    // before webrtc_. FlutterWebRTC posts events through the task runner
    // while it is torn down, so destroy it first.
    webrtc_.reset();
  }

  BinaryMessenger* messenger() { return messenger_; }

  TextureRegistrar* textures() { return textures_; }

  TaskRunner* task_runner() { return task_runner_.get(); }

 private:
  // Creates a plugin that communicates on the given channel.
  FlutterWebRTCPluginImpl(PluginRegistrar* registrar,
                          std::unique_ptr<MethodChannel> channel)
      : channel_(std::move(channel)),
        messenger_(registrar->messenger()),
        textures_(registrar->texture_registrar()),
        task_runner_(std::make_unique<TaskRunnerLinux>()) {
    webrtc_ = std::make_unique<FlutterWebRTC>(this);
    g_shared_instance = webrtc_.get();
  }

  // Called when a method is called on |channel_|;
  void HandleMethodCall(const MethodCall& method_call,
                        std::unique_ptr<MethodResult> result) {
    // handle method call and forward to webrtc native sdk.
    auto method_call_proxy = MethodCallProxy::Create(method_call);
    webrtc_->HandleMethodCall(
        *method_call_proxy.get(),
        MethodResultProxy::Create(std::move(result), task_runner()));
  }

 private:
  std::unique_ptr<MethodChannel> channel_;
  std::unique_ptr<FlutterWebRTC> webrtc_;
  BinaryMessenger* messenger_;
  TextureRegistrar* textures_;
  std::unique_ptr<TaskRunner> task_runner_;
};

}  // namespace flutter_webrtc_plugin

void flutter_web_r_t_c_plugin_register_with_registrar(
    FlPluginRegistrar* registrar) {
  static auto* plugin_registrar = new flutter::PluginRegistrar(registrar);
  flutter_webrtc_plugin::FlutterWebRTCPluginImpl::RegisterWithRegistrar(
      plugin_registrar);
}

flutter_webrtc_plugin::FlutterWebRTC* flutter_webrtc_plugin_get_shared_instance() {
  return g_shared_instance;
} 
void flutter_webrtc_plugin_set_overlay_registrar(FlPluginRegistrar* registrar) {
  if (registrar == g_overlay_registrar) return;
  // First the renderers, while the old engine's textures can still be
  // unregistered through the old wrapper; then the wrapper and the reference.
  std::unique_ptr<flutter::PluginRegistrar> wrapper;
  if (registrar != nullptr) {
    wrapper = std::make_unique<flutter::PluginRegistrar>(registrar);
  }
  if (g_shared_instance) {
    g_shared_instance->SetOverlayTextureRegistrar(
        wrapper ? wrapper->texture_registrar() : nullptr);
  }
  g_overlay_wrapper = std::move(wrapper);
  if (g_overlay_registrar != nullptr) g_object_unref(g_overlay_registrar);
  g_overlay_registrar =
      registrar != nullptr ? FL_PLUGIN_REGISTRAR(g_object_ref(registrar))
                           : nullptr;
}
