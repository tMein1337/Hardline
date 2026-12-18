#ifndef FLUTTER_WEBRTC_RTC_VIDEO_RENDERER_HXX
#define FLUTTER_WEBRTC_RTC_VIDEO_RENDERER_HXX

#include "flutter_common.h"
#include "flutter_webrtc_base.h"

#include "rtc_video_frame.h"
#include "rtc_video_renderer.h"

#include <mutex>

namespace flutter_webrtc_plugin {

using namespace libwebrtc;

class FlutterVideoRenderer
    : public RTCVideoRenderer<scoped_refptr<RTCVideoFrame>>,
      public RefCountInterface {
 public:
  FlutterVideoRenderer() = default;
  ~FlutterVideoRenderer();

  void initialize(TextureRegistrar* registrar,
                  BinaryMessenger* messenger,
                  TaskRunner* task_runner,
                  std::unique_ptr<flutter::TextureVariant> texture,
                  int64_t texture_id,
                  const std::string& channel_prefix = "FlutterWebRTC/Texture");

  virtual const FlutterDesktopPixelBuffer* CopyPixelBuffer(size_t width,
                                                           size_t height) const;

  virtual void OnFrame(scoped_refptr<RTCVideoFrame> frame) override;

  void SetVideoTrack(scoped_refptr<RTCVideoTrack> track);

  // Stops frame delivery and closes the event channel. Call on the platform
  // thread when the texture is disposed; the renderer itself may outlive this
  // until the engine has released the texture.
  void Dispose();

  int64_t texture_id() { return texture_id_; }

  bool CheckMediaStream(std::string mediaId);

  bool CheckVideoTrack(std::string mediaId);

  std::string media_stream_id;

 private:
  struct FrameSize {
    size_t width;
    size_t height;
  };
  FrameSize last_frame_size_ = {0, 0};
  bool first_frame_rendered = false;
  TextureRegistrar* registrar_ = nullptr;
  std::unique_ptr<EventChannelProxy> event_channel_;
  int64_t texture_id_ = -1;
  scoped_refptr<RTCVideoTrack> track_ = nullptr;
  scoped_refptr<RTCVideoFrame> frame_;
  std::unique_ptr<flutter::TextureVariant> texture_;
  std::shared_ptr<FlutterDesktopPixelBuffer> pixel_buffer_;
  mutable std::shared_ptr<uint8_t[]> rgb_buffer_;
  mutable std::mutex mutex_;
  RTCVideoFrame::VideoRotation rotation_ = RTCVideoFrame::kVideoRotation_0;
};

class FlutterVideoRendererManager {
 public:
  FlutterVideoRendererManager(FlutterWebRTCBase* base);

  void CreateVideoRendererTexture(std::unique_ptr<MethodResultProxy> result);

  void VideoRendererSetSrcObject(int64_t texture_id,
                                 const std::string& stream_id,
                                 const std::string& owner_tag,
                                 const std::string& track_id);

  void VideoRendererDispose(int64_t texture_id,
                            std::unique_ptr<MethodResultProxy> result);

  // Hardline patch: renderers whose texture belongs to a second engine.
  //
  // Hardline's call overlay on Windows is a second Flutter engine in the same
  // process, and it cannot register this plugin itself: the plugin keeps one
  // process-wide instance, and a second registration would take the app's
  // calls over. So the app engine creates renderers here, on the overlay's
  // texture registrar, and hands the overlay the texture ids. Size and
  // rotation events still go to the app engine, on
  // "FlutterWebRTC/OverlayTexture<id>".
  //
  // Null `registrar` means the overlay engine is gone; every overlay renderer
  // is disposed first, while the old registrar is still valid.
  void SetOverlayTextureRegistrar(TextureRegistrar* registrar);

  void CreateOverlayRendererTexture(std::unique_ptr<MethodResultProxy> result);

  void OverlayRendererSetSrcObject(int64_t texture_id,
                                   const std::string& stream_id,
                                   const std::string& owner_tag,
                                   const std::string& track_id,
                                   std::unique_ptr<MethodResultProxy> result);

  void OverlayRendererDispose(int64_t texture_id,
                              std::unique_ptr<MethodResultProxy> result);

  // Disposes every overlay renderer. Called before the plugin goes away, while
  // the overlay engine may well still be drawing them.
  void DisposeOverlayRenderers();

 private:
  // Points `renderer` at the track, as videoRendererSetSrcObject does.
  // Returns whether a track was found and attached.
  bool AttachTrack(FlutterVideoRenderer* renderer,
                   const std::string& stream_id,
                   const std::string& owner_tag,
                   const std::string& track_id);

  // Stops `renderer` and releases its texture from `registrar`, keeping the
  // renderer alive until the engine has let go of the texture.
  static void ReleaseRenderer(TextureRegistrar* registrar,
                              int64_t texture_id,
                              scoped_refptr<FlutterVideoRenderer> renderer);

  FlutterWebRTCBase* base_;
  std::map<int64_t, scoped_refptr<FlutterVideoRenderer>> renderers_;

  // Hardline patch, see SetOverlayTextureRegistrar.
  TextureRegistrar* overlay_textures_ = nullptr;
  std::map<int64_t, scoped_refptr<FlutterVideoRenderer>> overlay_renderers_;
};

}  // namespace flutter_webrtc_plugin

#endif  // !FLUTTER_WEBRTC_RTC_VIDEO_RENDERER_HXX